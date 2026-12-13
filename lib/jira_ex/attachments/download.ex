defmodule JiraEx.Attachments.Download do
  @moduledoc false

  @spec identifier!(JiraEx.Attachments.attachment()) :: String.t()
  def identifier!(%{"id" => id}) when is_binary(id) or is_integer(id), do: identifier!(id)
  def identifier!(id) when is_integer(id), do: Integer.to_string(id)
  def identifier!(id) when is_binary(id) and id not in ["", ".", ".."], do: id

  def identifier!(_),
    do: raise(ArgumentError, "expected an attachment ID or a map containing \"id\"")

  @spec validate!(JiraEx.Attachments.attachment(), keyword()) :: :ok
  def validate!(attachment, options) do
    prepare!(attachment, options, nil)
    :ok
  end

  @spec request(JiraEx.Client.t(), JiraEx.Attachments.attachment(), keyword(), term()) ::
          {:ok, Req.Response.t()} | {:error, JiraEx.Error.t()}
  def request(client, attachment, options, into \\ nil) do
    {path, request_options} = prepare!(attachment, options, into)
    fetch(client, path, request_options)
  end

  @spec stream(JiraEx.Client.t(), JiraEx.Attachments.attachment(), keyword()) ::
          {:ok, Enumerable.t()}
  def stream(client, attachment, options) do
    {path, request_options} = prepare!(attachment, options, :self)
    timeout = timeout(client, request_options)

    stream =
      Stream.resource(
        fn ->
          case fetch(client, path, request_options) do
            {:ok, response} -> response
            {:error, error} -> raise error
          end
        end,
        &next_chunk(&1, timeout),
        &cancel/1
      )

    {:ok, stream}
  end

  defp prepare!(attachment, options, into) do
    id = attachment |> identifier!() |> URI.encode(&URI.char_unreserved?/1)
    unknown = Keyword.keys(options) -- [:headers, :request_options]
    if unknown != [], do: raise(ArgumentError, "unknown download options: #{inspect(unknown)}")

    transport = Keyword.get(options, :request_options, [])

    forbidden =
      Enum.filter(Keyword.keys(transport), fn key ->
        key in [
          :into,
          :params,
          :url,
          :base_url,
          :method,
          :body,
          :json,
          :form,
          :form_multipart,
          :headers
        ]
      end)

    if forbidden != [],
      do: raise(ArgumentError, "reserved download request options: #{inspect(forbidden)}")

    headers =
      options
      |> Keyword.get(:headers, [])
      |> Enum.map(fn {key, value} -> {String.downcase(to_string(key)), value} end)
      |> List.keystore("accept-encoding", 0, {"accept-encoding", "identity"})

    headers = [{"accept", "*/*"} | List.keydelete(headers, "accept", 0)]

    request_options =
      transport
      |> Keyword.delete(:follow_redirects)
      |> Keyword.merge(
        headers: headers,
        params: [{"redirect", false}],
        into: into,
        redirect: false,
        raw: true,
        http_errors: :return,
        decode_body: false,
        compressed: false,
        retry: false
      )

    {"/attachment/content/" <> id, request_options}
  end

  defp fetch(client, path, options) do
    request = %{client.request | options: Map.delete(client.request.options, :follow_redirects)}
    client = %{client | request: request}

    case JiraEx.Client.request(client, :get, path, options) do
      {:ok, %{status: status} = response} when status in [200, 206] ->
        {:ok, response}

      {:ok, response} ->
        http_error(response, timeout(client, options))

      {:error, %{reason: :http} = error} ->
        response = %Req.Response{status: error.status, headers: error.headers, body: error.body}
        http_error(response, timeout(client, options))

      {:error, error} ->
        {:error, error}
    end
  end

  defp http_error(response, timeout) do
    body =
      case response.body do
        %Req.Response.Async{} ->
          Stream.resource(fn -> response end, &next_chunk(&1, timeout), &cancel/1)
          |> Enum.to_list()
          |> IO.iodata_to_binary()

        body ->
          IO.iodata_to_binary(body)
      end

    body = decode_error_body(response.headers, body)
    {:error, JiraEx.Error.http(%{response | body: body})}
  rescue
    error in JiraEx.Error -> {:error, error}
  end

  defp decode_error_body(headers, body) do
    json? =
      Enum.any?(Map.get(headers, "content-type", []), fn type ->
        String.contains?(type, "application/json") or String.contains?(type, "+json")
      end)

    case json? && Jason.decode(body) do
      {:ok, decoded} -> decoded
      _ -> body
    end
  end

  defp next_chunk(%{body: %{ref: ref}} = response, timeout) do
    receive do
      {^ref, _} = message ->
        case Req.parse_message(response, message) do
          {:ok, [data: data]} -> {[data], response}
          {:ok, [:done]} -> {:halt, response}
          {:ok, [trailers: _]} -> next_chunk(response, timeout)
          {:error, cause} -> raise JiraEx.Error.transport(cause)
        end
    after
      timeout -> raise JiraEx.Error.transport(%Req.TransportError{reason: :timeout})
    end
  end

  defp cancel(response), do: Req.cancel_async_response(response)

  defp timeout(client, options),
    do:
      Keyword.get(
        options,
        :receive_timeout,
        Map.get(client.request.options, :receive_timeout, 30_000)
      )
end
