defmodule JiraEx.Attachments do
  @moduledoc """
  Convenience API for issue attachment access, downloads, and uploads.

  Download helpers accept an attachment ID or a string-keyed attachment map
  containing `"id"`. They fetch content through Jira rather than following the
  attachment's `content` URL. See `stream/3` for lazy download semantics.

  `upload/4` accepts `{filename, bytes}` tuples. Read files explicitly with
  `File.read/1` to handle filesystem errors in your application. For streaming
  files or custom multipart options, use
  `JiraEx.API.IssueAttachments.add_attachment/3` with Req multipart fields.
  """

  alias JiraEx.API.IssueAttachments
  alias JiraEx.API.Issues
  alias JiraEx.Attachments.Download

  @type attachment :: String.t() | integer() | %{required(String.t()) => term()}

  @doc """
  Lists an issue's attachment metadata, requesting only `fields=attachment`.

  Options follow `JiraEx.API.Issues.get_issue/3`; the requested field is enforced.
  """
  @spec list(JiraEx.Client.t(), String.t() | integer(), keyword()) :: JiraEx.result()
  def list(client, issue_id_or_key, options \\ []) do
    params =
      options
      |> Keyword.get(:params, [])
      |> Enum.reject(fn {key, _} -> to_string(key) == "fields" end)
      |> Kernel.++([{"fields", "attachment"}])

    case Issues.get_issue(client, issue_id_or_key, Keyword.put(options, :params, params)) do
      {:ok, %{"fields" => %{"attachment" => attachments}}} when is_list(attachments) ->
        {:ok, attachments}

      {:ok, body} ->
        {:error, JiraEx.Error.response("expected issue attachment metadata", body)}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc "Gets metadata by attachment ID or a metadata map containing its ID."
  @spec get(JiraEx.Client.t(), attachment(), keyword()) :: JiraEx.result()
  def get(client, attachment, options \\ []) do
    IssueAttachments.get_attachment(client, Download.identifier!(attachment), options)
  end

  @doc """
  Downloads attachment bytes into memory.

  Options: `:headers` (including `Range`) and `:request_options` for Req transport
  options such as timeouts. Redirects, retries, and automatic decoding are disabled.
  Use `download_to_file/4` for files too large to buffer in memory.
  """
  @spec download(JiraEx.Client.t(), attachment(), keyword()) :: JiraEx.result()
  def download(client, attachment, options \\ []) do
    case Download.request(client, attachment, options) do
      {:ok, response} -> {:ok, response.body}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Returns `{:ok, enumerable}` of raw binary chunks; requests start on enumeration.

  HTTP or transport failures during enumeration raise `JiraEx.Error`. Halting
  early or raising in the consumer cancels the response. Each enumeration makes
  a new request in the enumerating process. Retries are disabled.

  This uses Req's mailbox streaming: chunks can arrive faster than they are
  consumed. For bounded-memory disk writes, use `download_to_file/4` instead.
  Options are the same as `download/3`.
  """
  @spec stream(JiraEx.Client.t(), attachment(), keyword()) :: {:ok, Enumerable.t()}
  defdelegate stream(client, attachment, options \\ []), to: Download

  @doc """
  Streams an attachment to an explicit file path, returning `{:ok, path}`.

  The destination's parent directory must exist. Existing files are protected;
  use `overwrite: true` to replace a file only after a successful download.
  Downloads are staged in the destination directory and cleaned up on failure.
  Bytes are written as they arrive, without buffering the attachment in memory.

  Other options are the same as `download/3`. HTTP, transport, and filesystem
  failures return `{:error, %JiraEx.Error{}}`; file error causes include the
  failed operation, path, and filesystem reason.
  """
  @spec download_to_file(JiraEx.Client.t(), attachment(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, JiraEx.Error.t()}
  defdelegate download_to_file(client, attachment, path, options \\ []),
    to: JiraEx.Attachments.File,
    as: :download

  @doc "Uploads one or more named binary files as Jira multipart attachments."
  @spec upload(
          client :: JiraEx.Client.t(),
          issue_id_or_key :: String.t(),
          files :: [{String.t(), binary()}],
          options :: keyword()
        ) :: JiraEx.result()
  def upload(client, issue_id_or_key, files, options \\ []) do
    unless is_list(files) and files != [], do: raise(ArgumentError, "expected one or more files")

    fields =
      Enum.map(files, fn
        {filename, bytes} when is_binary(filename) and filename != "" and is_binary(bytes) ->
          {"file", {bytes, filename: filename}}

        _ ->
          raise ArgumentError, "expected {nonempty_filename, binary_contents} file tuples"
      end)

    IssueAttachments.add_attachment(
      client,
      issue_id_or_key,
      Keyword.put(options, :body, fields)
    )
  end
end
