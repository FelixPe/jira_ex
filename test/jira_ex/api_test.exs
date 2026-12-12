defmodule JiraEx.APITest do
  use ExUnit.Case, async: true

  defp client do
    JiraEx.client("https://example.atlassian.net", plug: {Req.Test, __MODULE__})
  end

  defp call(id, path_values \\ [], options \\ []) do
    operation = Enum.find(JiraEx.Operations.all(), &(&1.id == id))
    apply(operation.module, operation.function, [client() | path_values] ++ [options])
  end

  test "generated issue retrieval escapes path parameters and repeats array query values" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/api/3/issue/A%2FB%20%3F%23"

      assert URI.query_decoder(conn.query_string) |> Enum.to_list() ==
               [{"fields", "summary"}, {"fields", "description"}, {"updateHistory", "false"}]

      Req.Test.json(conn, %{"key" => "DEMO-1", "fields" => %{"customfield_42" => "kept"}})
    end)

    assert {:ok, %{"fields" => %{"customfield_42" => "kept"}}} =
             call("getIssue", ["A/B ?#"],
               params: [fields: ["summary", "description"], updateHistory: false]
             )
  end

  test "uses the enhanced JQL search endpoint with a JSON body" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/rest/api/3/search/jql"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body) == %{"jql" => "project = DEMO", "maxResults" => 5}
      Req.Test.json(conn, %{"issues" => [], "isLast" => true})
    end)

    assert {:ok, %{"isLast" => true}} =
             call("searchAndReconsileIssuesUsingJqlPost", [],
               body: %{"jql" => "project = DEMO", "maxResults" => 5}
             )
  end

  test "validates required query parameters and request bodies before transport" do
    assert_raise ArgumentError, ~r/accountId/, fn -> call("getUserEmail") end

    assert_raise ArgumentError, ~r/accountId/, fn ->
      call("bulkGetUsers", [], params: [accountId: []])
    end

    assert_raise ArgumentError, ~r/body/, fn -> call("createIssue") end

    assert_raise ArgumentError, ~r/unknown.*typo/, fn ->
      call("getIssue", ["DEMO-1"], params: [typo: true])
    end

    assert_raise ArgumentError, ~r/path/, fn -> call("getIssue", [nil]) end
  end

  test "sends Connect routes with their original prefix and required headers" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/atlassian-connect/1/migration/field"
      assert Plug.Conn.get_req_header(conn, "atlassian-transfer-id") == ["transfer-id"]
      Req.Test.json(conn, %{})
    end)

    assert {:ok, %{}} =
             call("AppIssueFieldValueUpdateResource.updateIssueFields_put", [],
               body: %{},
               headers: [{"Atlassian-Transfer-Id", "transfer-id"}]
             )

    assert_raise ArgumentError, ~r/Atlassian-Transfer-Id/, fn ->
      call("AppIssueFieldValueUpdateResource.updateIssueFields_put", [], body: %{})
    end
  end

  test "JSON patch bodies retain the documented media type" do
    operation =
      Enum.find(JiraEx.Operations.all(), &("application/json-patch+json" in &1.content_types))

    Req.Test.stub(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "content-type") == ["application/json-patch+json"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body) == [%{"op" => "remove", "path" => "/name"}]
      Req.Test.json(conn, %{})
    end)

    assert {:ok, %{}} =
             apply(
               operation.module,
               operation.function,
               [client()] ++
                 Enum.map(operation.path_params, fn _ -> "1" end) ++
                 [[body: [%{"op" => "remove", "path" => "/name"}]]]
             )
  end

  test "generated multipart attachment operation sends the no-check header" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/api/3/issue/DEMO-1/attachments"
      assert Plug.Conn.get_req_header(conn, "x-atlassian-token") == ["no-check"]
      assert [content_type] = Plug.Conn.get_req_header(conn, "content-type")
      assert content_type =~ "multipart/form-data; boundary="
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert body =~ "hello"
      assert body =~ ~s(filename="note.txt")
      Req.Test.json(conn, [%{"id" => "1"}])
    end)

    assert {:ok, [%{"id" => "1"}]} =
             call("addAttachment", ["DEMO-1"], body: [{"file", {"hello", filename: "note.txt"}}])
  end

  test "deprecated operations remain indexed and callable" do
    operation = Enum.find(JiraEx.Operations.all(), &(&1.id == "searchForIssuesUsingJql"))
    assert operation.deprecated

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/api/3/search"
      Req.Test.json(conn, %{"issues" => []})
    end)

    assert {:ok, %{"issues" => []}} = call(operation.id)
  end
end
