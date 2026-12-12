defmodule JiraEx.Client do
  @moduledoc """
  Immutable HTTP configuration for a Jira site or OAuth gateway.

  Authentication options:

    * `auth: {:basic, email, api_token}`
    * `auth: {:bearer, access_token}`
    * `auth: nil` (anonymous, the default)

  Remaining options are passed to Req. Finch is Req's default transport.
  Use `finch: [name: YourFinch]` for a pool managed by your application, or
  `plug: {Req.Test, name}` for offline tests. Safe GET/HEAD requests retry
  transient failures at most three times and honor Retry-After. Writes do not
  retry by default; opt in explicitly with `retry: :transient` when appropriate.
  Redirects are disabled by default. A 303 task response is returned intact.
  """

  @enforce_keys [:base_url, :request]
  defstruct [:base_url, :request]

  @type t :: %__MODULE__{base_url: String.t(), request: Req.Request.t()}

  @doc "Creates a client from an HTTP(S) base URL and Req options."
  @spec new(base_url :: String.t(), options :: keyword()) :: t()
  def new(base_url, options \\ []) do
    base_url = normalize_base_url!(base_url)
    {auth, options} = Keyword.pop(options, :auth)
    reject_url_overrides!(options)

    defaults = [
      headers: [{"accept", "application/json"}],
      redirect: false,
      retry: :safe_transient,
      max_retries: 3,
      retry_log_level: false,
      receive_timeout: 30_000
    ]

    request =
      defaults
      |> Req.new()
      |> Req.merge(Keyword.put(options, :auth, normalize_auth!(auth)))

    %__MODULE__{base_url: base_url, request: request}
  end

  @doc "Returns a Req response (including 303 task responses), or `JiraEx.Error`."
  @spec request(
          client :: t(),
          method :: atom(),
          path :: String.t(),
          options :: keyword()
        ) :: {:ok, Req.Response.t()} | {:error, JiraEx.Error.t()}
  def request(%__MODULE__{} = client, method, path, options \\ []) do
    reject_url_overrides!(options)
    path = normalize_path!(path)
    url = client.base_url <> path

    case Req.request(client.request, Keyword.merge(options, method: method, url: url)) do
      {:ok, %{status: status} = response} when status in 200..299 or status == 303 ->
        {:ok, response}

      {:ok, response} ->
        {:error, JiraEx.Error.http(response)}

      {:error, cause} ->
        {:error, JiraEx.Error.transport(cause)}
    end
  end

  defp normalize_base_url!(base_url) when is_binary(base_url) do
    uri = URI.parse(base_url)

    unless uri.scheme in ["http", "https"] and is_binary(uri.host) and uri.host != "" and
             is_nil(uri.userinfo) and is_nil(uri.query) and is_nil(uri.fragment) do
      raise ArgumentError, "expected an HTTP(S) base URL without credentials, query, or fragment"
    end

    base_url
    |> String.trim_trailing("/")
    |> String.replace(~r{/rest/api/3$}, "")
  end

  defp normalize_base_url!(_), do: raise(ArgumentError, "expected an HTTP(S) base URL")

  defp normalize_auth!(nil), do: nil

  defp normalize_auth!({:bearer, token}) when is_binary(token) and token != "",
    do: {:bearer, token}

  defp normalize_auth!({:basic, email, token})
       when is_binary(email) and email != "" and is_binary(token) and token != "",
       do: {:basic, email <> ":" <> token}

  defp normalize_auth!(_),
    do: raise(ArgumentError, "expected auth: {:basic, email, token}, {:bearer, token}, or nil")

  defp normalize_path!(path) when is_binary(path) do
    uri = URI.parse(path)

    if uri.scheme || uri.host || uri.query || uri.fragment ||
         String.contains?(path, "\\") ||
         Enum.any?(String.split(path, "/"), &(&1 in [".", ".."])) do
      raise ArgumentError, "expected a relative API path without query, fragment, or traversal"
    end

    path = "/" <> String.trim_leading(path, "/")
    if String.starts_with?(path, "/rest/"), do: path, else: "/rest/api/3" <> path
  end

  defp normalize_path!(_), do: raise(ArgumentError, "expected a relative API path")

  defp reject_url_overrides!(options) do
    if Enum.any?([:url, :base_url, :method], &Keyword.has_key?(options, &1)) do
      raise ArgumentError, "configure the URL and method through the client and request arguments"
    end
  end
end

defimpl Inspect, for: JiraEx.Client do
  def inspect(_client, _options), do: "#JiraEx.Client<redacted>"
end
