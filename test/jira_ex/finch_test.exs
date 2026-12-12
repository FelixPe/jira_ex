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

  defp read_headers(socket, received) do
    if String.contains?(received, "\r\n\r\n") do
      received
    else
      {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
      read_headers(socket, received <> data)
    end
  end
end
