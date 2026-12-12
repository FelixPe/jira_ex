defmodule JiraEx.PaginationTest do
  use ExUnit.Case, async: true

  alias JiraEx.Pagination

  test "advances offsets by actual result count and respects server page limits" do
    fetch = fn
      [startAt: 0, maxResults: 50] ->
        {:ok, %{"startAt" => 0, "maxResults" => 2, "total" => 3, "values" => ["a", "b"]}}

      [startAt: 2, maxResults: 50] ->
        {:ok, %{"startAt" => 2, "maxResults" => 2, "total" => 3, "values" => ["c"]}}
    end

    assert {:ok, ["a", "b", "c"]} = Pagination.all(fetch)
  end

  test "isLast false overrides a short offset page" do
    fetch = fn
      [startAt: 0, maxResults: 50] ->
        {:ok, %{"isLast" => false, "values" => [1]}}

      [startAt: 1, maxResults: 50] ->
        {:ok, %{"isLast" => true, "values" => [2]}}
    end

    assert {:ok, [1, 2]} = Pagination.all(fetch)
  end

  test "empty offset pages terminate even when total changes" do
    assert {:ok, []} =
             Pagination.all(fn _ ->
               {:ok, %{"total" => 100, "isLast" => false, "values" => []}}
             end)
  end

  test "supports custom item keys and cursor search" do
    fetch = fn
      [maxResults: 2] ->
        {:ok, %{"issues" => [%{"id" => "1"}], "nextPageToken" => "next", "isLast" => false}}

      [maxResults: 2, nextPageToken: "next"] ->
        {:ok, %{"issues" => [%{"id" => "2"}], "isLast" => true}}
    end

    assert {:ok, [%{"id" => "1"}, %{"id" => "2"}]} =
             Pagination.all(fetch, mode: :cursor, item_key: "issues", page_size: 2)
  end

  test "cursor pagination can advance through an empty intermediate page" do
    fetch = fn
      [maxResults: 50] -> {:ok, %{"values" => [], "nextPageToken" => "next"}}
      [maxResults: 50, nextPageToken: "next"] -> {:ok, %{"values" => [1], "isLast" => true}}
    end

    assert {:ok, [1]} = Pagination.all(fetch, mode: :cursor)
  end

  test "repeated cursor tokens produce an explicit error" do
    fetch = fn _ -> {:ok, %{"values" => [1], "nextPageToken" => "same"}} end
    assert {:error, error} = Pagination.all(fetch, mode: :cursor)
    assert error.reason == :pagination
    assert Exception.message(error) =~ "repeated"
  end

  test "propagates a later failure instead of returning partial success" do
    error = %JiraEx.Error{reason: :http, status: 429}

    fetch = fn
      [startAt: 0, maxResults: 50] -> {:ok, %{"values" => [1], "isLast" => false}}
      [startAt: 1, maxResults: 50] -> {:error, error}
    end

    assert {:error, ^error} = Pagination.all(fetch)
    assert [{:ok, 1}, {:error, ^error}] = Pagination.stream(fetch) |> Enum.to_list()
  end

  test "lazy streams only fetch enough pages to satisfy the consumer" do
    fetch = fn [startAt: 0, maxResults: 50] ->
      send(self(), :fetched)
      {:ok, %{"values" => [1, 2], "isLast" => false}}
    end

    stream = Pagination.stream(fetch)
    refute_received :fetched
    assert [{:ok, 1}] = Enum.take(stream, 1)
    assert_received :fetched
    refute_received :fetched
  end

  test "malformed pages and non-progress offsets produce errors" do
    for body <- [
          %{},
          %{"values" => %{}},
          %{"values" => [1], "total" => -1},
          %{"values" => [1], "maxResults" => nil},
          %{"values" => [1], "startAt" => 7},
          %{"values" => [1], "isLast" => "false"}
        ] do
      assert {:error, %{reason: :pagination}} = Pagination.all(fn _ -> {:ok, body} end)
    end
  end

  test "cursor metadata cannot claim more pages without a token" do
    assert {:error, error} =
             Pagination.all(fn _ -> {:ok, %{"values" => [1], "isLast" => false}} end,
               mode: :cursor
             )

    assert Exception.message(error) =~ "token"
  end

  test "supports a nonzero starting offset and rejects invalid options" do
    assert {:ok, [5]} =
             Pagination.all(
               fn [startAt: 5, maxResults: 2] ->
                 {:ok, %{"values" => [5], "isLast" => true}}
               end,
               start_at: 5,
               page_size: 2
             )

    for options <- [[mode: :invalid], [page_size: 0], [start_at: -1], [typo: true]] do
      assert_raise ArgumentError, fn -> Pagination.stream(fn _ -> {:ok, %{}} end, options) end
    end
  end
end
