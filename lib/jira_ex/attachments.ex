defmodule JiraEx.Attachments do
  @moduledoc """
  Convenience API for named binary attachment uploads.

  `upload/4` accepts `{filename, bytes}` tuples. Read files explicitly with
  `File.read/1` to handle filesystem errors in your application. For streaming
  files or custom multipart options, use
  `JiraEx.API.IssueAttachments.add_attachment/3` with Req multipart fields.
  """

  alias JiraEx.API.IssueAttachments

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
