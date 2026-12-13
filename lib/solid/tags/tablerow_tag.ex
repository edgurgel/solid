defmodule Solid.Tags.TablerowTag do
  @moduledoc """
  Generates an HTML table. Must be wrapped in opening <table> and closing </table> HTML tags.

  Input:

  <table>
  {% tablerow product in collection.products %}
  {{ product.title }}
  {% endtablerow %}
  </table>

  Output:

  <table>
    <tr class="row1">
      <td class="col1">
        Cool Shirt
      </td>
      <td class="col2">
        Alien Poster
      </td>
      <td class="col3">
        Batman Poster
      </td>
      <td class="col4">
        Bullseye Shirt
      </td>
      <td class="col5">
        Another Classic Vinyl
      </td>
      <td class="col6">
        Awesome Jeans
      </td>
    </tr>
  </table>
  """

  alias Solid.{Argument, Parser, Variable}
  alias Solid.Tags.CollectionSlice

  import Solid.NumberHelper, only: [to_integer: 1]

  @typep parameter :: :limit | :offset | :cols

  @type t :: %__MODULE__{
          loc: Parser.Loc.t(),
          variable: Variable.t(),
          enumerable: Argument.t(),
          parameters: %{parameter => Argument.t()},
          body: [Parser.entry()],
          blank: boolean
        }

  @enforce_keys [:loc, :variable, :enumerable, :parameters, :body]
  defstruct [:loc, :variable, :enumerable, :parameters, :body, blank: false]

  @behaviour Solid.Tag

  @impl true
  def parse("tablerow", loc, context) do
    with {:ok, tokens, context} <- Solid.Lexer.tokenize_tag_end(context),
         {:ok, variable, tokens} <- Variable.parse_name(tokens),
         {:ok, tokens} <- consume_in(tokens),
         {:ok, enumerable, tokens} <- Argument.parse(tokens),
         {:ok, parameters, tokens} <- parse_parameters(tokens),
         {:end, [{:end, _}]} <- {:end, tokens},
         {:ok, body, _tag_name, _tokens, context} <-
           Parser.parse_until(context, ~w(endtablerow), "Expected endtablerow") do
      # The body keeps its whitespace even when it is blank, as every cell is
      # rendered inside its own `<td>`. An enclosing tag still treats a tablerow
      # with a blank body as blank, even though it renders `<tr>` and `<td>`.
      #
      # `blank` is stored so that an enclosing tag reads it instead of walking
      # the body again
      {:ok,
       %__MODULE__{
         loc: loc,
         enumerable: enumerable,
         variable: variable,
         parameters: parameters,
         body: body,
         blank: Solid.Block.blank?(body)
       }, context}
    else
      {:end, tokens} -> {:error, "Unexpected token", Parser.meta_head(tokens)}
      error -> error
    end
  end

  defp consume_in(tokens) do
    case tokens do
      [{:identifier, _meta, "in"} | tokens] -> {:ok, tokens}
      _ -> {:error, "Expected 'in'", Parser.meta_head(tokens)}
    end
  end

  defp drop_comma([{:comma, _meta} | tokens]), do: tokens
  defp drop_comma(tokens), do: tokens

  defp parse_parameters(tokens, acc \\ %{}) do
    tokens
    |> drop_comma
    |> case do
      [{:end, _}] = tokens ->
        {:ok, acc, tokens}

      [{:identifier, _, param}, {:colon, _} | tokens] when param in ~w(limit offset cols) ->
        case Argument.parse(tokens) do
          {:ok, argument, tokens} ->
            parse_parameters(tokens, Map.put(acc, String.to_existing_atom(param), argument))

          _ ->
            {:error, "Invalid parameter for #{param}", Parser.meta_head(tokens)}
        end

      _ ->
        {:error, "Expected parameters are offset, limit and cols", Parser.meta_head(tokens)}
    end
  end

  defimpl Solid.Block do
    def blank?(tag), do: tag.blank
  end

  defimpl Solid.Renderable do
    def render(tag, context, options) do
      with {:ok, enumerable, context} <- enumerable(tag.enumerable, context, options),
           {:ok, enumerable, length, context} <-
             apply_parameters(enumerable, tag, context, options) do
        render_table_row(enumerable, length, tag, context, options)
      else
        # nil and false render nothing at all, not even an empty row
        {:skip, context} ->
          {"", context}

        {:error, message, context} ->
          exception = %Solid.ArgumentError{loc: tag.loc, message: message}
          context = Solid.Context.put_errors(context, exception)
          {Exception.message(exception), context}
      end
    end

    defp set_enumerable_value(acc_context, key, value) do
      iteration_vars = Map.put(acc_context.iteration_vars, key, value)
      %{acc_context | iteration_vars: iteration_vars}
    end

    defp render_table_row([], _length, _tag, context, _options) do
      {~s(<tr class="row1">\n</tr>\n), context}
    end

    defp render_table_row(enumerable, length, tag, context, options) do
      enumerable_key = tag.variable.identifier
      {:ok, cols, context} = cols(length, tag, context, options)
      # With cols of 0 or less every cell goes in one row, and no cell is the last column
      row_size = if cols > 0, do: cols, else: length

      # Row and column come from the index, so that a range is walked without building a list
      try do
        {_index, html, context} =
          Enum.reduce(enumerable, {1, [], context}, fn item, {index, acc, context} ->
            row = div(index - 1, row_size) + 1
            col = rem(index - 1, row_size) + 1
            acc = if col == 1, do: [open_row(row) | acc], else: acc

            context =
              context
              |> set_enumerable_value(enumerable_key, item)
              |> put_tablerowloop(col, row, cols, index, length)

            {acc, context} =
              try do
                {content, context} = Solid.render(tag.body, context, options)
                {[~s(<td class="col#{col}">#{content}</td>) | acc], context}
              catch
                {:break_exp, result, context} ->
                  throw({:result, [~s(<td class="col#{col}">#{result}</td>) | acc], context})

                {:continue_exp, result, context} ->
                  {[~s(<td class="col#{col}">#{result}</td>) | acc], context}
              end

            acc = if col == row_size, do: ["</tr>\n" | acc], else: acc
            {index + 1, acc, context}
          end)

        context = cleanup_context(context, enumerable_key)
        {Enum.reverse(close_row(html)), context}
      catch
        {:result, result, context} ->
          context = cleanup_context(context, enumerable_key)
          {Enum.reverse(["</tr>\n" | result]), context}
      end
    end

    defp open_row(1), do: ~s(<tr class="row1">\n)
    defp open_row(row), do: ~s(<tr class="row#{row}">)

    # The last row is closed here when it has fewer cells than a full row
    defp close_row(["</tr>\n" | _] = html), do: html
    defp close_row(html), do: ["</tr>\n" | html]

    defp cleanup_context(context, enumerable_key) do
      iteration_vars = Map.drop(context.iteration_vars, [enumerable_key, "tablerowloop"])
      %{context | iteration_vars: iteration_vars}
    end

    defp put_tablerowloop(context, col, row, cols_max, index, length) do
      tablerowloop = build_tablerowloop(col, row, cols_max, index, length)
      iteration_vars = Map.put(context.iteration_vars, "tablerowloop", tablerowloop)
      %{context | iteration_vars: iteration_vars}
    end

    defp build_tablerowloop(col, row, cols_max, index, length) do
      %{
        "col" => col,
        "col0" => col - 1,
        "col_first" => col == 1,
        "col_last" => col == cols_max,
        "first" => col == 1 and row == 1,
        "row" => row,
        "index" => index,
        "index0" => index - 1,
        "last" => index == length,
        "length" => length,
        "rindex" => length - index + 1,
        "rindex0" => length - index
      }
    end

    defp enumerable(enumerable, context, options) do
      {:ok, enumerable, context} = Argument.get(enumerable, context, [], options)

      case enumerable do
        falsy when falsy in [nil, false] ->
          {:skip, context}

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

        # Anything else (numbers, true, structs) is not iterable
        _ ->
          {:ok, [], context}
      end
    end

    defp apply_parameters(enumerable, tag, context, options) do
      with {:ok, from, context} <- offset(tag, context, options),
           {:ok, limit, context} <- limit(tag, context, options) do
        to = if limit, do: from + limit
        segment = CollectionSlice.slice(enumerable, from, to)
        # tablerowloop.length and the default cols count the segment, not the collection
        {:ok, segment, Enum.count(segment), context}
      end
    end

    defp offset(tag, context, options) do
      if argument = tag.parameters[:offset] do
        {:ok, offset, context} = Argument.get(argument, context, [], options)

        case to_integer(offset) do
          {:ok, offset} -> {:ok, offset, context}
          {:error, _message} -> {:ok, 0, context}
        end
      else
        {:ok, 0, context}
      end
    end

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

    defp cols(length, tag, context, options) do
      if argument = tag.parameters[:cols] do
        {:ok, cols, context} = Argument.get(argument, context, [], options)

        case to_integer(cols) do
          {:ok, cols} -> {:ok, cols, context}
          {:error, _message} -> {:ok, length, context}
        end
      else
        {:ok, length, context}
      end
    end
  end
end
