defmodule JiraEx.AttachmentsTest do
  use ExUnit.Case, async: true

  alias JiraEx.Attachments

  setup do
    %{client: JiraEx.client("https://example.net", plug: {Req.Test, __MODULE__})}
  end

  test "lists issue attachments with only the attachment field", %{client: client} do
    attachments = [%{"id" => "1", "filename" => "report.txt"}]

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.request_path == "/rest/api/3/issue/DEMO-1"
      assert conn.query_params["fields"] == "attachment"
      Req.Test.json(conn, %{"fields" => %{"attachment" => attachments}})
    end)

    assert {:ok, ^attachments} = Attachments.list(client, "DEMO-1")
  end

  test "lists no attachments and propagates failures without hiding malformed responses", %{
    client: client
  } do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{"fields" => %{"attachment" => []}})
    end)

    assert {:ok, []} = Attachments.list(client, "DEMO-1")

    Req.Test.expect(__MODULE__, fn conn -> Req.Test.json(conn, %{"fields" => %{}}) end)
    assert {:error, %JiraEx.Error{reason: :response}} = Attachments.list(client, "DEMO-1")

    Req.Test.expect(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{"errorMessages" => ["Not found"]})
    end)

    assert {:error, %JiraEx.Error{status: 404, messages: ["Not found"]}} =
             Attachments.list(client, "DEMO-1")
  end

  test "gets metadata by identifier or an issue attachment map", %{client: client} do
    metadata = %{"id" => "12", "filename" => "report.txt", "size" => 5}

    for attachment <- ["12", 12, metadata] do
      Req.Test.expect(__MODULE__, fn conn ->
        assert conn.request_path == "/rest/api/3/attachment/12"
        Req.Test.json(conn, metadata)
      end)

      assert {:ok, ^metadata} = Attachments.get(client, attachment)
    end
  end

  test "downloads raw JSON, archive and binary content without redirects", %{client: client} do
    for {type, bytes} <- [
          {"application/json", ~s({"not":"a Jira response"})},
          {"application/gzip", :zlib.gzip("attachment")},
          {"application/octet-stream", <<0, 255, 1>>}
        ] do
      Req.Test.expect(__MODULE__, fn conn ->
        assert conn.request_path == "/rest/api/3/attachment/content/12"
        assert conn.query_params == %{"redirect" => "false"}
        conn |> Plug.Conn.put_resp_content_type(type) |> Plug.Conn.send_resp(200, bytes)
      end)

      assert {:ok, ^bytes} =
               Attachments.download(client, %{"id" => "12", "content" => "https://untrusted.net"})
    end
  end

  test "supports range headers and preserves partial content", %{client: client} do
    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "range") == ["bytes=1-2"]
      Plug.Conn.send_resp(conn, 206, <<1, 2>>)
    end)

    assert {:ok, <<1, 2>>} = Attachments.download(client, 12, headers: [{"range", "bytes=1-2"}])
  end

  test "does not follow unexpected redirects even when configured on the client", %{
    client: client
  } do
    client = %{
      client
      | request: Req.merge(client.request, redirect: true, follow_redirects: true)
    }

    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://untrusted.net/file")
      |> Plug.Conn.send_resp(303, "redirect")
    end)

    assert {:error, %JiraEx.Error{status: 303}} = Attachments.download(client, "1")
  end

  test "download errors preserve decoded Jira errors and transport causes", %{client: client} do
    Req.Test.expect(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_status(403) |> Req.Test.json(%{"errorMessages" => ["Forbidden"]})
    end)

    assert {:error, %JiraEx.Error{status: 403, messages: ["Forbidden"]}} =
             Attachments.download(client, "1")

    Req.Test.expect(__MODULE__, fn conn -> Req.Test.transport_error(conn, :closed) end)

    assert {:error,
            %JiraEx.Error{reason: :transport, cause: %Req.TransportError{reason: :closed}}} =
             Attachments.download(client, "1")
  end

  test "download errors remain tuples when Req is configured to raise HTTP errors", %{
    client: client
  } do
    client = %{client | request: Req.merge(client.request, http_errors: :raise)}
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 404, "missing") end)

    assert {:error, %JiraEx.Error{status: 404, body: "missing"}} =
             Attachments.download(client, "1")
  end

  test "streams lazily and preserves individual chunks", %{client: client} do
    caller = self()

    Req.Test.expect(__MODULE__, fn conn ->
      send(caller, :download_requested)
      conn = Plug.Conn.send_chunked(conn, 200)
      {:ok, conn} = Plug.Conn.chunk(conn, "one")
      {:ok, conn} = Plug.Conn.chunk(conn, <<0, 255>>)
      conn
    end)

    assert {:ok, stream} = Attachments.stream(client, %{"id" => "12"})
    refute_received :download_requested
    assert Enum.to_list(stream) == ["one", <<0, 255>>]
    assert_received :download_requested
  end

  test "stream early halts and consumer exceptions clean up response messages", %{client: client} do
    Req.Test.stub(__MODULE__, fn conn ->
      conn = Plug.Conn.send_chunked(conn, 200)
      {:ok, conn} = Plug.Conn.chunk(conn, "one")
      {:ok, conn} = Plug.Conn.chunk(conn, "two")
      conn
    end)

    {:ok, stream} = Attachments.stream(client, "1")
    assert Enum.take(stream, 1) == ["one"]
    refute_received {_, {:data, _}}
    refute_received {_, :done}

    assert_raise RuntimeError, "consumer failed", fn ->
      Enum.each(stream, fn _ -> raise "consumer failed" end)
    end

    refute_received {_, {:data, _}}
    refute_received {_, :done}
  end

  test "stream HTTP and transport errors raise structured errors during enumeration", %{
    client: client
  } do
    Req.Test.expect(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{"errorMessages" => ["Missing"]})
    end)

    {:ok, stream} = Attachments.stream(client, "1")
    error = assert_raise JiraEx.Error, fn -> Enum.to_list(stream) end
    assert error.status == 404
    assert error.messages == ["Missing"]
    refute_received {_, {:data, _}}
    refute_received {_, :done}

    Req.Test.expect(__MODULE__, fn conn -> Req.Test.transport_error(conn, :timeout) end)
    {:ok, stream} = Attachments.stream(client, "1")
    error = assert_raise JiraEx.Error, fn -> Enum.to_list(stream) end
    assert error.reason == :transport
  end

  test "validates attachment identifiers and download options before sending requests", %{
    client: client
  } do
    for attachment <- ["", ".", "..", %{}, %{"id" => ""}, nil] do
      assert_raise ArgumentError, fn -> Attachments.get(client, attachment) end
      assert_raise ArgumentError, fn -> Attachments.download(client, attachment) end
      assert_raise ArgumentError, fn -> Attachments.stream(client, attachment) end
    end

    assert_raise ArgumentError, fn -> Attachments.stream(client, %{"id" => %{"id" => "1"}}) end

    assert_raise ArgumentError, fn ->
      Attachments.download(client, "1", params: [redirect: true])
    end

    assert_raise ArgumentError, fn ->
      Attachments.stream(client, "1", request_options: [into: :self])
    end
  end

  describe "file downloads" do
    @describetag :tmp_dir

    test "writes streamed bytes to an explicit destination", %{client: client, tmp_dir: directory} do
      path = Path.join(directory, "report.bin")

      Req.Test.expect(__MODULE__, fn conn ->
        assert conn.query_params["redirect"] == "false"
        conn = Plug.Conn.send_chunked(conn, 200)
        {:ok, conn} = Plug.Conn.chunk(conn, "first")
        {:ok, conn} = Plug.Conn.chunk(conn, <<0, 255>>)
        conn
      end)

      assert {:ok, ^path} = Attachments.download_to_file(client, %{"id" => "12"}, path)
      assert File.read!(path) == "first" <> <<0, 255>>
      assert File.ls!(directory) == ["report.bin"]
    end

    test "protects existing files and supports explicit replacement", %{
      client: client,
      tmp_dir: directory
    } do
      path = Path.join(directory, "report.bin")
      File.write!(path, "original")

      assert {:error, %JiraEx.Error{reason: :file, cause: %{reason: :eexist}}} =
               Attachments.download_to_file(client, "12", path)

      assert File.read!(path) == "original"

      Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 200, "replacement") end)

      assert {:ok, ^path} = Attachments.download_to_file(client, "12", path, overwrite: true)
      assert File.read!(path) == "replacement"
      assert File.ls!(directory) == ["report.bin"]
    end

    test "does not publish HTTP failures or alter an existing destination", %{
      client: client,
      tmp_dir: directory
    } do
      path = Path.join(directory, "report.bin")

      Req.Test.stub(__MODULE__, fn conn ->
        conn |> Plug.Conn.put_status(403) |> Req.Test.json(%{"errorMessages" => ["Forbidden"]})
      end)

      assert {:error, %JiraEx.Error{status: 403, messages: ["Forbidden"]}} =
               Attachments.download_to_file(client, "12", path)

      assert File.ls!(directory) == []
      File.write!(path, "original")

      assert {:error, %JiraEx.Error{status: 403}} =
               Attachments.download_to_file(client, "12", path, overwrite: true)

      assert File.read!(path) == "original"
      assert File.ls!(directory) == ["report.bin"]
    end

    test "reports filesystem and transport failures with no partial files", %{
      client: client,
      tmp_dir: directory
    } do
      missing = Path.join([directory, "missing", "report.bin"])

      assert {:error, %JiraEx.Error{reason: :file, cause: %{operation: :open, reason: :enoent}}} =
               Attachments.download_to_file(client, "12", missing)

      Req.Test.expect(__MODULE__, fn conn -> Req.Test.transport_error(conn, :closed) end)
      path = Path.join(directory, "report.bin")

      assert {:error, %JiraEx.Error{reason: :transport}} =
               Attachments.download_to_file(client, "12", path)

      assert File.ls!(directory) == []
    end

    test "publishes without overwriting a file created during the transfer", %{
      client: client,
      tmp_dir: directory
    } do
      path = Path.join(directory, "report.bin")

      Req.Test.expect(__MODULE__, fn conn ->
        File.write!(path, "created concurrently")
        Plug.Conn.send_resp(conn, 200, "download")
      end)

      assert {:error, %JiraEx.Error{reason: :file, cause: %{reason: :eexist}}} =
               Attachments.download_to_file(client, "12", path)

      assert File.read!(path) == "created concurrently"
      assert File.ls!(directory) == ["report.bin"]
    end

    test "rejects invalid destination and overwrite options", %{
      client: client,
      tmp_dir: directory
    } do
      assert_raise ArgumentError, fn -> Attachments.download_to_file(client, "12", "") end

      assert_raise ArgumentError, fn ->
        Attachments.download_to_file(client, "12", Path.join(directory, "report.bin"),
          overwrite: nil
        )
      end

      assert File.ls!(directory) == []
    end
  end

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
