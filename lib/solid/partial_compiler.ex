defmodule Solid.PartialCompiler do
  @moduledoc false

  alias Solid.{RenderPlan, Variable}

  @filters Solid.FilterDispatch.builtins()

  @on_load :init_pattern
  defp init_pattern do
    key = {__MODULE__, :brace}

    if :persistent_term.get(key, nil) == nil,
      do: :persistent_term.put(key, :binary.compile_pattern("{"))

    :ok
  end

  # Read text and simple output expressions directly into the render plan.
  # Evaluate data and filters only after validating the whole template.
  def compile(text) do
    scan(text, text, :persistent_term.get({__MODULE__, :brace}), [])
  end

  defp scan("", _, _, acc), do: {:ok, RenderPlan.partial_plan(:lists.reverse(acc))}

  defp scan(text, source, pattern, acc) do
    case :binary.match(text, pattern) do
      :nomatch when acc == [] ->
        {:ok, text}

      :nomatch ->
        {:ok, RenderPlan.partial_plan(:lists.reverse(acc, [text]))}

      {pos, 1} ->
        with <<before::binary-size(^pos), "{{", rest::binary>> <- text,
             {:out, value, rest} <- output(rest, source, acc) do
          acc = if pos == 0, do: acc, else: [before | acc]
          scan(rest, source, pattern, [{:out, value} | acc])
        else
          _ -> parse_remainder(source, text, acc)
        end
    end
  end

  # Resume at the start of this text run so a trimming delimiter can
  # remove the preceding whitespace. Completed outputs need no second parse.
  defp parse_remainder(source, rest, acc) do
    case Solid.Parser.parse_remainder(source, rest) do
      {:ok, tree} -> {:ok, RenderPlan.partial_remainder(acc, tree)}
      {:error, errors} -> {:error, Solid.template_error(source, errors)}
    end
  end

  # Outputs of consecutive fields on one object can share the validated
  # object name. A different prefix goes through the normal scanner.
  @compile {:inline, output: 3, output: 2, output_end: 3, identifier: 1}

  defp output(text, source, [{:out, {:get, [name, _]}} | _]) do
    size = byte_size(name)

    case text do
      <<" ", ^name::binary-size(^size), ".", field::binary>> -> output_field(name, field)
      <<^name::binary-size(^size), ".", field::binary>> -> output_field(name, field)
      _ -> output(text, source)
    end
  end

  defp output(text, source, _), do: output(text, source)

  defp output_field(name, field) do
    size = Solid.Lexer.identifier_size(field)

    case field do
      <<key::binary-size(^size), " }}", tail::binary>> when key != "contains" ->
        {:out, {:get, [name, key]}, tail}

      <<key::binary-size(^size), "}}", tail::binary>> when key != "contains" ->
        {:out, {:get, [name, key]}, tail}

      _ ->
        nil
    end
  end

  # Only accept a complete output. Comparisons, other punctuation or
  # whitespace control return to the full grammar before evaluation.
  defp output(" " <> text, source), do: output(text, source)

  defp output(<<c, _::binary>> = text, source) when c in [?', ?"] do
    size = Solid.Lexer.quoted_size(text)

    case text do
      <<_, value::binary-size(^size), _, " ", rest::binary>> -> output_end(rest, source, value)
      <<_, value::binary-size(^size), _, rest::binary>> -> output_end(rest, source, value)
      _ -> nil
    end
  end

  defp output(text, source) do
    with {name, rest} <- identifier(text) do
      case rest do
        "." <> field ->
          with {key, rest} <- identifier(field),
               do: output_end(rest, source, {:get, [name, key]})

        rest ->
          unless Variable.literal?(name), do: output_end(rest, source, {:get, [name]})
      end
    end
  end

  defp output_end("}}" <> tail, _, value), do: {:out, value, tail}
  defp output_end(_, :argument, _), do: nil
  defp output_end("| " <> filter, source, value), do: output_filter(filter, source, value)
  defp output_end("|" <> filter, source, value), do: output_filter(filter, source, value)
  defp output_end(_, _, _), do: nil

  # Limit the prefix that would need to be scanned to locate a failed filter.
  defp output_filter(text, source, _) when byte_size(source) - byte_size(text) > 4096, do: nil

  defp output_filter(text, source, input) do
    filter_call(text, {source, byte_size(source) - byte_size(text)}, input)
  end

  # Match a built-in filter and its delimiter in one pass. This avoids
  # slicing off the name and allocating an intermediate pair of arities.
  for {{name, 1}, op} <- @filters, ending <- ["}}", " }}"] do
    defp filter_call(<<unquote(name <> ending), tail::binary>>, loc, input) do
      {:out, {:call, unquote(Macro.escape(op)), loc, input}, tail}
    end
  end

  for {{name, 2}, op} <- @filters do
    defp filter_call(<<unquote(name <> ":"), arg::binary>>, loc, input) do
      filter_argument(arg, unquote(Macro.escape(op)), loc, input)
    end
  end

  defp filter_call(_, _, _), do: nil

  defp filter_argument(arg, op, loc, input) do
    with {:out, value, tail} <- output(arg, :argument),
         do: {:out, {:call, op, loc, input, value}, tail}
  end

  defp identifier(text) do
    size = Solid.Lexer.identifier_size(text)

    case text do
      <<name::binary-size(^size), " ", rest::binary>> when name != "contains" -> {name, rest}
      <<name::binary-size(^size), rest::binary>> when name != "contains" -> {name, rest}
      _ -> nil
    end
  end
end
