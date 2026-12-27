defmodule Solid.Tags.CollectionSlice do
  @moduledoc false
  # Shared `offset`/`limit` slicing for the `for` and `tablerow` tags.

  @doc """
  Returns the items of `enumerable` from index `from` up to (not including)
  index `to`. A `nil` `to` means "until the end".

  A string is never sliced: it is iterated once, as a whole.

  A map yields its key-value pairs as two-item lists, `[key, value]`.

  A range with a step of 1 yields a range, or `[]` when the slice is empty.
  """
  @spec slice(Enumerable.t() | binary, integer, integer | nil) :: list | Range.t()
  def slice(string, _from, _to) when is_binary(string), do: [string]
  def slice(list, 0, nil) when is_list(list), do: list

  def slice(map, from, to) when is_map(map) and not is_struct(map) do
    map
    |> Enum.map(fn {key, value} -> [key, value] end)
    |> slice(from, to)
  end

  # A range stays a range, so a huge one is never materialized
  def slice(%Range{first: first, last: last, step: 1}, from, to) do
    start = max(from, 0)
    size = last - first + 1
    stop = if to, do: min(to, size), else: size

    if stop > start, do: (first + start)..(first + stop - 1)//1, else: []
  end

  def slice(enumerable, from, nil), do: Enum.slice(enumerable, max(from, 0)..-1//1)

  def slice(enumerable, from, to) do
    start = max(from, 0)

    # Enum.slice/3 is O(count) on ranges, so a huge range is never materialized
    if to > start, do: Enum.slice(enumerable, start, to - start), else: []
  end
end
