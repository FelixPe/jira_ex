defmodule JiraEx.ClientTest do
  use ExUnit.Case, async: true

  defp client(options \\ []) do
    JiraEx.client(
      "https://example.atlassian.net",
      Keyword.merge([auth: {:bearer, "secret"}, plug: {Req.Test, __MODULE__}], options)
    )
  end

  test "sends bearer authentication and returns decoded data" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/api/3/issue/DEMO-1"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer secret"]
      assert Plug.Conn.get_req_header(conn, "accept") == ["application/json"]
      Req.Test.json(conn, %{"key" => "DEMO-1"})
    end)

    assert {:ok, %{"key" => "DEMO-1"}} = JiraEx.request(client(), :get, "/issue/DEMO-1")
  end

  test "uses email and token for basic authentication" do
    Req.Test.stub(__MODULE__, fn conn ->
      expected = "Basic " <> Base.encode64("user@example.net:token")
      assert Plug.Conn.get_req_header(conn, "authorization") == [expected]
      Req.Test.json(conn, %{})
    end)

    assert {:ok, %{}} =
             JiraEx.request(client(auth: {:basic, "user@example.net", "token"}), :get, "/myself")
  end

  test "custom client headers preserve the default JSON accept header" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "accept") == ["application/json"]
      assert Plug.Conn.get_req_header(conn, "x-request-id") == ["request-id"]
      Req.Test.json(conn, %{})
    end)

    assert {:ok, %{}} =
             JiraEx.request(client(headers: [{"x-request-id", "request-id"}]), :get, "/myself")
  end

  test "preserves OAuth gateway base paths" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/ex/jira/cloud-id/rest/api/3/myself"
      Req.Test.json(conn, %{})
    end)

    oauth =
      JiraEx.client("https://api.atlassian.com/ex/jira/cloud-id",
        auth: {:bearer, "secret"},
        plug: {Req.Test, __MODULE__}
      )

    assert {:ok, %{}} = JiraEx.request(oauth, :get, "/myself")
  end

  test "normalizes already-versioned base URLs" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/api/3/myself"
      Req.Test.json(conn, %{})
    end)

    versioned = JiraEx.client("https://example.net/rest/api/3/", plug: {Req.Test, __MODULE__})
    assert {:ok, %{}} = JiraEx.request(versioned, :get, "/myself")
  end

  test "sends query values and JSON without transforming custom fields" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      assert conn.query_params == %{"expand" => "names,renderedFields", "notifyUsers" => "false"}
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body) == %{"fields" => %{"customfield_123" => "value"}}
      Plug.Conn.send_resp(conn, 204, "")
    end)

    assert {:ok, ""} =
             JiraEx.request(client(), :put, "/issue/DEMO-1",
               params: [expand: "names,renderedFields", notifyUsers: false],
               json: %{"fields" => %{"customfield_123" => "value"}}
             )
  end

  test "raw request preserves status and headers for asynchronous operations" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "/rest/api/3/task/42")
      |> Plug.Conn.send_resp(303, "")
    end)

    assert {:ok, %Req.Response{status: 303, headers: headers}} =
             JiraEx.Client.request(client(), :post, "/reindex")

    assert headers["location"] == ["/rest/api/3/task/42"]
  end

  test "preserves binary response bodies" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("content-type", "application/octet-stream")
      |> Plug.Conn.send_resp(200, <<0, 255, 42>>)
    end)

    assert {:ok, <<0, 255, 42>>} = JiraEx.request(client(), :get, "/attachment/content/1")
  end

  test "reports Jira HTTP errors with status, messages, fields, and headers" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("retry-after", "2")
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{
        "errorMessages" => ["Invalid issue"],
        "errors" => %{"summary" => "required"}
      })
    end)

    assert {:error, error} = JiraEx.request(client(), :post, "/issue", json: %{})
    assert error.__struct__ == JiraEx.Error
    assert error.reason == :http
    assert error.status == 400
    assert error.errors == %{"summary" => "required"}
    assert error.messages == ["Invalid issue"]
    assert error.headers["retry-after"] == ["2"]
    assert Exception.message(error) =~ "Invalid issue"
  end

  test "wraps transport failures without a success-shaped fallback" do
    Req.Test.stub(__MODULE__, fn conn -> Req.Test.transport_error(conn, :timeout) end)
    assert {:error, error} = JiraEx.request(client(retry: false), :get, "/myself")
    assert error.reason == :transport
    assert error.cause == %Req.TransportError{reason: :timeout}
  end

  test "preserves irregular error bodies without violating error field types" do
    body = %{"errors" => ["unexpected"], "errorMessages" => ["message", 42]}

    Req.Test.stub(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_status(400) |> Req.Test.json(body)
    end)

    assert {:error, error} = JiraEx.request(client(), :get, "/myself")
    assert error.body == body
    assert error.errors == %{}
    assert error.messages == ["message"]
  end

  test "does not follow redirects or replay writes by default" do
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 429, "limited") end)
    assert {:error, %{status: 429}} = JiraEx.request(client(), :post, "/issue", json: %{})
    assert client().request.options.redirect == false
    assert client().request.options.retry == :safe_transient
  end

  test "safe reads retry rate limits using Retry-After" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(429, "limited")
    end)

    Req.Test.expect(__MODULE__, fn conn -> Req.Test.json(conn, %{"accountId" => "1"}) end)

    assert {:ok, %{"accountId" => "1"}} =
             JiraEx.request(client(max_retries: 1), :get, "/myself")
  end

  test "safe read retries are bounded" do
    Req.Test.expect(__MODULE__, 2, fn conn ->
      conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(429, "limited")
    end)

    assert {:error, %{status: 429}} =
             JiraEx.request(client(max_retries: 1), :get, "/myself")
  end

  test "caller can explicitly opt in to write retries" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(429, "limited")
    end)

    Req.Test.expect(__MODULE__, fn conn -> Req.Test.json(conn, %{"id" => "1"}) end)

    assert {:ok, %{"id" => "1"}} =
             JiraEx.request(client(retry: :transient, max_retries: 1), :post, "/issue", json: %{})
  end

  test "uses Finch unless the caller explicitly supplies a transport override" do
    default = JiraEx.client("https://example.net")
    assert default.request.adapter == Req.Finch

    assert JiraEx.client("https://example.net", finch: [name: MyFinch]).request.options.finch ==
             [name: MyFinch]
  end

  test "client inspection does not expose credentials or request options" do
    inspected = inspect(client())
    refute inspected =~ "secret"
    refute inspected =~ "authorization"
    assert inspected =~ "JiraEx.Client"
  end

  test "rejects unsafe URLs and invalid authentication" do
    for url <- ["file:///tmp/foo", "https://user:password@example.net", "https://example.net?x=1"] do
      assert_raise ArgumentError, fn -> JiraEx.client(url) end
    end

    assert_raise ArgumentError, fn -> client(auth: {:bearer, ""}) end
  end

  test "generic API rejects absolute paths to prevent credential forwarding" do
    assert_raise ArgumentError, fn ->
      JiraEx.request(client(), :get, "https://other.example.net/issue")
    end
  end
end
