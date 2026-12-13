defmodule JiraEx.FinchTest do
  use ExUnit.Case, async: true

  test "default and caller-owned Finch pools make real loopback HTTP requests" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    on_exit(fn -> :gen_tcp.close(listener) end)
    {:ok, {_address, port}} = :inet.sockname(listener)
    supervisor = start_supervised!(Task.Supervisor)
    start_supervised!({Finch, name: __MODULE__})

    server =
      Task.Supervisor.async_nolink(supervisor, fn ->
        for _ <- 1..2 do
          {:ok, socket} = :gen_tcp.accept(listener, 5_000)
          request = read_headers(socket, "")

          :ok =
            :gen_tcp.send(
              socket,
              "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" <>
                "Content-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}"
            )

          :ok = :gen_tcp.close(socket)
          request
        end
      end)

    base_url = "http://127.0.0.1:#{port}"
    default = JiraEx.client(base_url)
    custom = JiraEx.client(base_url, finch: [name: __MODULE__])

    assert {:ok, %{"ok" => true}} = JiraEx.request(default, :get, "/myself")
    assert {:ok, %{"ok" => true}} = JiraEx.request(custom, :get, "/myself")

    assert [default_request, custom_request] = Task.await(server)
    assert default_request =~ "GET /rest/api/3/myself HTTP/1.1\r\n"
    assert custom_request =~ "GET /rest/api/3/myself HTTP/1.1\r\n"
  end

  test "attachment streams receive multiple network chunks" do
    {base_url, server} =
      serve_download(fn socket ->
        :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
        :ok = :gen_tcp.send(socket, "3\r\none\r\n")

        receive do
          :next_chunk -> :ok
        after
          5_000 -> raise "consumer did not receive the first chunk"
        end

        :ok = :gen_tcp.send(socket, "3\r\ntwo\r\n0\r\n\r\n")
      end)

    {:ok, chunks} = JiraEx.Attachments.stream(JiraEx.client(base_url), "12")

    result =
      Enum.map(chunks, fn chunk ->
        if chunk == "one", do: send(server.pid, :next_chunk)
        chunk
      end)

    assert result == ["one", "two"]
    assert Task.await(server) =~ "GET /rest/api/3/attachment/content/12?redirect=false HTTP/1.1"
  end

  test "halting attachment enumeration cancels the network response" do
    {base_url, server} =
      serve_download(fn socket ->
        :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
        :ok = :gen_tcp.send(socket, "3\r\none\r\n")
        assert {:error, :closed} = :gen_tcp.recv(socket, 0, 5_000)
      end)

    {:ok, chunks} = JiraEx.Attachments.stream(JiraEx.client(base_url), "12")
    assert Enum.take(chunks, 1) == ["one"]
    Task.await(server)
  end

  test "a truncated attachment raises an error after yielding its first chunk" do
    {base_url, server} =
      serve_download(fn socket ->
        :ok =
          :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\npartial")

        receive do
          :received_chunk -> :ok
        after
          5_000 -> raise "consumer did not receive the partial response"
        end
      end)

    {:ok, chunks} = JiraEx.Attachments.stream(JiraEx.client(base_url), "12")
    caller = self()

    error =
      assert_raise JiraEx.Error, fn ->
        Enum.each(chunks, fn chunk ->
          send(caller, {:attachment_chunk, chunk})
          send(server.pid, :received_chunk)
        end)
      end

    assert_received {:attachment_chunk, "partial"}
    assert error.reason == :transport
    Task.await(server)
  end

  @tag :tmp_dir
  test "file downloads write chunked network responses to disk", %{tmp_dir: directory} do
    {base_url, server} =
      serve_download(fn socket ->
        :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
        :ok = :gen_tcp.send(socket, "3\r\none\r\n")
        :ok = :gen_tcp.send(socket, "4\r\n\0\xFF\r\n\r\n0\r\n\r\n")
      end)

    path = Path.join(directory, "report.bin")

    assert {:ok, ^path} =
             JiraEx.Attachments.download_to_file(JiraEx.client(base_url), "12", path)

    assert File.read!(path) == "one\0\xFF\r\n"
    assert File.ls!(directory) == ["report.bin"]
    assert Task.await(server) =~ "GET /rest/api/3/attachment/content/12?redirect=false HTTP/1.1"
  end

  @tag :tmp_dir
  test "a truncated file download removes staged output and preserves the destination", %{
    tmp_dir: directory
  } do
    {base_url, server} =
      serve_download(fn socket ->
        :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\npartial")
      end)

    path = Path.join(directory, "report.bin")
    File.write!(path, "original")

    assert {:error, %JiraEx.Error{reason: :transport}} =
             JiraEx.Attachments.download_to_file(JiraEx.client(base_url), "12", path,
               overwrite: true
             )

    assert File.read!(path) == "original"
    assert File.ls!(directory) == ["report.bin"]
    Task.await(server)
  end

  test "idle attachment streams time out and cancel the response" do
    {base_url, server} =
      serve_download(fn socket ->
        :ok = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
        :ok = :gen_tcp.send(socket, "3\r\none\r\n")
        assert {:error, :closed} = :gen_tcp.recv(socket, 0, 5_000)
      end)

    {:ok, chunks} =
      JiraEx.Attachments.stream(JiraEx.client(base_url), "12",
        request_options: [receive_timeout: 200]
      )

    error = assert_raise JiraEx.Error, fn -> Enum.to_list(chunks) end
    assert error.reason == :transport
    Task.await(server)
  end

  defp serve_download(respond) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    on_exit(fn -> :gen_tcp.close(listener) end)
    {:ok, {_address, port}} = :inet.sockname(listener)
    supervisor = start_supervised!(Task.Supervisor)

    server =
      Task.Supervisor.async_nolink(supervisor, fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 5_000)

        try do
          request = read_headers(socket, "")
          respond.(socket)
          request
        after
          :gen_tcp.close(socket)
        end
      end)

    {"http://127.0.0.1:#{port}", server}
  end

  defp read_headers(socket, received) do
    if String.contains?(received, "\r\n\r\n") do
      received
    else
      {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
      read_headers(socket, received <> data)
    end
  end
end
