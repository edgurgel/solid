defprotocol Solid.Matcher do
  @fallback_to_any true
  @doc "Assigns context to values"
  def match(_, _)
end

defimpl Solid.Matcher, for: Any do
  def match(data, []), do: {:ok, data}

  def match(%{__struct__: module}, _), do: {:error, {:protocol_not_implemented, module}}
  def match(_, _), do: {:error, :not_found}
end

defimpl Solid.Matcher, for: List do
  def match(data, []), do: {:ok, data}

  def match(data, ["first" | keys]), do: @protocol.match(List.first(data), keys)
  def match(data, ["last" | keys]), do: @protocol.match(List.last(data), keys)
  def match(data, ["size" | keys]), do: @protocol.match(length(data), keys)

  def match(data, [key | keys]) when is_integer(key) do
    case Enum.fetch(data, key) do
      {:ok, value} -> @protocol.match(value, keys)
      _ -> {:error, :not_found}
    end
  end

  def match(_data, _) do
    {:error, :not_found}
  end
end

defimpl Solid.Matcher, for: Map do
  def match(data, []) do
    {:ok, data}
  end

  # Maps are not ordered so these are here just for consistency with the Liquid implementation
  # as we must return something

  def match(data, [key | keys]) do
    case data do
      %{^key => value} when is_map(value) and not is_struct(value) ->
        match(value, keys)

      %{^key => value}
      when keys == [] and
             (is_binary(value) or is_list(value) or is_atom(value) or is_tuple(value)) ->
        {:ok, value}

      %{^key => value} ->
        @protocol.match(value, keys)

      _ ->
        # Check if the key is a special case
        case key do
          "first" -> @protocol.match(first_pair(data), keys)
          "size" -> @protocol.match(map_size(data), keys)
          _ -> {:error, :not_found}
        end
    end
  end

  # A key-value pair is a two-item list, so filters and lookups treat it like any other list
  defp first_pair(data) do
    case Enum.take(data, 1) do
      [{key, value}] -> [key, value]
      [] -> nil
    end
  end
end

defimpl Solid.Matcher, for: BitString do
  def match(current, []), do: {:ok, current}

  def match(data, ["size"]) do
    {:ok, Solid.StringHelper.grapheme_length(data)}
  end

  def match(data, ["first" | keys]), do: @protocol.match(String.first(data) || "", keys)
  def match(data, ["last" | keys]), do: @protocol.match(String.last(data) || "", keys)

  def match(_data, _keys), do: {:error, :not_found}
end

defimpl Solid.Matcher, for: Atom do
  def match(data, []), do: {:ok, data}
  def match(_data, _keys), do: {:error, :not_found}
end

defimpl Solid.Matcher, for: Tuple do
  def match(data, []), do: {:ok, data}

  def match(data, ["size"]) do
    {:ok, tuple_size(data)}
  end

  def match(data, ["first" | keys]), do: match(data, [0 | keys])
  def match(data, ["last" | keys]), do: match(data, [tuple_size(data) - 1 | keys])

  def match(data, [key | keys]) when is_integer(key) do
    try do
      elem(data, key)
      |> @protocol.match(keys)
    rescue
      ArgumentError -> {:error, :not_found}
    end
  end

  def match(_data, _), do: {:error, :not_found}
end
