defmodule JiraEx.Operation do
  @moduledoc """
  Shared request handling for generated operations.

  Resource function options:

    * `:params` — query map or key/value list, using documented camelCase names
      as atoms or strings. Arrays use OpenAPI form serialization (repeated keys
      by default). `nil` query values are omitted; `false` is preserved.
    * `:body` — JSON data, raw bytes, or multipart fields as documented.
    * `:headers` — request headers; required operation headers are validated.
    * `:content_type` — select among documented request media types.
    * `:request_options` — Req transport overrides (timeouts, retries, etc.).

  Required inputs and unknown query keys are checked locally. Jira remains
  responsible for validating field schemas and permissions. For undocumented
  query parameters use `JiraEx.request/4`.
  """

  @spec call(
          client :: JiraEx.Client.t(),
          operation :: map(),
          path_values :: [String.t() | integer()],
          options :: keyword()
        ) :: JiraEx.result()
  def call(client, operation, path_values, options) do
    validate_options!(options)
    path = path!(operation, path_values)
    query = query!(operation, Keyword.get(options, :params, []))
    headers = headers!(operation, Keyword.get(options, :headers, []))
    request_options = Keyword.get(options, :request_options, [])
    validate_request_options!(request_options)
    {body_headers, body_options} = Keyword.pop(body!(operation, options), :headers, [])
    headers = Enum.reduce(body_headers, headers, &List.keystore(&2, elem(&1, 0), 0, &1))

    options =
      request_options
      |> Keyword.merge(body_options)
      |> Keyword.put(:params, query)
      |> Keyword.put(:headers, headers)

    JiraEx.request(client, method(operation.method), path, options)
  end

  defp path!(operation, values) do
    unless length(values) == length(operation.path_params),
      do: raise(ArgumentError, "incorrect number of path parameters")

    Enum.zip(operation.path_params, values)
    |> Enum.reduce(operation.path, fn {name, value}, path ->
      unless (is_binary(value) and value not in ["", ".", ".."]) or is_integer(value),
        do: raise(ArgumentError, "invalid path parameter: #{name}")

      encoded = value |> to_string() |> URI.encode(&URI.char_unreserved?/1)
      String.replace(path, "{" <> name <> "}", encoded)
    end)
  end

  defp query!(operation, params) do
    definitions = Enum.filter(operation.parameters, &(&1.location == "query"))
    params = Enum.map(params, fn {key, value} -> {to_string(key), value} end)
    names = Enum.map(definitions, & &1.name)

    Enum.each(params, fn {name, _value} ->
      unless name in names, do: raise(ArgumentError, "unknown query parameter: #{name}")
    end)

    Enum.each(definitions, &require_query!(&1, params))

    Enum.flat_map(params, fn
      {_name, nil} ->
        []

      {name, value} ->
        parameter = Enum.find(definitions, &(&1.name == name))
        serialize_query!(parameter, value)
    end)
  end

  defp require_query!(%{required: false}, _params), do: :ok

  defp require_query!(parameter, params) do
    unless Enum.any?(params, fn {name, value} ->
             name == parameter.name and value not in [nil, []]
           end) do
      raise ArgumentError, "required query parameter: #{parameter.name}"
    end
  end

  defp serialize_query!(%{name: name, style: "form", explode: explode}, value)
       when is_list(value) do
    if explode,
      do: Enum.map(value, &{name, scalar!(&1)}),
      else: [{name, Enum.map_join(value, ",", &scalar!/1)}]
  end

  defp serialize_query!(%{name: name, style: "form"}, value), do: [{name, scalar!(value)}]

  defp serialize_query!(parameter, _value),
    do: raise(ArgumentError, "unsupported query serialization: #{parameter.name}")

  defp scalar!(value) when is_binary(value) or is_number(value) or is_boolean(value),
    do: to_string(value)

  defp scalar!(_),
    do: raise(ArgumentError, "expected a string, number, boolean, or array query value")

  defp headers!(operation, headers) do
    headers = Enum.map(headers, fn {key, value} -> {String.downcase(to_string(key)), value} end)

    for parameter <- operation.parameters, parameter.location == "header", parameter.required do
      require_header!(parameter, headers)
    end

    if "multipart/form-data" in operation.content_types do
      [{"x-atlassian-token", "no-check"} | List.keydelete(headers, "x-atlassian-token", 0)]
    else
      headers
    end
  end

  defp require_header!(parameter, headers) do
    unless Enum.any?(headers, fn {name, value} ->
             name == String.downcase(parameter.name) and value not in [nil, ""]
           end) do
      raise ArgumentError, "required header: #{parameter.name}"
    end
  end

  defp body!(operation, options) do
    body = Keyword.get(options, :body)

    cond do
      is_nil(body) and operation.body_required ->
        raise ArgumentError, "required request body for #{operation.id}"

      is_nil(body) ->
        []

      operation.content_types == [] ->
        raise ArgumentError, "operation does not accept a request body"

      true ->
        content_type =
          Keyword.get(options, :content_type, default_content_type(operation.content_types))

        unless content_type in operation.content_types,
          do: raise(ArgumentError, "unsupported request content type: #{content_type}")

        encode_body(content_type, body)
    end
  end

  defp default_content_type(types) do
    cond do
      "application/json" in types -> "application/json"
      "multipart/form-data" in types -> "multipart/form-data"
      true -> hd(types)
    end
  end

  defp encode_body("application/json", body), do: [json: body]
  defp encode_body("multipart/form-data", body), do: [form_multipart: body]
  defp encode_body("application/x-www-form-urlencoded", body), do: [form: body]

  defp encode_body("application/json-patch+json", body),
    do: [body: Jason.encode!(body), headers: [{"content-type", "application/json-patch+json"}]]

  defp encode_body("*/*", body), do: [body: body]

  defp encode_body(content_type, body),
    do: [body: body, headers: [{"content-type", content_type}]]

  defp validate_options!(options) do
    unknown = Keyword.keys(options) -- [:params, :body, :headers, :content_type, :request_options]
    if unknown != [], do: raise(ArgumentError, "unknown operation options: #{inspect(unknown)}")
  end

  defp validate_request_options!(options) do
    forbidden =
      Enum.filter(
        Keyword.keys(options),
        &(&1 in [:params, :json, :form, :form_multipart, :body, :headers])
      )

    if forbidden != [],
      do: raise(ArgumentError, "use operation options for request data: #{inspect(forbidden)}")
  end

  defp method("get"), do: :get
  defp method("post"), do: :post
  defp method("put"), do: :put
  defp method("patch"), do: :patch
  defp method("delete"), do: :delete
  defp method("head"), do: :head
  defp method("options"), do: :options
end
