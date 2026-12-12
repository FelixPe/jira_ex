defmodule JiraEx do
  @moduledoc """
  Jira Cloud REST API v3 client built on Req and Finch.

  Create a client with `client/2`, then call functions in `JiraEx.API.Issues`
  and the other generated resource modules. JSON data remains string-keyed maps.
  Use `request/4` for arbitrary API paths or `JiraEx.Client.request/4` when
  response status and headers are needed.
  """

  @type result :: {:ok, term()} | {:error, JiraEx.Error.t()}

  @doc "Creates an immutable client. See `JiraEx.Client.new/2` for options."
  @spec client(base_url :: String.t(), options :: keyword()) :: JiraEx.Client.t()
  defdelegate client(base_url, options \\ []), to: JiraEx.Client, as: :new

  @doc """
  Sends an API request and returns its body, or a structured error.

  Paths such as `/issue/DEMO-1` are relative to `/rest/api/3`. Fully specified
  API paths such as `/rest/api/3/issue/DEMO-1` are also accepted. Absolute URLs
  are not accepted. Options are Req options, including `:params` and `:json`.
  """
  @spec request(
          client :: JiraEx.Client.t(),
          method :: atom(),
          path :: String.t(),
          options :: keyword()
        ) :: result()
  def request(client, method, path, options \\ []) do
    case JiraEx.Client.request(client, method, path, options) do
      {:ok, response} -> {:ok, response.body}
      {:error, error} -> {:error, error}
    end
  end
end
