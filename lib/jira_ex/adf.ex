defmodule JiraEx.ADF do
  @moduledoc """
  Small Atlassian Document Format helper.

  Jira v3 requires ADF objects for issue descriptions/environments, comments,
  worklog comments, and multiline custom fields. Use `text/1` for plain text
  or pass your own ADF map directly to generated API functions. No automatic
  payload rewriting or Markdown interpretation occurs.
  """

  @doc "Builds a version-one ADF document with one paragraph per text line."
  @spec text(value :: String.t()) :: map()
  def text(value) when is_binary(value) do
    paragraphs =
      value
      |> String.split(~r/\r\n|\r|\n/)
      |> Enum.map(fn line ->
        content = if line == "", do: [], else: [%{"type" => "text", "text" => line}]
        %{"type" => "paragraph", "content" => content}
      end)

    %{"type" => "doc", "version" => 1, "content" => paragraphs}
  end
end
