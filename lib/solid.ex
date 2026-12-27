defmodule Solid do
  @moduledoc """
  Solid is an implementation in Elixir of the [Liquid](https://shopify.github.io/liquid/) template language with
  strict parsing.
  """

  alias Solid.{Context, Parser, Renderer, RenderPlan}

  @type errors :: [error]
  @type error ::
          Solid.UndefinedVariableError.t()
          | Solid.MatcherNotImplementedError.t()
          | Solid.UndefinedFilterError.t()
          | Solid.ArgumentError.t()
          | Solid.WrongFilterArityError.t()
          | Solid.FileSystem.Error.t()
          | Solid.TemplateError.t()

  defmodule Template do
    @moduledoc """
    A compiled template returned by `Solid.parse/2` or `Solid.parse!/2`.

    Reuse the template with different data and options in `Solid.render/3`.
    Treat its fields as internal and parse the source again if it changes.
    """

    @type t :: %__MODULE__{
            parsed_template: Parser.parse_tree(),
            plan: [term()] | nil,
            plan_version: non_neg_integer() | nil,
            tags: %{String.t() => module}
          }

    @enforce_keys [:parsed_template]
    defstruct [:parsed_template, :plan, :plan_version, tags: Solid.Tag.default_tags()]

    @doc """
    Rebuild the render plan after changing the template's parsed tree.

    Ordinary callers can reuse the result of `Solid.parse/2` directly.
    """
    @spec recompile(t()) :: t()
    def recompile(%__MODULE__{parsed_template: tree} = template) do
      plan = RenderPlan.compile(tree)
      version = if plan, do: RenderPlan.version()
      Map.merge(template, %{plan: plan, plan_version: version})
    end
  end

  defmodule RenderError do
    @type t :: %__MODULE__{message: binary, errors: Solid.errors(), result: iolist}
    defexception [:message, :errors, :result]

    @impl true
    def message(exception) do
      message = "#{length(exception.errors)} error(s) found while rendering"

      errors =
        exception.errors
        |> Enum.map(&Exception.message/1)
        |> Enum.join("\n")

      message <> "\n" <> errors
    end
  end

  defmodule ParserError do
    @type t :: %__MODULE__{
            reason: binary,
            meta: %{line: pos_integer, column: pos_integer},
            text: binary
          }
    defexception [:reason, :meta, :text]

    @impl true
    def message(%{text: text, reason: reason, meta: %{line: line, column: column}}) do
      line_size = String.length(to_string(line))
      "#{reason}\n#{line}: #{text}\n#{String.pad_leading("^", column + line_size + 2)}"
    end
  end

  defmodule TemplateError do
    @type t :: %__MODULE__{errors: [ParserError.t()]}
    defexception [:errors]

    @impl true
    def message(exception) do
      exception.errors
      |> Enum.map(&Exception.message/1)
      |> Enum.join("\n")
    end
  end

  @doc """
  It generates the compiled template

  This function returns the compiled template or raises an error. Same options as `parse/2`
  """
  def parse!(text, opts \\ []) do
    case parse(text, opts) do
      {:ok, template} -> template
      {:error, template_error} -> raise template_error
    end
  end

  @doc """
  Compiles a reusable template from Liquid source.

  Returns `{:ok, template}` or `{:error, template_error}`. Keep the template to
  render it with different data and options without parsing the source again.

  # Options

  - `tags` - Override tags allowed during compilation. See `Solid.Tag.default_tags/0` for more information on the default set of tags
  - `filters_in_conditional_tags` - If `true`, enables filters inside `if`, `elsif`, and `unless` conditions (e.g. `{% if items | size > 0 %}`). Defaults to `false`. This diverges from the original Liquid specification which does not support filters in conditional tags.

  """
  @spec parse(binary, keyword) :: {:ok, Template.t()} | {:error, TemplateError.t()}
  def parse(text, opts \\ []) do
    with {:ok, parse_tree} <- Parser.parse(text, opts) do
      tags = Keyword.get(opts, :tags, Solid.Tag.default_tags())
      {:ok, Template.recompile(%Template{parsed_template: parse_tree, tags: tags})}
    else
      {:error, errors} -> {:error, template_error(text, errors)}
    end
  end

  @doc false
  def template_error(text, errors) do
    lines = String.splitter(text, "\n")

    errors =
      Enum.map(errors, fn {reason, meta} ->
        %ParserError{text: Enum.at(lines, meta[:line] - 1), reason: reason, meta: meta}
      end)

    %TemplateError{errors: errors}
  end

  @doc """
  It renders the compiled template using a map with vars

  Same options as `render/3`
  """
  @spec render!(Template.t(), map, keyword) :: iolist | no_return
  def render!(%Template{} = template, hash, options \\ []) do
    case render(template, hash, options) do
      # Ignore errors here unless `strict_variables` or `strict_filters` are used
      {:ok, result, _error} ->
        result

      {:error, errors, result} ->
        raise RenderError, errors: errors, result: result
    end
  end

  @doc """
  Renders a compiled template using a map of initial variables.

  ## Options

  - `file_system` - A tuple of the file system module and its options for the `render` tag.
    The default `Solid.BlankFileSystem` returns an error. Use `Solid.LocalFileSystem`,
    pass `{Solid.Bundle, bundle}` or implement `Solid.FileSystem` to supply partials.

  - `cache_module` - An implementation of `Solid.Caching` used for each partial.
    By default, Solid reuses up to 32 sources per render with the default syntax.
    Set `Solid.Caching.NoCache` to disable reuse. The file system runs on every request.

  - `filters_in_conditional_tags` - Enable filters in conditional tags when
    parsing partials. Pass the same option to `parse/2` for the outer template.

  - `custom_filters` - A filter module, a wrapper built with `Solid.CompiledFilters`
    or a function that receives the filter name and argument list and returns
    `{:ok, term}` or `:error`. Custom names take precedence over `Solid.StandardFilter`.

  - `strict_variables`: if `true`, it collects an error when a variable is referenced in the template, but not given in the map

  - `strict_filters`: if `true`, it collects an error when a filter is referenced in the template, but not built-in or provided via `custom_filters`

  - `matcher_module`: a module to replace `Solid.Matcher` when resolving variables. It is called
  with the scope a variable is looked up in and the variable's full path. It is asked about a loop
  or `assign`ed variable only when that scope holds the name, and about every name in the render
  data. See the README for an example.

  - `fast_scopes` - If your custom matcher uses ordinary Liquid lookup rules for
    local variables, set this to `true` to read plain assignments and loop bindings
    directly. The matcher still resolves the input data and non-plain values.

  ## Example

  fs = Solid.LocalFileSystem.new("/path/to/template/dir/")
  Solid.render(template, vars, [file_system: {Solid.LocalFileSystem, fs}])
  """
  @spec render(Template.t(), map, keyword) ::
          {:ok, result :: iolist, errors} | {:error, errors, partial_result :: iolist}
  @spec render(Parser.parse_tree(), Context.t(), keyword) :: {iolist, Context.t()}
  def render(template_or_text, values, options \\ [])

  def render(%Template{parsed_template: [%Solid.Text{text: text}]}, values, _options)
      when not is_struct(values, Context) or values.errors == [] do
    {:ok, [text], []}
  end

  # A single unfiltered object needs neither a filter table nor a plan.
  # Argument.render/4 still handles strict variables and custom matchers.
  def render(%Template{parsed_template: [%Solid.Object{argument: arg, filters: []}]}, data, opts)
      when not is_struct(data, Context) do
    matcher = Keyword.get(opts, :matcher_module, Solid.Matcher)
    context = %Context{counter_vars: data, matcher_module: matcher}
    {:ok, value, context} = Solid.Argument.render(arg, context, [], opts)
    process_result([value], context, opts)
  end

  def render(%Template{} = template, data, options) do
    {matcher, options} = render_options(options)
    tags = Map.get(template, :tags) || Solid.Tag.default_tags()

    context =
      case data do
        %Context{} -> %{data | matcher_module: matcher, tags: tags}
        _ -> %Context{counter_vars: data, matcher_module: matcher, tags: tags}
      end

    {entries, context} = RenderPlan.select(template, context, options)
    {result, context} = Renderer.render(entries, context, options)

    process_result(result, context, options)
  catch
    {exp, result, context} when exp in [:break_exp, :continue_exp] ->
      process_result(result, context, options)
  end

  def render(text, context = %Context{}, options) do
    Renderer.render(List.wrap(text), context, options)
  end

  # Resolve the caller's options once, including for any nested partials.
  defp render_options([]), do: {Solid.Matcher, default_filters([])}
  defp render_options([{:file_system, _}] = opts), do: {Solid.Matcher, default_filters(opts)}

  defp render_options(opts) do
    matcher = Keyword.get(opts, :matcher_module, Solid.Matcher)
    {matcher, if(Keyword.has_key?(opts, :custom_filters), do: opts, else: default_filters(opts))}
  end

  defp default_filters(opts) do
    [{:custom_filters, Application.get_env(:solid, :custom_filters, Solid.StandardFilter)} | opts]
  end

  defp process_result(result, %{errors: []}, _options), do: {:ok, result, []}

  defp process_result(result, context, options) do
    if strict_errors?(context.errors, options) do
      {:error, Enum.reverse(context.errors), result}
    else
      {:ok, result, Enum.reverse(context.errors)}
    end
  end

  defp strict_errors?(errors, options) do
    variable_errors? =
      Enum.any?(errors, fn
        %Solid.UndefinedVariableError{} -> true
        %Solid.MatcherNotImplementedError{} -> true
        _ -> false
      end)

    filter_errors? = Enum.any?(errors, &match?(%Solid.UndefinedFilterError{}, &1))

    (options[:strict_variables] == true && variable_errors?) ||
      (options[:strict_filters] == true && filter_errors?)
  end
end
