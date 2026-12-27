defmodule Solid.FilterDispatch do
  @moduledoc false

  alias Solid.{CompiledFilters, StandardFilter, UndefinedFilterError, WrongFilterArityError}

  @type config :: {nil | CompiledFilters.table() | function(), boolean()}

  # A template can refer to an arbitrary string. Resolve built-ins only from
  # the fixed set of exported functions, never by interning a template name.
  @exports StandardFilter.__info__(:functions)
  @builtins (for {name, arity} <- @exports, name != :apply, into: %{} do
               {{Atom.to_string(name), arity},
                {Atom.to_string(name), Function.capture(StandardFilter, name, arity)}}
             end)
  @names Enum.reduce(@exports, %{}, fn {name, arity}, acc ->
           Map.put_new(acc, Atom.to_string(name), {name, arity})
         end)

  def builtins, do: @builtins

  @spec config(keyword()) :: config()
  def config(opts) do
    custom = opts[:custom_filters] || Application.get_env(:solid, :custom_filters, StandardFilter)
    {table(custom), Keyword.get(opts, :strict_filters, false)}
  end

  defp table(StandardFilter), do: nil
  defp table(nil), do: nil
  defp table(callback) when is_function(callback, 2), do: callback

  defp table(module) do
    # Module autoload must happen before resolving any of its function names.
    if not function_exported?(module, :module_info, 1), do: Code.ensure_loaded(module)

    cond do
      function_exported?(module, :__solid_filter_table__, 0) -> module.__solid_filter_table__()
      function_exported?(module, :module_info, 1) -> module_table(module)
      true -> nil
    end
  end

  # Key the cache only by application-provided modules. A code reload replaces
  # the previous entry. Dynamically defined modules stay local to the render.
  defp module_table(module) do
    key = {__MODULE__, module}
    version = module.module_info(:md5)

    case :persistent_term.get(key, nil) do
      {^version, table} ->
        table

      _ ->
        table = CompiledFilters.from_exports(module, exports(module))

        if match?([_ | _], :code.which(module)) do
          :persistent_term.put(key, {version, table})
        end

        table
    end
  end

  defp exports(module) do
    if function_exported?(module, :__info__, 1),
      do: module.__info__(:functions),
      else: Enum.sort(module.module_info(:exports))
  end

  def apply_filter(name, args, loc, {custom, strict?}) do
    arity = length(args)

    with :error <- custom(custom, name, args, arity, loc),
         :error <- builtin(name, args, arity, loc) do
      if strict? do
        {:error, %UndefinedFilterError{loc: loc, filter: name}, List.first(args)}
      else
        {:ok, List.first(args)}
      end
    end
  end

  defp custom(nil, _, _, _, _), do: :error

  defp custom(callback, name, args, _, loc) when is_function(callback, 2) do
    callback.(name, args)
  rescue
    error in ArgumentError ->
      {:error, %Solid.ArgumentError{message: Exception.message(error), loc: loc}}

    error in Solid.ArgumentError ->
      {:error, %{error | loc: loc}}

    UndefinedFunctionError ->
      :error
  end

  defp custom(table, name, args, arity, loc) do
    case Map.get(table, {name, arity}) do
      {:custom, fun} -> invoke(fun, args, table, name, arity, loc)
      nil -> wrong_arity(table, name, arity, loc)
    end
  end

  defp builtin(name, args, arity, loc) do
    case Map.get(@builtins, {name, arity}) do
      {_, fun} -> invoke(fun, args, @names, name, arity, loc)
      nil -> wrong_arity(@names, name, arity, loc)
    end
  end

  defp invoke(fun, args, names, name, arity, loc) do
    value =
      case args do
        [a] -> fun.(a)
        [a, b] -> fun.(a, b)
        [a, b, c] -> fun.(a, b, c)
        [a, b, c, d] -> fun.(a, b, c, d)
        _ -> apply(fun, args)
      end

    {:ok, value}
  rescue
    error in [ArgumentError, Solid.ArgumentError, UndefinedFunctionError] ->
      invocation_error(error, names, name, arity, loc)
  end

  def invocation_error(%ArgumentError{} = error, _, _, _, loc),
    do: {:error, %Solid.ArgumentError{message: Exception.message(error), loc: loc}}

  def invocation_error(%Solid.ArgumentError{} = error, _, _, _, loc),
    do: {:error, %{error | loc: loc}}

  def invocation_error(%UndefinedFunctionError{}, names, name, arity, loc),
    do: wrong_arity(names, name, arity, loc)

  # A missing function inside a built-in (for example an Access callback)
  # produces the same diagnostic as a failure in the ordinary dispatcher.
  def undefined_call_error(fun, loc) do
    {:name, name} = Function.info(fun, :name)
    {:arity, arity} = Function.info(fun, :arity)
    {:error, error} = wrong_arity(@names, Atom.to_string(name), arity, loc)
    error
  end

  defp wrong_arity(names, name, arity, loc) do
    case names do
      %{^name => {atom, expected}} ->
        {:error,
         %WrongFilterArityError{filter: atom, expected_arity: expected, arity: arity, loc: loc}}

      _ ->
        :error
    end
  end
end
