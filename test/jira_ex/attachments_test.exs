defmodule JiraEx.AttachmentsTest do
  use ExUnit.Case, async: true

  test "uploads multiple named binary files using the Jira multipart contract" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/rest/api/3/issue/DEMO-1/attachments"
      assert Plug.Conn.get_req_header(conn, "x-atlassian-token") == ["no-check"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert body =~ ~s(name="file"; filename="one.txt")
      assert body =~ ~s(name="file"; filename="two.bin")
      assert body =~ "first"
      assert body =~ <<0, 255>>
      Req.Test.json(conn, [%{"id" => "1"}, %{"id" => "2"}])
    end)

    client = JiraEx.client("https://example.net", plug: {Req.Test, __MODULE__})

    assert {:ok, [%{"id" => "1"}, %{"id" => "2"}]} =
             JiraEx.Attachments.upload(client, "DEMO-1", [
               {"one.txt", "first"},
               {"two.bin", <<0, 255>>}
             ])
  end

  test "rejects missing files and malformed file tuples locally" do
    client = JiraEx.client("https://example.net")

    for files <- [[], [{"", "bytes"}], [{"name", nil}]] do
      assert_raise ArgumentError, fn -> JiraEx.Attachments.upload(client, "DEMO-1", files) end
    end
  end
end
