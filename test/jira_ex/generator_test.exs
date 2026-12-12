defmodule JiraEx.GeneratorTest do
  use ExUnit.Case, async: true

  @methods ~w(get post put patch delete head options)

  test "covers every upstream method/path exactly once with callable functions" do
    spec = Jason.decode!(File.read!("priv/openapi/jira-v3.json"))

    expected =
      for {path, methods} <- spec["paths"],
          {method, _operation} <- methods,
          method in @methods,
          do: {method, path}

    actual = Enum.map(JiraEx.Operations.all(), &{&1.method, &1.path})
    assert Enum.sort(actual) == Enum.sort(expected)
    assert length(actual) == length(Enum.uniq(actual))

    for operation <- JiraEx.Operations.all() do
      assert Code.ensure_loaded?(operation.module)

      assert function_exported?(
               operation.module,
               operation.function,
               length(operation.path_params) + 2
             )
    end
  end

  test "generation is reproducible and the checked-in sources match" do
    spec = Jason.decode!(File.read!("priv/openapi/jira-v3.json"))
    files = JiraEx.Generator.files(spec)
    assert files == JiraEx.Generator.files(spec)

    for {path, content} <- files do
      assert File.read!(path) == content
    end
  end

  test "fails explicitly on normalized operation-name collisions" do
    spec = %{
      "paths" => %{
        "/one" => %{"get" => %{"operationId" => "getThing", "tags" => ["Things"]}},
        "/two" => %{"get" => %{"operationId" => "get_thing", "tags" => ["Things"]}}
      }
    }

    assert_raise ArgumentError, ~r/collision/, fn -> JiraEx.Generator.files(spec) end
  end

  test "rejects duplicate operation IDs across resource modules" do
    spec = %{
      "paths" => %{
        "/one" => %{"get" => %{"operationId" => "getThing", "tags" => ["One"]}},
        "/two" => %{"get" => %{"operationId" => "getThing", "tags" => ["Two"]}}
      }
    }

    assert_raise ArgumentError, ~r/duplicate operation ID/, fn -> JiraEx.Generator.files(spec) end
  end

  test "does not silently generate unsupported parameter locations" do
    spec = %{
      "paths" => %{
        "/one" => %{
          "get" => %{
            "operationId" => "getThing",
            "parameters" => [%{"name" => "session", "in" => "cookie", "required" => true}]
          }
        }
      }
    }

    assert_raise ArgumentError, ~r/unsupported.*location/, fn -> JiraEx.Generator.files(spec) end
  end

  test "resolves shared OpenAPI parameters and applies path-level parameters" do
    spec = %{
      "components" => %{
        "parameters" => %{
          "Id" => %{
            "name" => "id",
            "in" => "path",
            "required" => true,
            "schema" => %{"type" => "string"}
          }
        }
      },
      "paths" => %{
        "/rest/api/3/things/{id}" => %{
          "parameters" => [%{"$ref" => "#/components/parameters/Id"}],
          "get" => %{"operationId" => "getThing", "tags" => ["Things"]}
        }
      }
    }

    operation = hd(JiraEx.Generator.operations(spec))
    assert operation.path_params == ["id"]
    assert hd(operation.parameters).name == "id"
    assert hd(operation.parameters).type == "string"
  end
end
