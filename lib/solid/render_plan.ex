defmodule Solid.RenderPlan do
  @moduledoc false

  alias Solid.{AccessLiteral, AccessVariable, FilterDispatch, Literal, Object, Text, Variable}

  alias Solid.Tags.{
    AssignTag,
    BreakTag,
    CaptureTag,
    CaseTag,
    CommentTag,
    ContinueTag,
    CounterTag,
    CycleTag,
    DocTag,
    EchoTag,
    ForTag,
    IfTag,
    IfchangedTag,
    InlineCommentTag,
    RawTag,
    RenderTag,
    TablerowTag
  }

  @type t :: [term()]
  # The fork used versions 1 to 3 with a different set of instructions.
  @version 4
  @filters FilterDispatch.builtins()

  def version, do: @version

  # Keep the tree for diagnostics and callers that inspect or transform it.
  # The plan holds syntax, never a render's values, matchers or filter overrides.
  @spec compile(Solid.Parser.parse_tree()) :: t() | nil
  def compile([%Text{}]), do: nil
  def compile([%Object{filters: []}]), do: nil
  def compile(entries), do: body(entries)

  def planned?(opts), do: !opts[:strict_variables] and not Keyword.has_key?(opts, :scopes)

  # Solid resolves the default filters before selecting the plan. The
  # two common option lists need no more lookups for strictness or scopes.
  @defaults {true, FilterDispatch.config(custom_filters: Solid.StandardFilter)}
  defp settings(custom_filters: Solid.StandardFilter), do: @defaults
  defp settings(custom_filters: Solid.StandardFilter, file_system: _), do: @defaults
  defp settings(opts), do: {planned?(opts), FilterDispatch.config(opts)}

  def select(template, context, opts) do
    {planned?, filters} = settings(opts)
    entries = if planned?, do: entries(template), else: template.parsed_template

    context = %{
      context
      | lookup: lookup_mode(context, opts),
        filter_config: filters,
        render_options: opts,
        partials: if(match?([{:render, _, _, _}], entries), do: :single)
    }

    {entries, context}
  end

  # A cached template may predate plans or hold instructions from a prior
  # release. Never run instructions from an incompatible version.
  def entries(%{plan: plan, plan_version: @version}) when is_list(plan), do: plan
  def entries(%{plan: plan, parsed_template: tree}) when is_list(plan), do: body(tree)
  def entries(%{parsed_template: tree}), do: tree

  defguardp ordinary_map(value) when is_map(value) and not is_struct(value)

  # Direct numeric lookups are only safe when the host hasn't installed an
  # Integer or Float implementation of the protocol.
  defp lookup_mode(context, opts)
       when ordinary_map(context.vars) and ordinary_map(context.iteration_vars) do
    cond do
      context.matcher_module == Solid.Matcher and ordinary_map(context.counter_vars) and
        Solid.Matcher.impl_for(0) == Solid.Matcher.Any and
          Solid.Matcher.impl_for(0.0) == Solid.Matcher.Any ->
        :builtin

      opts[:fast_scopes] == true and context.matcher_module != Solid.Matcher ->
        :fast_scopes

      true ->
        :matcher
    end
  end

  defp lookup_mode(_, _), do: :matcher

  # A partial can omit its tree when the caller uses ordinary variable
  # semantics. A read-only body also needs no per-row state for render-for.
  def partial(%{parsed_template: [%Text{text: text}]}), do: text
  def partial(%{plan: plan, plan_version: @version}) when is_list(plan), do: partial_plan(plan)
  def partial(%{parsed_template: tree}), do: partial_plan(body(tree))

  def partial_remainder([], [%Text{text: text}]), do: text
  def partial_remainder(prefix, tree), do: partial_plan(:lists.reverse(prefix, body(tree)))

  def partial_plan(plan) do
    if read_only?(plan) and simple_loop?(plan), do: {:inline, plan}, else: {:plan, plan}
  end

  defp read_only?([]), do: true
  defp read_only?([text | rest]) when is_binary(text), do: read_only?(rest)

  defp read_only?([{op, _} | rest]) when op in [:out, :echo, :emit],
    do: read_only?(rest)

  defp read_only?([{:branch, _, yes, no} | rest]),
    do: read_only?(yes) and read_only?(no) and read_only?(rest)

  defp read_only?([{:branch_chain, clauses, else_body} | rest]),
    do:
      Enum.all?(clauses, fn {_, b} -> read_only?(b) end) and read_only?(else_body) and
        read_only?(rest)

  defp read_only?([{:block, body} | rest]), do: read_only?(body) and read_only?(rest)
  defp read_only?(_), do: false

  defp body(entries), do: :lists.map(&entry/1, entries)
  defp entry(%Text{text: text}), do: text
  defp entry(%Object{} = object), do: {:out, expression(object)}
  defp entry(%EchoTag{object: object}), do: {:echo, expression(object)}

  defp entry(%AssignTag{argument: %Variable{original_name: name}, object: object}),
    do: {{:set, name}, expression(object)}

  defp entry(%CaptureTag{argument: %Variable{original_name: name}, body: [%Text{text: text}]}),
    do: {{:set, name}, text}

  defp entry(%CaptureTag{} = tag), do: %{tag | body: body(tag.body)}
  defp entry(%IfchangedTag{} = tag), do: %{tag | body: body(tag.body)}
  defp entry(%TablerowTag{} = tag), do: %{tag | body: body(tag.body)}

  defp entry(%CommentTag{}), do: {:emit, []}
  defp entry(%InlineCommentTag{}), do: {:emit, []}
  defp entry(%DocTag{}), do: {:emit, []}
  defp entry(%RawTag{text: text}), do: {:emit, [text]}

  defp entry(%CounterTag{operation: op, loc: loc, argument: %Variable{original_name: key}}),
    do: {:counter, op, key, loc}

  defp entry(%CycleTag{name: nil, values: values} = tag) do
    if Enum.all?(values, &match?(%Literal{value: v} when is_binary(v), &1)) do
      {name, cycle} = Solid.Context.prepare_cycle(values)
      {:cycle, name, cycle}
    else
      tag
    end
  end

  defp entry(%CaseTag{} = tag) do
    cases = Enum.map(tag.cases, fn {args, entries} -> {args, body(entries)} end)

    case choices(cases, %{}) do
      {choices, default} ->
        node = {:case, argument(tag.argument), choices, default}
        guard_exits(node, [default | Map.values(choices)])

      :unsupported ->
        %{tag | cases: cases}
    end
  end

  # Fold only conditions with no lookups or filters to evaluate.
  defp entry(
         %IfTag{
           condition: %Solid.UnaryCondition{
             argument: %Literal{value: value},
             child_condition: nil,
             argument_filters: []
           }
         } = tag
       ) do
    case {Solid.UnaryCondition.eval(value) == (tag.tag_name == :if), tag.elsifs} do
      {true, _} ->
        block(tag.body)

      {false, []} ->
        block(tag.else_body)

      {false, [{condition, entries} | rest]} ->
        entry(%{tag | tag_name: :if, condition: condition, body: entries, elsifs: rest})
    end
  end

  defp entry(%IfTag{} = tag) do
    test = condition(tag.condition)
    test = if tag.tag_name == :unless, do: {:not, test}, else: test
    yes = body(tag.body)
    no = body(tag.else_body)

    case tag.elsifs do
      [] ->
        guard_exits({:branch, test, yes, no}, [yes, no])

      elsifs ->
        clauses = [
          {test, yes}
          | Enum.map(elsifs, fn {cond, entries} -> {condition(cond), body(entries)} end)
        ]

        guard_exits({:branch_chain, clauses, no}, [no | Enum.map(clauses, &elem(&1, 1))])
    end
  end

  defp entry(%ForTag{} = tag) do
    name = "#{tag.variable.identifier}-#{tag.enumerable}"
    source = {:planned, name, argument(tag.enumerable)}
    %{tag | enumerable: source, body: loop_body(body(tag.body)), else_body: body(tag.else_body)}
  end

  defp entry(%RenderTag{template: name, arguments: {:for, {source, key}}, loc: loc}),
    do: {:render, name, {:for, key, argument(source)}, loc}

  defp entry(%RenderTag{template: name, arguments: {:with, {source, key}}, loc: loc}),
    do: {:render, name, bindings([{key, source}]), loc}

  defp entry(%RenderTag{template: name, arguments: args, loc: loc}),
    do: {:render, name, bindings(args), loc}

  # Custom tags retain their original structs and Renderable implementations.
  defp entry(tag), do: tag

  # Static arguments are immutable. Resolve the others in the original
  # order, and only after the file system and parser have succeeded.
  defp bindings(args) do
    {static, dynamic} =
      Enum.reduce(args, {%{}, []}, fn
        {key, %Literal{} = literal}, {static, dynamic} ->
          {Map.put(static, key, argument(literal)), dynamic}

        {key, value}, {static, dynamic} ->
          {static, [{key, argument(value)} | dynamic]}
      end)

    {:args, static, :lists.reverse(dynamic)}
  end

  # A duplicate key must run every matching branch. Numeric alternatives use
  # loose equality. Only unique string literals can be indexed in a map.
  defp choices([], choices), do: {choices, []}
  defp choices([{:else, body}], choices), do: {choices, body}
  defp choices([{[], _} | rest], choices), do: choices(rest, choices)

  defp choices([{[%Literal{value: key} | tail], body} | rest], choices)
       when is_binary(key) and not is_map_key(choices, key) do
    choices([{tail, body} | rest], Map.put(choices, key, body))
  end

  defp choices(_, _), do: :unsupported

  defp block([]), do: {:emit, []}
  defp block([%Text{text: text}]), do: {:emit, [text]}

  defp block(entries) do
    body = body(entries)
    guard_exits({:block, body}, [body])
  end

  # Only branches that can throw break or continue need a catch frame.
  # Nested branches have already been classified. Be conservative for tags.
  defp guard_exits(node, bodies) do
    if Enum.any?(
         bodies,
         &Enum.any?(&1, fn entry -> is_struct(entry) or match?({:guard, _}, entry) end)
       ),
       do: {:guard, node},
       else: node
  end

  defp loop_body(entries) do
    case static_row(entries, []) do
      :dynamic -> if simple_loop?(entries), do: {:items, entries}, else: entries
      static -> static
    end
  end

  defp static_row([], acc), do: {:repeat, :lists.reverse(acc)}
  defp static_row([text | rest], acc) when is_binary(text), do: static_row(rest, [text | acc])
  defp static_row([{:emit, out} | rest], acc), do: static_row(rest, [out | acc])
  defp static_row([%BreakTag{} | _], acc), do: {:once, :lists.reverse([[] | acc])}
  defp static_row([%ContinueTag{} | _], acc), do: {:repeat, :lists.reverse([[] | acc])}
  defp static_row(_, _), do: :dynamic

  # Omit forloop metadata only when the entire body can run with a single
  # binding. Indirect root keys and unrecognized tags may read the full scope.
  defp simple_loop?(list) when is_list(list), do: Enum.all?(list, &simple_loop?/1)
  defp simple_loop?({:get, [key | _]}), do: key != "forloop"
  defp simple_loop?({:path, _}), do: false
  defp simple_loop?({:guard, _}), do: false
  defp simple_loop?({:counter, _, _, _}), do: true
  defp simple_loop?({:cycle, _, _}), do: true

  defp simple_loop?({:render, _, {:for, _, source}, _}), do: simple_loop?(source)
  defp simple_loop?({:render, _, {:args, _, args}, _}), do: simple_loop?(args)

  defp simple_loop?({:case, subject, choices, default}),
    do: simple_loop?(subject) and simple_loop?(Map.values(choices)) and simple_loop?(default)

  defp simple_loop?({:call, _, _, input}), do: simple_loop?(input)
  defp simple_loop?({:call, _, _, input, a}), do: simple_loop?(input) and simple_loop?(a)

  defp simple_loop?({:call, _, _, input, a, b}),
    do: simple_loop?(input) and simple_loop?(a) and simple_loop?(b)

  defp simple_loop?({:filter, _, _, input, args, named}),
    do:
      simple_loop?(input) and simple_loop?(args) and
        Enum.all?(named, fn {_, v} -> simple_loop?(v) end)

  defp simple_loop?({:compare, left, _, right, _}), do: simple_loop?(left) and simple_loop?(right)
  defp simple_loop?(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> simple_loop?()
  defp simple_loop?(%Literal.Blank{}), do: true
  defp simple_loop?(%Literal.Empty{}), do: true
  defp simple_loop?(term), do: not is_map(term)

  defp condition(ast) do
    test = single_condition(ast)

    case ast.child_condition do
      nil -> test
      {op, child} -> {op, test, condition(child)}
    end
  end

  defp single_condition(%Solid.UnaryCondition{} = condition) do
    {:truthy, filters(condition.argument_filters, argument(condition.argument))}
  end

  defp single_condition(%Solid.BinaryCondition{} = condition) do
    left = operand(condition.left_argument, condition.left_argument_filters)
    right = operand(condition.right_argument, condition.right_argument_filters)
    {:compare, left, condition.operator, right, condition.loc}
  end

  defp operand(%Literal{value: value}, []), do: value
  defp operand(arg, filters), do: filters(filters, argument(arg))

  defp expression(object), do: filters(object.filters, argument(object.argument))

  defp argument(%Literal{value: %struct{}}) when struct in [Literal.Blank, Literal.Empty], do: ""
  defp argument(%Literal{value: value}), do: value

  defp argument(%Variable{identifier: name, accesses: accesses}) do
    keys =
      Enum.map(accesses, fn
        %AccessLiteral{value: value} -> value
        %AccessVariable{variable: variable} -> argument(variable)
      end)

    path = if name, do: [name | keys], else: keys
    if Enum.any?(keys, &is_tuple/1), do: {:path, path}, else: {:get, path}
  end

  defp argument(%Solid.Range{start: %Literal{value: a}, finish: %Literal{value: b}})
       when is_integer(a) and is_integer(b), do: a..b//1

  defp argument(%Solid.Range{start: first, finish: last}),
    do: {:range, argument(first), argument(last)}

  defp filters([], input), do: input

  defp filters([filter | rest], input) do
    %{function: name, loc: loc, positional_arguments: args, named_arguments: named} = filter
    args = Enum.map(args, &argument/1)
    op = if map_size(named) == 0, do: Map.get(@filters, {name, length(args) + 1})

    call =
      case {op, args} do
        {{_, _}, []} ->
          {:call, op, loc, input}

        {{_, _}, [a]} ->
          {:call, op, loc, input, a}

        {{_, _}, [a, b]} ->
          {:call, op, loc, input, a, b}

        _ ->
          pairs = Enum.map(named, fn {key, arg} -> {key, argument(arg)} end)
          {:filter, name, loc, input, args, pairs}
      end

    filters(rest, call)
  end
end
