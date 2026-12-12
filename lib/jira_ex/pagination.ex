defmodule JiraEx.Pagination do
  @moduledoc """
  Eager and lazy pagination with explicit errors and loop detection.

  The callback receives pagination query options and returns `{:ok, page_map}`
  or `{:error, error}`. For POST search merge these into the JSON body instead
  of query parameters.

  Options: `:mode` (`:offset`, the default, or `:cursor`), `:item_key`
  (default `"values"`), `:page_size` (50), `:start_at` (0), and
  `:next_page_token` (optional initial cursor).

  Streams yield `{:ok, item}` and at most one terminal `{:error, error}`.
  `all/2` returns no partial success when any page fails. Offset pages advance
  by the actual number of returned items, not the requested page size.
  Empty offset pages terminate. Cursor pages may be empty when they provide
  a new cursor. Explicit `isLast` metadata takes precedence over page size.
  """

  alias JiraEx.Error

  @type page_function :: (keyword() -> {:ok, map()} | {:error, Error.t()})

  @doc "Collects all items, or returns the first error without partial results."
  @spec all(fetch_page :: page_function(), options :: keyword()) ::
          {:ok, [term()]} | {:error, Error.t()}
  def all(fetch_page, options \\ []) do
    fetch_page
    |> stream(options)
    |> Enum.reduce_while({:ok, []}, fn
      {:ok, item}, {:ok, items} -> {:cont, {:ok, [item | items]}}
      {:error, error}, _items -> {:halt, {:error, error}}
    end)
    |> reverse_result()
  end

  @doc "Lazily enumerates item tuples and terminal error tuples."
  @spec stream(fetch_page :: page_function(), options :: keyword()) :: Enumerable.t()
  def stream(fetch_page, options \\ []) when is_function(fetch_page, 1) do
    state = initial_state!(options)
    Stream.resource(fn -> state end, &next(fetch_page, &1), fn _ -> :ok end)
  end

  defp reverse_result({:ok, items}), do: {:ok, Enum.reverse(items)}
  defp reverse_result({:error, error}), do: {:error, error}

  defp initial_state!(options) do
    allowed = [:mode, :item_key, :page_size, :start_at, :next_page_token]

    if Keyword.keys(options) -- allowed != [],
      do: raise(ArgumentError, "unknown pagination option")

    state = %{
      mode: Keyword.get(options, :mode, :offset),
      item_key: Keyword.get(options, :item_key, "values"),
      page_size: Keyword.get(options, :page_size, 50),
      offset: Keyword.get(options, :start_at, 0),
      token: Keyword.get(options, :next_page_token),
      seen: MapSet.new(),
      done: false
    }

    unless valid_state?(state) do
      raise ArgumentError, "invalid pagination mode, page size, offset, item key, or token"
    end

    if state.token, do: %{state | seen: MapSet.new([state.token])}, else: state
  end

  defp valid_state?(state) do
    state.mode in [:offset, :cursor] and positive_integer?(state.page_size) and
      nonnegative_integer?(state.offset) and is_binary(state.item_key) and
      valid_token?(state.token)
  end

  defp positive_integer?(value), do: is_integer(value) and value > 0
  defp nonnegative_integer?(value), do: is_integer(value) and value >= 0
  defp valid_token?(nil), do: true
  defp valid_token?(value), do: is_binary(value) and value != ""

  defp next(_fetch_page, %{done: true} = state), do: {:halt, state}

  defp next(fetch_page, state) do
    case fetch_page.(query(state)) do
      {:ok, body} ->
        case page(body, state) do
          {:ok, items, state} -> {Enum.map(items, &{:ok, &1}), state}
          {:error, error} -> {[{:error, error}], %{state | done: true}}
        end

      {:error, error} ->
        {[{:error, error}], %{state | done: true}}
    end
  end

  defp query(%{mode: :offset} = state), do: [startAt: state.offset, maxResults: state.page_size]
  defp query(%{token: nil} = state), do: [maxResults: state.page_size]
  defp query(state), do: [maxResults: state.page_size, nextPageToken: state.token]

  defp page(body, state) when is_map(body) do
    items = Map.get(body, state.item_key)

    with :ok <- validate_page(body, items, state),
         {:ok, next_state} <- advance(body, items, state) do
      {:ok, items, next_state}
    end
  end

  defp page(_body, _state), do: {:error, Error.pagination("expected a JSON page object")}

  defp validate_page(body, items, state) do
    invalid =
      not is_list(items) or
        not optional_integer?(body, "total", 0) or
        not optional_integer?(body, "maxResults", 1) or
        not optional_integer?(body, "startAt", 0) or
        Map.get(body, "isLast") not in [nil, true, false] or
        (state.mode == :offset and Map.get(body, "startAt", state.offset) != state.offset)

    if invalid,
      do: {:error, Error.pagination("invalid pagination items or metadata")},
      else: :ok
  end

  defp optional_integer?(body, key, minimum) do
    case Map.fetch(body, key) do
      :error -> true
      {:ok, value} -> is_integer(value) and value >= minimum
    end
  end

  defp advance(body, items, %{mode: :offset} = state) do
    offset = state.offset + length(items)

    done =
      items == [] or
        offset_last?(body, items, offset, state.page_size)

    {:ok, %{state | offset: offset, done: done}}
  end

  defp advance(body, _items, state) do
    token = Map.get(body, "nextPageToken")

    cond do
      body["isLast"] == true ->
        {:ok, %{state | done: true}}

      token in [nil, ""] and body["isLast"] != false ->
        {:ok, %{state | done: true}}

      not is_binary(token) or token == "" ->
        {:error, Error.pagination("non-terminal cursor page is missing a token")}

      MapSet.member?(state.seen, token) ->
        {:error, Error.pagination("repeated pagination cursor token")}

      true ->
        {:ok, %{state | token: token, seen: MapSet.put(state.seen, token)}}
    end
  end

  defp offset_last?(%{"isLast" => is_last}, _items, _offset, _size) when is_boolean(is_last),
    do: is_last

  defp offset_last?(%{"total" => total}, _items, offset, _size) when is_integer(total),
    do: offset >= total

  defp offset_last?(body, items, _offset, size),
    do: length(items) < Map.get(body, "maxResults", size)
end
