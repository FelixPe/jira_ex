defmodule JiraEx.Error do
  @moduledoc """
  Explicit HTTP, transport, or pagination failure.

  HTTP errors preserve `:status`, `:headers`, `:body`, Jira `:messages`, and
  field-level `:errors`. Transport errors retain their original `:cause`.
  Error inspection is redacted; inspect individual fields deliberately if
  needed, since Jira response bodies can contain sensitive data.
  """

  defexception [:reason, :status, :cause, :body, headers: %{}, messages: [], errors: %{}]

  @type t :: %__MODULE__{
          reason: :http | :transport | :pagination,
          status: non_neg_integer() | nil,
          cause: term(),
          body: term(),
          headers: map(),
          messages: [String.t()],
          errors: map()
        }

  @doc false
  @spec http(response :: Req.Response.t()) :: t()
  def http(response) do
    body = response.body

    %__MODULE__{
      reason: :http,
      status: response.status,
      headers: response.headers,
      body: body,
      messages: messages(body),
      errors: field_errors(body)
    }
  end

  @doc false
  @spec transport(cause :: term()) :: t()
  def transport(cause), do: %__MODULE__{reason: :transport, cause: cause}

  @doc false
  @spec pagination(message :: String.t()) :: t()
  def pagination(message), do: %__MODULE__{reason: :pagination, messages: [message]}

  @impl Exception
  def message(%{reason: :http, status: status, messages: messages}) do
    "Jira HTTP #{status}" <> if(messages == [], do: "", else: ": " <> Enum.join(messages, "; "))
  end

  def message(%{reason: :transport}), do: "Jira transport failure"
  def message(%{reason: :pagination, messages: messages}), do: Enum.join(messages, "; ")

  defp messages(body) when is_map(body) do
    case Map.get(body, "errorMessages", Map.get(body, "message", [])) do
      messages when is_list(messages) -> Enum.filter(messages, &is_binary/1)
      message when is_binary(message) -> [message]
      _ -> []
    end
  end

  defp messages(_), do: []

  defp field_errors(%{"errors" => errors}) when is_map(errors), do: errors
  defp field_errors(_body), do: %{}
end

defimpl Inspect, for: JiraEx.Error do
  def inspect(error, _options),
    do: "#JiraEx.Error<reason: #{error.reason}, status: #{inspect(error.status)}>"
end
