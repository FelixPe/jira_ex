defmodule JiraEx.ADFTest do
  use ExUnit.Case, async: true

  test "turns multiline text into version-one ADF paragraphs without interpreting markup" do
    assert JiraEx.ADF.text("Hello *world*\r\n\nLast") == %{
             "type" => "doc",
             "version" => 1,
             "content" => [
               %{
                 "type" => "paragraph",
                 "content" => [%{"type" => "text", "text" => "Hello *world*"}]
               },
               %{"type" => "paragraph", "content" => []},
               %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => "Last"}]}
             ]
           }
  end

  test "empty text produces an empty paragraph, not an invalid empty text node" do
    assert JiraEx.ADF.text("") == %{
             "type" => "doc",
             "version" => 1,
             "content" => [%{"type" => "paragraph", "content" => []}]
           }
  end
end
