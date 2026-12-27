defmodule Solid.CompiledFilters do
  @moduledoc """
  Builds a custom filter dispatch table when the application is compiled.

      defmodule MyApp.CompiledFilters do
        use Solid.CompiledFilters, custom: MyApp.Filters
      end

      Solid.render!(page, data, custom_filters: MyApp.CompiledFilters)

  As with a regular filter module, the first argument is the input. Named
  arguments count as one final map. A custom name takes precedence over a
  built-in even when the caller supplied the wrong number of arguments.
  Recompile the wrapper when the exported functions change.
  """

  @type entry :: {:custom, function()}
  @type table :: %{
          optional({atom() | binary(), pos_integer()}) => entry(),
          optional(binary()) => {atom(), non_neg_integer()}
        }

  @arities [apply1: 1, apply2: 2, apply3: 3, apply4: 4]

  defmacro __using__(opts) do
    custom = opts |> Keyword.get(:custom) |> Macro.expand(__CALLER__)

    unless is_atom(custom) and not is_nil(custom) do
      raise ArgumentError, "use Solid.CompiledFilters requires a :custom module"
    end

    table = build_table(custom)
    entries = for {{name, n}, entry} <- table, is_atom(name), do: {name, n, entry}

    resolutions =
      for {name, n, entry} <- entries, key <- [name, Atom.to_string(name)] do
        quote do
          def resolve(unquote(key), unquote(n)), do: unquote(Macro.escape(entry))
        end
      end

    # Generate direct calls for the common arities. The same dispatch
    # table handles rarer arities and supplies all the error metadata.
    functions =
      for {method, n} <- @arities do
        args = Macro.generate_arguments(n, __MODULE__)

        calls =
          for {name, ^n, _} <- entries do
            text = Atom.to_string(name)

            quote do
              def unquote(method)(unquote(text), unquote_splicing(args), loc, _opts, :liquid) do
                {:ok, unquote(custom).unquote(name)(unquote_splicing(args))}
              rescue
                error in [ArgumentError, Solid.ArgumentError, UndefinedFunctionError] ->
                  Solid.FilterDispatch.invocation_error(
                    error,
                    __solid_filter_table__(),
                    unquote(text),
                    unquote(n),
                    loc
                  )
              end
            end
          end

        quote do
          @doc "Apply a filter directly, counting the input as its first argument."
          def unquote(method)(name, unquote_splicing(args), loc, opts, mode \\ :liquid)
          unquote_splicing(calls)

          def unquote(method)(name, unquote_splicing(args), loc, opts, mode) do
            fallback(name, [unquote_splicing(args)], loc, opts, mode)
          end
        end
      end

    list_clauses =
      for {method, n} <- @arities do
        args = Macro.generate_arguments(n, __MODULE__)

        quote do
          def apply_filter(name, [unquote_splicing(args)], loc, opts, mode),
            do: unquote(method)(name, unquote_splicing(args), loc, opts, mode)
        end
      end

    quote do
      @doc false
      def __solid_filter_table__, do: unquote(Macro.escape(table))

      @doc "Resolve a filter by name and arity, counting the input as one argument."
      unquote_splicing(resolutions)
      def resolve(_, _), do: nil

      unquote_splicing(functions)

      @doc "Apply a filter with the same fallback and errors as Solid.StandardFilter.apply/4."
      def apply_filter(name, args, loc, opts, mode \\ :liquid)
      unquote_splicing(list_clauses)
      def apply_filter(name, args, loc, opts, mode), do: fallback(name, args, loc, opts, mode)

      defp fallback(name, args, loc, opts, mode) when mode in [:liquid, :builtin] do
        custom = if mode == :liquid, do: __solid_filter_table__()
        config = {custom, Keyword.get(opts, :strict_filters, false)}
        Solid.FilterDispatch.apply_filter(name, args, loc, config)
      end
    end
  end

  @doc "Build a dispatch table from the public filters in a module."
  @spec build_table(module()) :: table()
  def build_table(Solid.StandardFilter), do: %{}

  def build_table(module) when is_atom(module) do
    Code.ensure_compiled!(module)

    exports =
      Enum.reject(module.__info__(:functions), fn {name, arity} ->
        text = Atom.to_string(name)
        arity == 0 or (String.starts_with?(text, "__") and String.ends_with?(text, "__"))
      end)

    from_exports(module, exports)
  end

  @doc "Look up a custom filter in a table built by `build_table/1`."
  @spec resolve(table(), atom() | binary(), pos_integer()) :: entry() | nil
  def resolve(table, name, arity), do: Map.get(table, {name, arity})

  # The first export for each name supplies the expected arity in diagnostics.
  # Only atoms already exported by the module are ever captured.
  @doc false
  def from_exports(module, exports) do
    Enum.reduce(exports, %{}, fn {name, arity}, table ->
      text = Atom.to_string(name)

      # Plain modules retain every declared name for wrong-arity errors.
      table = Map.put_new(table, text, {name, arity})

      if arity > 0 do
        entry = {:custom, Function.capture(module, name, arity)}

        table
        |> Map.put({name, arity}, entry)
        |> Map.put({text, arity}, entry)
      else
        table
      end
    end)
  end
end
