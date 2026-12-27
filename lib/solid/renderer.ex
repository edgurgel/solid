defmodule Solid.Renderer do
  @moduledoc false

  alias Solid.{
    Argument,
    BinaryCondition,
    Context,
    FilterDispatch,
    Object,
    Partial,
    Renderable,
    Text
  }

  alias Solid.Tags.{BreakTag, ContinueTag, CounterTag, ForTag, RenderTag}

  # Run prepared instructions and raw parse tree entries in the same pass.
  # Keep assigns outside the context until a tag or caller can observe them.
  @spec render(list(), Context.t(), keyword()) :: {iolist(), Context.t()}
  def render(entries, context, options) do
    {output, vars, context} = run(entries, context.vars, context, nil, options, [])
    {output, put_vars(context, vars)}
  end

  # A for tag enters with the current assigns already in the context.
  def lookup_variable(lookup, context), do: value(lookup, context.vars, context, nil)

  @compile {:inline, put_vars: 2}
  defp put_vars(%{vars: vars} = context, vars), do: context
  defp put_vars(context, vars), do: %{context | vars: vars}

  # In an isolated render-for, a body of text and fields on the item
  # cannot change state or fall through to an outer scope. Build each
  # such row in order, without carrying the context through every field.
  def render_partial_items(items, key, body, context, opts) do
    if item_fields?(body, key) do
      {:lists.map(&field_row(body, &1), items), context}
    else
      render_items(items, key, body, context, opts)
    end
  end

  defp item_fields?([], _), do: true
  defp item_fields?([text | rest], key) when is_binary(text), do: item_fields?(rest, key)
  defp item_fields?([{:out, {:get, [key | _]}} | rest], key), do: item_fields?(rest, key)
  defp item_fields?(_, _), do: false

  defp field_row([], _), do: []
  defp field_row([text | rest], item) when is_binary(text), do: [text | field_row(rest, item)]

  defp field_row([{:out, {:get, [_, field]}} | rest], item)
       when not is_struct(item) and is_binary(:erlang.map_get(field, item)),
       do: [:erlang.map_get(field, item) | field_row(rest, item)]

  defp field_row([{:out, {:get, [_ | path]}} | rest], item),
    do: [Argument.stringify!(access(item, path)) | field_row(rest, item)]

  # Only fully prepared loops without references to forloop use this path.
  # Passing the current binding directly avoids two map updates per item.
  def render_items(values, key, entries, context, opts) do
    items(values, key, entries, context.vars, context, opts, [])
  end

  defp items([], _, _, vars, context, _, acc), do: {:lists.reverse(acc), put_vars(context, vars)}

  defp items([item | rest], key, body, vars, context, opts, acc) do
    {row, vars, context} = run(body, vars, context, {key, item}, opts, [])
    items(rest, key, body, vars, context, opts, [row | acc])
  end

  defp items(%Range{first: first, last: last, step: step}, key, body, vars, context, opts, acc) do
    range_items(first, last, step, key, body, vars, context, opts, acc)
  end

  defp range_items(item, last, step, key, body, vars, context, opts, acc) do
    {row, vars, context} = run(body, vars, context, {key, item}, opts, [])

    if item == last do
      {:lists.reverse([row | acc]), put_vars(context, vars)}
    else
      range_items(item + step, last, step, key, body, vars, context, opts, [row | acc])
    end
  end

  defp run([], vars, context, _binding, _opts, []), do: {[], vars, context}
  defp run([], vars, context, _binding, _opts, [_] = acc), do: {acc, vars, context}
  defp run([], vars, context, _binding, _opts, acc), do: {:lists.reverse(acc), vars, context}

  defp run([text], vars, context, _, _, acc) when is_binary(text),
    do: {:lists.reverse(acc, [text]), vars, context}

  defp run([text, {:out, {:get, _} = expr} | rest], vars, context, binding, opts, acc)
       when is_binary(text) do
    text_value = Argument.stringify!(value(expr, vars, context, binding))
    run(rest, vars, context, binding, opts, [text_value, text | acc])
  end

  defp run([text | rest], vars, context, binding, opts, acc) when is_binary(text) do
    run(rest, vars, context, binding, opts, [text | acc])
  end

  defp run([{:emit, output} | rest], vars, context, binding, opts, acc),
    do: run(rest, vars, context, binding, opts, [output | acc])

  defp run([{:render, name, args, loc} | rest], vars, context, binding, opts, acc) do
    {output, context} =
      case Partial.load(name, loc, context, opts) do
        {:ok, template, context, partial_opts} ->
          render_partial(args, template, vars, context, binding, partial_opts)

        {:error, output, context} ->
          {List.wrap(output), context}
      end

    run(rest, vars, context, binding, opts, [output | acc])
  end

  defp run([{:cycle, name, cycle} | rest], vars, context, binding, opts, acc) do
    {context, literal} = Context.advance_cycle(context, name, cycle)
    output = if literal, do: [literal.value], else: []
    run(rest, vars, context, binding, opts, [output | acc])
  end

  defp run([{:counter, op, key, loc} | rest], vars, context, binding, opts, acc) do
    count =
      if context.lookup == :builtin,
        do: read(context.counter_vars, key),
        else: Context.get_counter(context, [key])

    {output, context} = CounterTag.count(op, key, count || 0, loc, context)
    run(rest, vars, context, binding, opts, [output | acc])
  end

  defp run([%BreakTag{} | _], vars, context, _, _, acc),
    do: throw({:break_exp, :lists.reverse([[] | acc]), put_vars(context, vars)})

  defp run([%ContinueTag{} | _], vars, context, _, _, acc),
    do: throw({:continue_exp, :lists.reverse([[] | acc]), put_vars(context, vars)})

  defp run([{op, {:get, _} = expr} | rest], vars, context, binding, opts, acc)
       when op in [:out, :echo] or elem(op, 0) == :set do
    emit(op, value(expr, vars, context, binding), rest, vars, context, binding, opts, acc)
  end

  defp run([{op, expr} | rest], vars, context, binding, opts, acc)
       when op in [:out, :echo] or elem(op, 0) == :set do
    try do
      value(expr, vars, context, binding)
    catch
      {:filter_error, error} when elem(op, 0) == :set ->
        # A failed assignment leaves the old value intact.
        run(rest, vars, Context.put_errors(context, error), binding, opts, [[] | acc])

      {:filter_error, error} ->
        context = Context.put_errors(context, error)
        emit(op, Exception.message(error), rest, vars, context, binding, opts, acc)

      {:filter_error, error, fallback} ->
        context = Context.put_errors(context, error)
        emit(op, fallback, rest, vars, context, binding, opts, acc)
    else
      value -> emit(op, value, rest, vars, context, binding, opts, acc)
    end
  end

  defp run([node | rest], vars, context, binding, opts, acc)
       when elem(node, 0) in [:case, :block, :branch, :branch_chain] do
    {row, vars, context} = branch(node, vars, context, binding, opts)
    run(rest, vars, context, binding, opts, [row | acc])
  end

  defp run([%Text{text: text} | rest], vars, context, binding, opts, acc),
    do: run(rest, vars, context, binding, opts, [text | acc])

  defp run([entry | rest], vars, context, binding, opts, acc) do
    {result, vars, context} =
      try do
        case entry do
          {:guard, node} ->
            branch(node, vars, context, binding, opts)

          _ ->
            {result, context} = do_render(entry, put_vars(context, vars), opts)
            {result, context.vars, context}
        end
      catch
        {exp, result, context} when exp in [:break_exp, :continue_exp] ->
          throw({exp, :lists.reverse([result | acc]), context})
      end

    run(rest, vars, context, binding, opts, [result | acc])
  end

  defp render_partial({:for, key, expr}, template, vars, context, binding, opts) do
    case value(expr, vars, context, binding) do
      items when is_list(items) ->
        Partial.render_for(template, items, key, context, opts)

      item ->
        {row, context} = Partial.render(template, %{key => item}, context, opts)
        {[row], context}
    end
  end

  defp render_partial({:args, static, pairs}, template, vars, context, binding, opts) do
    args = bindings(pairs, static, vars, context, binding)
    {row, context} = Partial.render(template, args, context, opts)
    {[row], context}
  end

  defp bindings([], acc, _, _, _), do: acc

  defp bindings([{key, expr} | rest], acc, vars, context, binding) do
    acc = Map.put(acc, key, value(expr, vars, context, binding))
    bindings(rest, acc, vars, context, binding)
  end

  @compile {:inline, emit: 8}
  defp emit(:out, value, rest, vars, context, binding, opts, acc),
    do: run(rest, vars, context, binding, opts, [Argument.stringify!(value) | acc])

  defp emit(:echo, value, rest, vars, context, binding, opts, acc),
    do: run(rest, vars, context, binding, opts, [[Argument.stringify!(value)] | acc])

  defp emit({:set, name}, value, rest, vars, context, binding, opts, acc),
    do: run(rest, Map.put(vars, name, value), context, binding, opts, [[] | acc])

  defp do_render(%Object{argument: arg, filters: filters}, context, options) do
    {:ok, result, context} = Argument.render(arg, context, filters, options)
    {result, context}
  end

  defp do_render(tag, context, options) when is_struct(tag) do
    case Renderable.render(tag, context, options) do
      {[], _} = rendered ->
        rendered

      {[value], _} = rendered when is_binary(value) ->
        rendered

      # Partials and loops return rendered rows. A loop's unrendered else
      # entries still need to go through the renderer.
      {[row | _], _} = rendered
      when is_list(row) and tag.__struct__ in [ForTag, RenderTag] ->
        rendered

      {result, context} ->
        render(List.wrap(result), context, options)
    end
  end

  defp do_render(iolist, context, _options), do: {iolist, context}

  defp branch({:block, body}, vars, context, binding, opts),
    do: run(body, vars, context, binding, opts, [])

  defp branch({:case, subject, choices, default}, vars, context, binding, opts) do
    body = Map.get(choices, value(subject, vars, context, binding), default)
    run_body(body, vars, context, binding, opts)
  end

  defp branch({:branch, test, yes, no}, vars, context, binding, opts) do
    case condition(test, vars, context, binding) do
      {true, context} -> run_body(yes, vars, context, binding, opts)
      {false, context} -> run_body(no, vars, context, binding, opts)
      {:error, error, context} -> condition_error(error, vars, context)
    end
  end

  defp branch({:branch_chain, clauses, default}, vars, context, binding, opts),
    do: chain(clauses, default, vars, context, binding, opts)

  defp chain([], default, vars, context, binding, opts),
    do: run_body(default, vars, context, binding, opts)

  defp chain([{test, body} | rest], default, vars, context, binding, opts) do
    case condition(test, vars, context, binding) do
      {true, context} -> run_body(body, vars, context, binding, opts)
      {false, context} -> chain(rest, default, vars, context, binding, opts)
      {:error, error, context} -> condition_error(error, vars, context)
    end
  end

  defp condition_error(error, vars, context),
    do: {[Exception.message(error)], vars, Context.put_errors(context, error)}

  defp run_body([], vars, context, _, _), do: {[], vars, context}

  defp run_body([text] = body, vars, context, _, _) when is_binary(text),
    do: {body, vars, context}

  defp run_body(body, vars, context, binding, opts),
    do: run(body, vars, context, binding, opts, [])

  defp condition({:not, test}, vars, context, binding) do
    case condition(test, vars, context, binding) do
      {result, context} -> {not result, context}
      error -> error
    end
  end

  # Preserve Liquid's right-grouped syntax and left-to-right short circuit,
  # including errors and calls to host filters in failed branches.
  defp condition({op, left, right}, vars, context, binding) when op in [:and, :or] do
    case condition(left, vars, context, binding) do
      {result, context} when result == (op == :and) -> condition(right, vars, context, binding)
      other -> other
    end
  end

  defp condition({:truthy, expr}, vars, context, binding) do
    {value, context} = operand(expr, vars, context, binding)
    {Solid.UnaryCondition.eval(value), context}
  end

  defp condition({:compare, left, op, right, loc}, vars, context, binding) do
    {left, context} = operand(left, vars, context, binding)
    {right, context} = operand(right, vars, context, binding)

    case BinaryCondition.eval_op(left, op, right) do
      {:error, reason} -> {:error, %Solid.ArgumentError{message: reason, loc: loc}, context}
      result -> {result, context}
    end
  end

  defp operand(expr, vars, context, binding) when elem(expr, 0) in [:call, :filter] do
    {value(expr, vars, context, binding), context}
  catch
    {:filter_error, error} -> {Exception.message(error), Context.put_errors(context, error)}
    {:filter_error, error, fallback} -> {fallback, Context.put_errors(context, error)}
  end

  defp operand(expr, vars, context, binding), do: {value(expr, vars, context, binding), context}

  defguardp builtin(config, name)
            when is_nil(elem(config, 0)) or
                   (is_map(elem(config, 0)) and not is_map_key(elem(config, 0), name))

  defguardp plain(value)
            when is_binary(value) or is_number(value) or is_atom(value) or is_list(value) or
                   is_tuple(value) or (is_map(value) and not is_struct(value))

  defp value(literal, _, _, _) when not is_tuple(literal), do: literal

  defp value({:get, keys}, vars, %{lookup: mode} = context, _) when mode != :builtin,
    do: Context.lookup(put_vars(context, vars), keys)

  defp value({:get, [key]}, _vars, _context, {key, item}) when plain(item) and not is_nil(item),
    do: item

  defp value({:get, [key | [field] = path]}, vars, context, {key, item}) do
    case item do
      %{^field => value} when not is_struct(item) and plain(value) and not is_nil(value) -> value
      _ -> lookup_item(item, key, path, vars, context)
    end
  end

  defp value({:get, [key | keys]}, vars, context, {key, item}),
    do: lookup_item(item, key, keys, vars, context)

  defp value({:get, [key]}, vars, context, _binding) do
    case context.iteration_vars do
      %{^key => item} when plain(item) and not is_nil(item) ->
        item

      %{^key => item} ->
        lookup_item(item, key, [], vars, context)

      _ ->
        case vars do
          %{^key => item} when plain(item) and not is_nil(item) -> item
          %{^key => _} -> lookup_vars(key, [], vars, context)
          _ -> read(context.counter_vars, key)
        end
    end
  end

  defp value({:get, [key | [field] = path]}, vars, context, _binding) do
    case context.iteration_vars do
      %{^key => %{^field => value} = item}
      when not is_struct(item) and plain(value) and not is_nil(value) ->
        value

      _ ->
        lookup(key, path, vars, context)
    end
  end

  defp value({:get, [key | keys]}, vars, context, _binding), do: lookup(key, keys, vars, context)

  defp value({:path, path}, vars, context, binding) do
    keys = Enum.map(path, &value(&1, vars, context, binding))
    value({:get, keys}, vars, context, binding)
  end

  defp value({:range, first, last}, vars, context, binding) do
    first = value(first, vars, context, binding)
    last = value(last, vars, context, binding)
    Argument.range(first, last)
  end

  # Resolve operands before invoking a filter. Only exceptions from the
  # filter itself become Liquid errors. A custom table can override even a
  # built-in whose arity doesn't match the exported custom function.
  defp value({:call, {name, fun}, loc, input}, vars, context, binding) do
    v = value(input, vars, context, binding)

    if builtin(context.filter_config, name) do
      unary_filter(fun, loc, v)
    else
      dispatch(name, [v], loc, context)
    end
  end

  defp value({:call, {name, _} = op, loc, input, arg}, vars, context, binding) do
    v = value(input, vars, context, binding)
    a = value(arg, vars, context, binding)

    if builtin(context.filter_config, name) do
      binary_filter(op, loc, v, a)
    else
      dispatch(name, [v, a], loc, context)
    end
  end

  defp value({:call, {name, fun}, loc, input, x, y}, vars, context, binding) do
    v = value(input, vars, context, binding)
    a = value(x, vars, context, binding)
    b = value(y, vars, context, binding)

    if builtin(context.filter_config, name) do
      ternary_filter(fun, loc, v, a, b)
    else
      dispatch(name, [v, a, b], loc, context)
    end
  end

  defp value({:filter, name, loc, input, args, named}, vars, context, binding) do
    input = value(input, vars, context, binding)

    # Most custom filters take at most two positional arguments. Keep
    # their evaluation in order without allocating a mapping closure.
    args =
      case args do
        [] -> []
        [a] -> [value(a, vars, context, binding)]
        [a, b] -> [value(a, vars, context, binding), value(b, vars, context, binding)]
        _ -> Enum.map(args, &value(&1, vars, context, binding))
      end

    args =
      case named do
        [] ->
          args

        pairs ->
          kw = Map.new(pairs, fn {key, expr} -> {key, value(expr, vars, context, binding)} end)
          args ++ [kw]
      end

    dispatch(name, [input | args], loc, context)
  end

  defp dispatch(name, args, loc, context) do
    case FilterDispatch.apply_filter(name, args, loc, context.filter_config) do
      {:ok, result} -> result
      {:error, error} -> throw({:filter_error, locate(error)})
      {:error, error, fallback} -> throw({:filter_error, locate(error), fallback})
    end
  end

  # The partial scanner defers source positions until a filter fails.
  defp locate(%{loc: {_, _} = loc} = error), do: %{error | loc: Solid.Parser.filter_location(loc)}
  defp locate(error), do: error

  @compile {:inline, binary_filter: 4}
  defp binary_filter({"default", _}, _, a, _) when is_binary(a) and a != "", do: a

  defp binary_filter({"append", _}, _, a, b) when is_binary(a) and is_binary(b),
    do: Solid.StringHelper.concat(a, b)

  defp binary_filter({"prepend", _}, _, a, b) when is_binary(a) and is_binary(b),
    do: Solid.StringHelper.concat(b, a)

  defp binary_filter({"plus", _}, _, a, b) when is_integer(a) and is_integer(b), do: a + b
  defp binary_filter({"minus", _}, _, a, b) when is_integer(a) and is_integer(b), do: a - b
  defp binary_filter({"times", _}, _, a, b) when is_integer(a) and is_integer(b), do: a * b

  defp binary_filter({"modulo", _}, _, a, b) when is_integer(a) and is_integer(b) and b != 0,
    do: Integer.mod(a, b)

  defp binary_filter({_, fun}, loc, a, b), do: call_binary(fun, loc, a, b)

  for {function, arity} <- [unary_filter: 1, call_binary: 2, ternary_filter: 3] do
    args = Macro.generate_arguments(arity, __MODULE__)

    defp unquote(function)(fun, loc, unquote_splicing(args)) do
      fun.(unquote_splicing(args))
    rescue
      e in Solid.ArgumentError ->
        throw({:filter_error, %{e | loc: Solid.Parser.filter_location(loc)}})

      UndefinedFunctionError ->
        throw(
          {:filter_error,
           FilterDispatch.undefined_call_error(fun, Solid.Parser.filter_location(loc))}
        )

      e in ArgumentError ->
        throw(
          {:filter_error,
           %Solid.ArgumentError{
             message: Exception.message(e),
             loc: Solid.Parser.filter_location(loc)
           }}
        )
    end
  end

  # Check the whole path at each scope: a missing or nil field can fall
  # through to a value on a different object of the same name.
  @compile {:inline, read: 2, fetch: 3}
  defp read(data, key) do
    case data do
      %{^key => value} when plain(value) -> value
      %{^key => value} -> access(value, [])
      _ -> nil
    end
  end

  # A missing implementation stops the search. Only a genuine miss or a
  # nil match may expose a binding in the next scope.
  defp lookup_item(item, key, keys, vars, context) do
    case scoped(item, keys) do
      :next -> lookup_vars(key, keys, vars, context)
      {:ok, value} -> value
    end
  end

  defp lookup(key, keys, vars, context) do
    case context.iteration_vars do
      %{^key => item} -> lookup_item(item, key, keys, vars, context)
      _ -> lookup_vars(key, keys, vars, context)
    end
  end

  defp lookup_vars(key, keys, vars, context) do
    case vars do
      %{^key => item} ->
        case scoped(item, keys) do
          :next -> fetch(context.counter_vars, key, keys)
          {:ok, value} -> value
        end

      _ ->
        fetch(context.counter_vars, key, keys)
    end
  end

  defp scoped(nil, []), do: :next
  defp scoped(item, []) when plain(item), do: {:ok, item}

  defp scoped(data, [key | keys]) when is_map_key(data, key) and not is_struct(data),
    do: scoped(:erlang.map_get(key, data), keys)

  defp scoped(item, keys) do
    case Solid.Matcher.match(item, keys) do
      {:ok, nil} -> :next
      {:ok, value} -> {:ok, value}
      {:error, {:protocol_not_implemented, _}} -> {:ok, nil}
      _ -> :next
    end
  end

  defp fetch(data, key, keys) do
    case data do
      %{^key => value} -> access(value, keys)
      _ -> nil
    end
  end

  defp access(value, []) when plain(value), do: value

  defp access(data, [key | keys]) when is_map_key(data, key) and not is_struct(data),
    do: access(:erlang.map_get(key, data), keys)

  defp access(value, keys) do
    case Solid.Matcher.match(value, keys) do
      {:ok, result} -> result
      _ -> nil
    end
  end
end
