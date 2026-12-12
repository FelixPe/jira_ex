defmodule JiraEx.ContractsTest do
  use ExUnit.Case, async: true

  test "every generated operation routes requests and preserves decoded responses" do
    client = JiraEx.client("https://example.net", plug: {Req.Test, __MODULE__})

    for operation <- JiraEx.Operations.all() do
      params =
        for parameter <- operation.parameters,
            parameter.location == "query" and parameter.required,
            do: {parameter.name, parameter_value(parameter.type)}

      headers =
        for parameter <- operation.parameters,
            parameter.location == "header" and parameter.required,
            do: {parameter.name, "required-header"}

      options = [params: params, headers: headers] ++ body_options(operation)
      path_values = Enum.map(operation.path_params, fn _ -> "123" end)
      expected_path = Regex.replace(~r/\{[^}]+\}/, operation.path, "123")

      Req.Test.expect(__MODULE__, fn conn ->
        assert conn.method == String.upcase(operation.method), operation.id
        assert conn.request_path == expected_path, operation.id
        conn = assert_body(conn, operation)
        Req.Test.json(conn, %{"operation" => operation.id})
      end)

      assert {:ok, %{"operation" => operation.id}} ==
               apply(operation.module, operation.function, [client | path_values] ++ [options])
    end
  end

  defp parameter_value("array"), do: ["value"]
  defp parameter_value("boolean"), do: false
  defp parameter_value("integer"), do: 1
  defp parameter_value("number"), do: 1.5
  defp parameter_value(_type), do: "value"

  defp body_options(%{body_required: false}), do: []

  defp body_options(operation) do
    cond do
      "application/json" in operation.content_types ->
        [body: %{"probe" => true}]

      "multipart/form-data" in operation.content_types ->
        [body: [{"file", {"probe", filename: "probe.txt"}}]]

      "application/json-patch+json" in operation.content_types ->
        [body: [%{"op" => "remove", "path" => "/probe"}]]

      true ->
        [body: "probe"]
    end
  end

  defp assert_body(conn, %{body_required: false}), do: conn

  defp assert_body(conn, operation) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)

    cond do
      "application/json" in operation.content_types ->
        assert Jason.decode!(body) == %{"probe" => true}

      "multipart/form-data" in operation.content_types ->
        assert body =~ ~s(filename="probe.txt")
        assert Plug.Conn.get_req_header(conn, "x-atlassian-token") == ["no-check"]

      "application/json-patch+json" in operation.content_types ->
        assert Jason.decode!(body) == [%{"op" => "remove", "path" => "/probe"}]

      true ->
        assert body == "probe"
    end

    conn
  end
end
