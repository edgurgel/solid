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
    def render(tag, context, options) do
      for_name = "#{tag.variable.identifier}-#{tag.enumerable}"

      with {:ok, enumerable, context} <- enumerable(tag.enumerable, context, options),
           {:ok, enumerable, context} <-
             apply_parameters(enumerable, tag, for_name, context, options) do
        do_for(enumerable, tag, for_name, context, options)
      else
        {:error, message, context} ->
          exception = %Solid.ArgumentError{loc: tag.loc, message: message}
          context = Solid.Context.put_errors(context, exception)
          {Exception.message(exception), context}
      end
    end

    defp do_for([], tag, _for_name, context, _options), do: {tag.else_body, context}

    # The body of a loop is a scope of its own, and scopes can't be nested
    # without limit
    defp do_for(enumerable, tag, for_name, context, options) do
      case Solid.Context.push_scope(context) do
        {:ok, loop_context} ->
          {result, loop_context} = do_loop(enumerable, tag, for_name, loop_context, options)
          {result, %{loop_context | scope_depth: context.scope_depth}}

        :error ->
          exception = %Solid.StackLevelError{loc: tag.loc}
          {Exception.message(exception), Solid.Context.put_errors(context, exception)}
      end
    end

    defp do_loop(
           enumerable,
           %Solid.Tags.ForTag{variable: variable} = tag,
           for_name,
           context,
           options
         ) do
      length = Enum.count(enumerable)
      enumerable_key = variable.identifier
      parent_forloop = context.iteration_vars["forloop"]

      try do
        # The index is counted here so that a range is walked without building a list
        {_index, result, context} =
          Enum.reduce(enumerable, {0, [], context}, fn v, {index, acc_result, acc_context} ->
            acc_context =
              acc_context
              |> set_enumerable_value(enumerable_key, v)
              |> maybe_put_forloop_map(for_name, enumerable_key, index, length, parent_forloop)

            try do
              {result, acc_context} = Solid.render(tag.body, acc_context, options)
              {index + 1, [result | acc_result], acc_context}
            catch
              {:break_exp, result, context} ->
                throw({:result, [result | acc_result], context})

              {:continue_exp, result, context} ->
                {index + 1, [result | acc_result], context}
            end
          end)

        context = cleanup_context(context, enumerable_key, parent_forloop)

        {Enum.reverse(result), context}
      catch
        {:result, result, context} ->
          context = cleanup_context(context, enumerable_key, parent_forloop)

          {Enum.reverse(result), context}
      end
    end

    defp cleanup_context(context, enumerable_key, parent_forloop) do
      context = %{
        context
        | iteration_vars: Map.delete(context.iteration_vars, enumerable_key)
      }

      if enumerable_key != "forloop" and parent_forloop != nil do
        %{
          context
          | iteration_vars: Map.put(context.iteration_vars, "forloop", parent_forloop)
        }
      else
        %{context | iteration_vars: Map.delete(context.iteration_vars, "forloop")}
      end
    end

    defp set_enumerable_value(acc_context, key, value) do
      iteration_vars = Map.put(acc_context.iteration_vars, key, value)
      %{acc_context | iteration_vars: iteration_vars}
    end

    defp maybe_put_forloop_map(acc_context, for_name, key, index, length, parent_forloop)
         when key != "forloop" do
      map = build_forloop_map(index, length, parent_forloop, for_name)
      iteration_vars = Map.put(acc_context.iteration_vars, "forloop", map)
      %{acc_context | iteration_vars: iteration_vars}
    end

    defp maybe_put_forloop_map(acc_context, _for_name, _key, _index, _length, _parent_forloop) do
      acc_context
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

    defp enumerable(enumerable, context, options) do
      {:ok, enumerable, context} = Argument.get(enumerable, context, [], options)
      enumerable = enumerable || []

      case enumerable do
        enumerable
        when is_list(enumerable) or (is_map(enumerable) and not is_struct(enumerable)) ->
          {:ok, enumerable, context}

        %Range{first: first, last: last} when first <= last ->
          {:ok, first..last, context}

        %Range{} ->
          {:ok, [], context}

        "" ->
          {:ok, [], context}

        # A non-empty string is iterated once, as a whole, ignoring offset and limit
        string when is_binary(string) ->
          {:ok, string, context}

        # Anything else (numbers, booleans, structs) is not iterable
        _ ->
          {:ok, [], context}
      end
    end

    defp apply_parameters(enumerable, tag, for_name, context, options) do
      with {:ok, from, context} <- offset(tag, for_name, context, options),
           {:ok, limit, context} <- limit(tag, context, options) do
        to = if limit, do: from + limit
        segment = CollectionSlice.slice(enumerable, from, to)
        # `offset: continue` resumes where this segment ends
        next_offset = from + Enum.count(segment)
        context = %{context | registers: Map.put(context.registers, for_name, next_offset)}
        {:ok, apply_reversed(segment, tag), context}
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
