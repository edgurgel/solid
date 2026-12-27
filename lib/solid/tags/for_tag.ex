defmodule Solid.Tags.ForTag do
  alias Solid.{Argument, Parser, Variable}
  alias Solid.Tags.CollectionSlice

  import Solid.NumberHelper, only: [to_integer: 1]

  @typep parameter :: :limit | :offset

  @type t :: %__MODULE__{
          loc: Parser.Loc.t(),
          variable: Variable.t(),
          enumerable: Argument.t(),
          reversed: boolean,
          parameters: %{parameter => Argument.t()},
          body: [Parser.entry()],
          else_body: [Parser.entry()],
          blank: boolean
        }

  @enforce_keys [:loc, :enumerable, :variable, :reversed, :parameters, :body, :else_body]
  defstruct [
    :loc,
    :enumerable,
    :variable,
    :reversed,
    :parameters,
    :body,
    :else_body,
    blank: false
  ]

  @behaviour Solid.Tag

  @impl true
  def parse("for", loc, context) do
    with {:ok, tokens, context} <- Solid.Lexer.tokenize_tag_end(context),
         {:ok, variable, tokens} <- Variable.parse_name(tokens),
         {:ok, tokens} <- consume_in(tokens),
         {:ok, enumerable, tokens} <- Argument.parse(tokens),
         {:ok, reversed, tokens} <- parse_reversed(tokens),
         {:ok, parameters, tokens} <- parse_parameters(tokens),
         {:end, [{:end, _}]} <- {:end, tokens},
         {:ok, body, tag_name, _tokens, context} <-
           Parser.parse_until(context, ~w(else endfor), "Expected endfor"),
         {:ok, else_body, context} <- parse_else_body(tag_name, context) do
      tag = %__MODULE__{
        loc: loc,
        enumerable: enumerable,
        variable: variable,
        reversed: reversed,
        parameters: parameters,
        body: body,
        else_body: else_body
      }

      {:ok, remove_blank_text_if_blank(tag), context}
    else
      {:end, tokens} -> {:error, "Unexpected token", Parser.meta_head(tokens)}
      error -> error
    end
  end

  # Whitespace is stripped from both the loop body and the else body, or from
  # neither: a body that is blank on its own keeps its whitespace when the other
  # one has output.
  #
  # The result is stored in `blank` so that an enclosing tag reads it instead of
  # walking this tag's bodies again
  defp remove_blank_text_if_blank(tag) do
    if Solid.Block.blank?(tag.body) and Solid.Block.blank?(tag.else_body) do
      %{
        tag
        | body: Parser.remove_text(tag.body),
          else_body: Parser.remove_text(tag.else_body),
          blank: true
      }
    else
      tag
    end
  end

  defp parse_else_body("endfor", context), do: {:ok, [], context}

  defp parse_else_body("else", context) do
    with {:ok, result, _tag_name, _tokens, context} <-
           Parser.parse_until(context, "endfor", "Expected endfor") do
      {:ok, result, context}
    end
  end

  defp consume_in(tokens) do
    case tokens do
      [{:identifier, _meta, "in"} | tokens] -> {:ok, tokens}
      _ -> {:error, "Expected 'in'", Parser.meta_head(tokens)}
    end
  end

  defp parse_reversed(tokens) do
    case tokens do
      [{:identifier, _meta, "reversed"} | tokens] -> {:ok, true, tokens}
      _ -> {:ok, false, tokens}
    end
  end

  defp parse_parameters(tokens, acc \\ %{}) do
    tokens
    |> drop_comma
    |> case do
      [{:end, _}] = tokens ->
        {:ok, acc, tokens}

      [{:identifier, _, param}, {:colon, _} | tokens] when param in ~w(limit offset) ->
        case Argument.parse(tokens) do
          {:ok, argument, tokens} ->
            parse_parameters(tokens, Map.put(acc, String.to_existing_atom(param), argument))

          _ ->
            {:error, "Invalid parameter for #{param}", Parser.meta_head(tokens)}
        end

      _ ->
        {:error, "Expected parameters are offset and limit", Parser.meta_head(tokens)}
    end
  end

  defp drop_comma([{:comma, _meta} | tokens]), do: tokens
  defp drop_comma(tokens), do: tokens

  defimpl Solid.Block do
    def blank?(tag), do: tag.blank
  end

  defimpl Solid.Renderable do
    def render(%{enumerable: {:planned, name, lookup}} = tag, context, options) do
      value = Solid.Renderer.lookup_variable(lookup, context)
      render_values(value, tag, name, context, options)
    end

    def render(tag, context, options) do
      name = "#{tag.variable.identifier}-#{tag.enumerable}"
      {:ok, value, context} = Argument.get(tag.enumerable, context, [], options)
      render_values(value, tag, name, context, options)
    end

    defp render_values(value, tag, name, context, options) do
      case apply_parameters(enumerable(value), tag, name, context, options) do
        {:ok, values, size, context} ->
          do_for(values, tag, name, size, context, options)

        {:error, message, context} ->
          exception = %Solid.ArgumentError{loc: tag.loc, message: message}
          context = Solid.Context.put_errors(context, exception)
          {Exception.message(exception), context}
      end
    end

    defp do_for([], tag, _for_name, _size, context, _options), do: {tag.else_body, context}

    defp do_for(enumerable, tag, for_name, size, context, options) do
      key = tag.variable.identifier
      parent = Map.get(context.iteration_vars, "forloop")

      {rows, context} =
        case tag.body do
          {:once, row} ->
            {[row], context}

          {:repeat, row} ->
            {List.duplicate(row, size), context}

          {:items, body} when context.lookup == :builtin ->
            Solid.Renderer.render_items(enumerable, key, body, context, options)

          body ->
            body =
              case body do
                {:items, entries} -> entries
                entries -> entries
              end

            loop = {key, size, parent, for_name}
            {rows, context} = render_rows(enumerable, 0, loop, body, context, options, [])
            {:lists.reverse(rows), context}
        end

      iteration_vars = Map.delete(context.iteration_vars, key)

      iteration_vars =
        if key != "forloop" and parent != nil do
          Map.put(iteration_vars, "forloop", parent)
        else
          Map.delete(iteration_vars, "forloop")
        end

      {rows, %{context | iteration_vars: iteration_vars}}
    end

    defp render_rows([], _index, _loop, _body, context, _options, acc), do: {acc, context}

    defp render_rows([value | rest], index, loop, body, context, options, acc) do
      render_row(value, rest, nil, 0, index, loop, body, context, options, acc)
    end

    # Walk ranges, including reversed segments, without allocating a new
    # Range for each row or forcing a potentially enormous list.
    defp render_rows(
           %Range{first: value, last: last, step: step},
           index,
           loop,
           body,
           context,
           options,
           acc
         ) do
      render_row(value, :range, last, step, index, loop, body, context, options, acc)
    end

    defp render_row(value, rest, last, step, index, loop, body, context, options, acc) do
      {key, length, parent, for_name} = loop

      vars =
        if key == "forloop" do
          Map.put(context.iteration_vars, key, value)
        else
          fields = build_forloop_map(index, length, parent, for_name)

          case context.iteration_vars do
            vars when map_size(vars) == 0 -> %{key => value, "forloop" => fields}
            %{^key => _, "forloop" => _} = vars -> %{vars | key => value, "forloop" => fields}
            vars -> Map.merge(vars, %{key => value, "forloop" => fields})
          end
        end

      result =
        try do
          Solid.render(body, %{context | iteration_vars: vars}, options)
        catch
          {:break_exp, row, context} -> {:break, row, context}
          {:continue_exp, row, context} -> {row, context}
        end

      case result do
        {:break, row, context} ->
          {[row | acc], context}

        {row, context} when rest == :range and value == last ->
          {[row | acc], context}

        {row, context} when rest == :range ->
          render_row(value + step, :range, last, step, index + 1, loop, body, context, options, [
            row | acc
          ])

        {row, context} ->
          render_rows(rest, index + 1, loop, body, context, options, [row | acc])
      end
    end

    defp build_forloop_map(index, length, parentloop, forloop_name) do
      %{
        "index" => index + 1,
        "index0" => index,
        "rindex" => length - index,
        "rindex0" => length - index - 1,
        "first" => index == 0,
        "last" => length == index + 1,
        "length" => length,
        "parentloop" => parentloop,
        "name" => forloop_name
      }
    end

    defp enumerable(value) do
      case value do
        enumerable
        when is_list(enumerable) or (is_map(enumerable) and not is_struct(enumerable)) ->
          enumerable

        %Range{first: first, last: last} when first <= last ->
          first..last

        %Range{} ->
          []

        "" ->
          []

        # A non-empty string is iterated once, as a whole, ignoring offset and limit
        string when is_binary(string) ->
          string

        # Anything else (numbers, booleans, structs) is not iterable
        _ ->
          []
      end
    end

    defp apply_parameters(enumerable, %{parameters: params} = tag, for_name, context, _options)
         when is_list(enumerable) and map_size(params) == 0 do
      size = length(enumerable)
      registers = Map.put(context.registers, for_name, size)
      {:ok, apply_reversed(enumerable, tag), size, %{context | registers: registers}}
    end

    defp apply_parameters(enumerable, tag, for_name, context, options) do
      with {:ok, from, context} <- offset(tag, for_name, context, options),
           {:ok, limit, context} <- limit(tag, context, options) do
        to = if limit, do: from + limit
        segment = CollectionSlice.slice(enumerable, from, to)
        # `offset: continue` resumes where this segment ends
        size = Enum.count(segment)
        next_offset = from + size
        context = %{context | registers: Map.put(context.registers, for_name, next_offset)}
        {:ok, apply_reversed(segment, tag), size, context}
      end
    end

    defp offset(tag, for_name, context, options) do
      if argument = tag.parameters[:offset] do
        if continue?(argument) do
          {:ok, context.registers[for_name] || 0, context}
        else
          {:ok, offset, context} = Argument.get(argument, context, [], options)

          case to_integer(offset) do
            {:ok, offset} -> {:ok, offset, context}
            {:error, message} -> {:error, message, context}
          end
        end
      else
        {:ok, 0, context}
      end
    end

    defp continue?(%Variable{identifier: "continue", accesses: []}) do
      true
    end

    defp continue?(_), do: false

    defp limit(tag, context, options) do
      if argument = tag.parameters[:limit] do
        {:ok, limit, context} = Argument.get(argument, context, [], options)

        case to_integer(limit) do
          {:ok, limit} -> {:ok, limit, context}
          {:error, message} -> {:error, message, context}
        end
      else
        {:ok, nil, context}
      end
    end

    defp apply_reversed(%Range{first: first, last: last, step: step}, %{reversed: true}),
      do: last..first//-step

    defp apply_reversed(enumerable, %{reversed: true}), do: Enum.reverse(enumerable)
    defp apply_reversed(enumerable, _tag), do: enumerable
  end
end
