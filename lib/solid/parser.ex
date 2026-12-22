defmodule Solid.Parser do
  @moduledoc """
  This module contains functions to parse Liquid templates
  """

  alias Solid.Parser.Loc
  alias Solid.ParserContext
  alias Solid.{Object, Lexer, Tag, Text}

  @type errors :: [{binary, Lexer.loc()}]
  @type entry :: Text.t() | Object.t() | Solid.Renderable.t()
  @type parse_tree :: [entry]

  @doc """
  Parse text

  It accepts a :tags option to specify a map of tags to use. See `Solid.Tag.default_tags/0`
  """
  @spec parse(binary, keyword) :: {:ok, parse_tree} | {:error, errors}
  def parse(text, opts \\ []) do
    context = %ParserContext{
      rest: text,
      line: 1,
      column: 1,
      mode: :normal,
      tags: Keyword.get(opts, :tags),
      opts: opts,
      patterns: compile_patterns(),
      errors: []
    }

    case parse_entries(context, []) do
      {entries, []} ->
        {:ok, entries}

      {_entries, errors} ->
        errors =
          errors
          |> Enum.reverse()
          |> Enum.uniq()
          |> Enum.sort_by(fn {_reason, loc} -> {loc[:line], loc[:column]} end)

        {:error, errors}
    end
  end

  defp parse_entries(context, acc) do
    case parse_entry(context) do
      :ok -> {Enum.reverse(acc), context.errors}
      {:ok, result, context} -> parse_entries(context, result ++ acc)
      {:error, reason, loc, context} -> parse_entries(add_error(context, reason, loc), acc)
    end
  end

  defp add_error(context, reason, loc), do: %{context | errors: [{reason, loc} | context.errors]}

  @doc """
  Parses the body of a block tag, up to one of the `tags`

  For example, the tag that parses this block:

      {% if true %} Text {{ object }} {% endif %}

  calls `parse_block(context, "endif", "Expected endif")` after its opening tag.

  If one of the tags is found, it returns what was parsed before it, the name of
  the tag, its tokens and the context after it.

  An entry that fails to parse does not end the block. Its error is kept in the
  returned context, so a tag must build the context it returns from this one.

  If none of the tags is found, it returns `{:error, reason, context, loc}`. `loc`
  is the location of the opening tag and `context` is where the block stopped. A
  tag should return this error as it is, and parsing continues from `context`. If
  the tag returns `{:error, reason, loc}` instead, the body is parsed again, which
  takes exponential time when such blocks are nested. The same applies to any
  other error that a tag finds after its body.

  Errors are only kept while `parse/2` runs and outside of `parse_until/3`.
  Elsewhere the first error in the body is returned, in the same format.
  """
  @spec parse_block(ParserContext.t(), tags :: [binary] | binary, reason :: binary) ::
          {:ok, parse_tree, binary, Lexer.tokens(), ParserContext.t()}
          | {:error, binary, ParserContext.t(), Lexer.loc()}
  def parse_block(context, tags, reason) do
    tags = List.wrap(tags)

    block = %{
      tags: tags,
      reason: reason,
      mode: context.mode,
      enclosing: context.end_tags
    }

    parse_body(%{context | end_tags: add_end_tags(context, tags)}, block, [])
  end

  defp parse_body(context, block, acc) do
    expected_mode = block.mode

    case maybe_tokenize_tag(block.tags, context) do
      {:tag, tag_name, tokens, %ParserContext{mode: ^expected_mode} = context} ->
        {:ok, Enum.reverse(acc), tag_name, tokens, %{context | end_tags: block.enclosing}}

      # Must end on the same mode it started as a liquid tag cant
      # end a block started outside the liquid tag and vice-versa. Not allowed:
      #
      # {% if true %}
      # {% liquid
      #   endif
      # %}
      #
      # When errors are collected, that `endif` is one more unexpected tag and
      # the block stays open
      {:tag, _tag_name, _tokens, %ParserContext{errors: nil} = context} ->
        unclosed(context, block.reason)

      _ ->
        case parse_entry(context) do
          :ok ->
            unclosed(context, block.reason)

          {:ok, result, context} ->
            continue_block(context, block, result ++ acc)

          {:error, error, loc, %ParserContext{errors: nil} = context} ->
            {:error, error, context, loc}

          {:error, error, loc, next_context} ->
            # The `endfor` closes the `for`, so it is the `if` that has no end:
            #
            # {% for i in list %}{% if i %}{% endfor %}
            if end_tag?(context, block.enclosing) do
              unclosed(context, block.reason)
            else
              next_context |> add_error(error, loc) |> continue_block(block, acc)
            end
        end
    end
  end

  # A block opened inside a `{% liquid %}` tag must close before that
  # tag ends. Not allowed:
  #
  # {% liquid if true %}
  # {% liquid endif %}
  defp continue_block(
         %ParserContext{mode: :normal} = context,
         %{mode: :liquid_tag} = block,
         _acc
       ),
       do: unclosed(context, block.reason)

  defp continue_block(context, block, acc), do: parse_body(context, block, acc)

  # Each name is kept once, so the list stays short however deep the blocks are
  defp add_end_tags(%ParserContext{mode: mode, end_tags: {mode, enclosing}}, tags),
    do: {mode, Enum.reduce(tags, enclosing, &if(&1 in &2, do: &2, else: [&1 | &2]))}

  # A block inside a `{% liquid %}` tag can't see the end tags outside of it
  defp add_end_tags(%ParserContext{mode: mode}, tags), do: {mode, tags}

  defp end_tag?(%ParserContext{mode: mode} = context, {mode, [_ | _] = names}),
    do: match?({:ok, _, _}, Lexer.tokenize_tag_start(context, allowed_tag_names: names))

  defp end_tag?(_context, _end_tags), do: false

  @doc false
  # The error of a block that stopped at `context` without its end tag. It points
  # to the tag that opened the block
  @spec unclosed(ParserContext.t(), binary) ::
          {:error, binary, ParserContext.t(), Lexer.loc()}
  def unclosed(context, reason) do
    loc = context.tag_loc || %{line: context.line, column: context.column}
    {:error, reason, context, loc}
  end

  @doc false
  # Parses the rest of an opening tag: `fun` gets its tokens and returns
  # `{:ok, markup}` or an error. If the tag is malformed, its error is added to
  # the context and `default` is returned as the markup. The tag can then parse
  # its body, so its end tag is not reported as unexpected. The resulting tag is
  # never rendered, as the template has an error
  @spec parse_markup(
          ParserContext.t(),
          default,
          (Lexer.tokens() -> {:ok, markup} | {:error, binary, Lexer.loc()})
        ) ::
          {:ok, markup | default, ParserContext.t()}
          | {:error, binary, Lexer.loc()}
          | {:error, binary, binary, Lexer.loc()}
        when default: term, markup: term
  def parse_markup(context, default, fun) do
    case Lexer.tokenize_tag_end(context) do
      {:ok, tokens, %ParserContext{errors: nil} = context} ->
        with {:ok, markup} <- fun.(tokens), do: {:ok, markup, context}

      {:ok, tokens, context} ->
        recover(fun.(tokens), default, context)

      # The template ended inside the tag: there is no body
      {:error, _reason, "", _loc} = error ->
        error

      {:error, _reason, _rest, _loc} = error when context.errors == nil ->
        error

      {:error, reason, rest, loc} ->
        context =
          %{context | rest: rest, line: loc.line, column: loc.column}
          |> add_error(reason, loc)
          |> skip_malformed_tag()

        {:ok, default, context}
    end
  end

  @doc false
  # As `parse_markup/3`, for an error found by a block tag after its body
  @spec recover({:ok, markup} | {:error, binary, Lexer.loc()}, default, ParserContext.t()) ::
          {:ok, markup | default, ParserContext.t()}
          | {:error, binary, ParserContext.t(), Lexer.loc()}
        when default: term, markup: term
  def recover({:ok, markup}, _default, context), do: {:ok, markup, context}

  def recover({:error, reason, loc}, _default, %ParserContext{errors: nil} = context),
    do: {:error, reason, context, loc}

  def recover({:error, reason, loc}, default, context),
    do: {:ok, default, add_error(context, reason, loc)}

  @doc false
  @spec expect_end(Lexer.tokens()) :: {:ok, nil} | {:error, binary, Lexer.loc()}
  def expect_end([{:end, _}]), do: {:ok, nil}
  def expect_end(tokens), do: {:error, "Unexpected token", meta_head(tokens)}

  # The lexer stopped inside a tag, so where the tag ends is a guess: at the first
  # `%}` or `}}`, or before the next tag if this one is missing its `%}`
  defp skip_malformed_tag(%ParserContext{mode: :normal, rest: rest} = context) do
    case :binary.match(rest, ["%}", "}}", "{%"]) do
      {pos, 2} -> skip(context, if(:binary.at(rest, pos) == ?{, do: pos, else: pos + 2))
      :nomatch -> skip(context, byte_size(rest))
    end
  end

  # Inside a `{% liquid %}` tag, a tag ends with its line
  defp skip_malformed_tag(%ParserContext{mode: :liquid_tag, rest: rest} = context) do
    case :binary.match(rest, ["\n", "%}"]) do
      {pos, 1} -> skip(context, pos + 1)
      {pos, 2} -> skip(context, pos)
      :nomatch -> skip(context, byte_size(rest))
    end
  end

  @doc """
  Parses the body of a block tag, up to one of the `tags` or the first error

  Use `parse_block/3` instead. It finds every error in the body, and it does not
  parse the body again when the end tag is missing. Its error has one more element.
  """
  @doc deprecated: "Use parse_block/3 instead"
  @spec parse_until(ParserContext.t(), tags :: [binary] | binary, reason :: binary) ::
          {:ok, parse_tree, binary, Lexer.tokens(), ParserContext.t()}
          | {:error, binary, Lexer.loc()}
  def parse_until(context, tags, reason) do
    case parse_block(%{context | errors: nil}, tags, reason) do
      {:ok, entries, tag_name, tokens, new_context} ->
        {:ok, entries, tag_name, tokens, %{new_context | errors: context.errors}}

      {:error, reason, _context, loc} ->
        {:error, reason, loc}
    end
  end

  @doc """
  Parses a Liquid entry

  Returns :ok if there is nothing else to parse.
  """
  @spec parse_liquid_entry(ParserContext.t()) ::
          :ok
          | {:ok, [entry], ParserContext.t()}
          | {:error, binary, Lexer.loc(), ParserContext.t()}
  def parse_liquid_entry(context) do
    # A tag that calls this gets the first error, as with `parse_until/3`
    case parse_entry(%{context | errors: nil}) do
      :ok ->
        :ok

      {:ok, entries, new_context} ->
        {:ok, entries, %{new_context | errors: context.errors}}

      {:error, reason, loc, new_context} ->
        {:error, reason, loc, %{new_context | errors: context.errors}}
    end
  end

  defp parse_entry(%ParserContext{mode: :normal} = context) do
    case context.rest do
      "" ->
        :ok

      <<"{{", _::binary>> ->
        object(context)

      <<"{%", _::binary>> ->
        tag(context)

      _ ->
        case text(context) do
          {:text, "", context} ->
            # discard empty text
            {:ok, [], context}

          {:text, text, final_context} ->
            {:ok,
             [
               %Text{
                 loc: %Loc{line: context.line, column: context.column},
                 text: text
               }
             ], final_context}
        end
    end
  end

  defp parse_entry(%ParserContext{mode: :liquid_tag, line: line, column: column} = context) do
    case context.rest do
      "" ->
        {:error, "Liquid tag not terminated", %{line: context.line, column: context.column},
         %{context | mode: :normal}}

      _ ->
        case Lexer.tokenize_tag_start(context) do
          {:ok, "liquid", context} ->
            nested_liquid_tag(context)

          {:ok, tag_name, context} ->
            # `line` and `column` are where the previous tag ended
            tag_loc = %{line: context.line, column: context.column - byte_size(tag_name)}
            parse_tag(tag_name, %Loc{line: line, column: column}, tag_loc, context)

          {:end_liquid_tag, context} ->
            {:ok, [], %{context | mode: :normal}}

          {:error, reason, rest, loc} ->
            {:error, reason, loc, %{context | rest: rest, line: loc[:line], column: loc[:column]}}
        end
    end
  end

  @line_whitespace ~c" \f\r\t\v"

  # A `liquid` line inside a `{% liquid %}` tag. Its body is the rest of the
  # line, so it holds at most one tag, and that tag must end on the same line:
  #
  #     {% liquid
  #       liquid echo 'a'
  #       liquid
  #     %}
  #
  # A block tag such as `liquid if true` can't be closed on its own line, so it
  # is an error.
  defp nested_liquid_tag(%ParserContext{line: line, column: column} = context) do
    loc = %{line: line, column: column - byte_size("liquid")}
    context = skip(context, leading_line_whitespace(context.rest, 0))

    case context.rest do
      # Bare `liquid`: nothing to parse
      <<"\n", _::binary>> ->
        {:ok, [], skip(context, 1)}

      # Bare `liquid` before the end of the outer tag, which the next entry handles
      <<"%}", _::binary>> ->
        {:ok, [], context}

      <<"-%}", _::binary>> ->
        {:ok, [], context}

      _ ->
        case parse_entry(context) do
          {:ok, entries, new_context} ->
            if ends_on_line?(new_context, line) do
              {:ok, entries, new_context}
            else
              {:error, "Tags inside a nested liquid tag must end on the same line", loc,
               new_context}
            end

          other ->
            other
        end
    end
  end

  defp leading_line_whitespace(<<c, rest::binary>>, count) when c in @line_whitespace,
    do: leading_line_whitespace(rest, count + 1)

  defp leading_line_whitespace(_rest, count), do: count

  # The tag stopped before the outer `%}` on the same line, or consumed the
  # newline that ends the line
  defp ends_on_line?(%ParserContext{line: line}, line), do: true
  defp ends_on_line?(%ParserContext{line: new_line, column: 1}, line), do: new_line == line + 1
  defp ends_on_line?(_context, _line), do: false

  # Consume plain text up to the next `{{`/`{%` delimiter (or end of input).
  #
  # Rather than walking one byte at a time, we locate the next delimiter with a
  # single `:binary.match/2` and slice the whole run out with `binary_part/3`.
  # Whitespace immediately before a left-trimming delimiter (`{%-`/`{{-`) is
  # stripped; before a plain delimiter or end of input it is kept.
  defp text(context) do
    rest = context.rest
    {delimiter_pattern, newline_pattern} = patterns(context)

    case :binary.match(rest, delimiter_pattern) do
      :nomatch ->
        {:text, rest, advance_text(%{context | rest: ""}, rest, byte_size(rest), newline_pattern)}

      {pos, 2} ->
        chunk = binary_part(rest, 0, pos)
        new_rest = binary_part(rest, pos, byte_size(rest) - pos)

        text =
          case new_rest do
            <<_::binary-size(2), "-", _::binary>> -> rstrip_whitespace(chunk)
            _ -> chunk
          end

        {:text, text, advance_text(%{context | rest: new_rest}, chunk, pos, newline_pattern)}
    end
  end

  @doc false
  # Move the context past the first `size` bytes of its rest, keeping line and
  # column in sync. Used by tags that skip their body without parsing it
  @spec skip(ParserContext.t(), non_neg_integer) :: ParserContext.t()
  def skip(%ParserContext{rest: rest} = context, size) do
    {_delimiter_pattern, newline_pattern} = patterns(context)
    chunk = binary_part(rest, 0, size)
    new_rest = binary_part(rest, size, byte_size(rest) - size)
    advance_text(%{context | rest: new_rest}, chunk, size, newline_pattern)
  end

  # Advance line/column past a fully-consumed `chunk` of `size` bytes. Every byte
  # counts as one column (matching the previous byte-at-a-time behaviour) and a
  # newline resets the column to 1.
  defp advance_text(context, chunk, size, newline_pattern) do
    case :binary.matches(chunk, newline_pattern) do
      [] ->
        %{context | column: context.column + size}

      newlines ->
        {last, 1} = List.last(newlines)
        %{context | line: context.line + length(newlines), column: size - last}
    end
  end

  # :binary.match/2 compiles list/binary patterns on every call, which shows up
  # in parsing profiles; compile them once per parse and carry them in the
  # ParserContext. Compiled patterns hold runtime references, so they cannot
  # live in a module attribute.
  defp compile_patterns do
    {:binary.compile_pattern(["{{", "{%"]), :binary.compile_pattern("\n")}
  end

  # Fallback for ParserContext structs built outside parse/2
  defp patterns(%ParserContext{patterns: nil}), do: compile_patterns()
  defp patterns(%ParserContext{patterns: patterns}), do: patterns

  @text_whitespace ~c" \f\r\t\v\n"

  defp rstrip_whitespace(bin), do: binary_part(bin, 0, byte_size(bin) - trailing_whitespace(bin))

  defp trailing_whitespace(bin), do: trailing_whitespace(bin, byte_size(bin), 0)

  defp trailing_whitespace(_bin, 0, count), do: count

  defp trailing_whitespace(bin, index, count) do
    if :binary.at(bin, index - 1) in @text_whitespace do
      trailing_whitespace(bin, index - 1, count + 1)
    else
      count
    end
  end

  @doc "Grab the line and column meta information of the first token"
  @spec meta_head(nonempty_list(Lexer.token())) :: Lexer.loc()
  def meta_head([token | _]), do: elem(token, 1)

  @doc "Tries to tokenize a tag entry if the tag name is included in the `tag_names`"
  @spec maybe_tokenize_tag(binary | [binary], ParserContext.t()) ::
          {:tag, binary, Lexer.tokens(), ParserContext.t()} | {:not_found, ParserContext.t()}
  def maybe_tokenize_tag(tag_names, context) do
    opts = [allowed_tag_names: List.wrap(tag_names)]

    if context.mode == :normal and !match?(<<"{%", _::binary>>, context.rest) do
      {:not_found, context}
    else
      case Lexer.tokenize_tag(context, opts) do
        {:ok, tag_name, tokens, context} ->
          {:tag, tag_name, tokens, context}

        _ ->
          {:not_found, context}
      end
    end
  end

  @doc """
  Remove blank text when the entries account for a "blank body". Check `Solid.Block.blank?/1` protocol
  and the implementations
  """
  @spec remove_blank_text_if_blank_body(parse_tree) :: parse_tree
  def remove_blank_text_if_blank_body(entries) do
    if Solid.Block.blank?(entries) do
      remove_text(entries)
    else
      entries
    end
  end

  @doc """
  Remove every `Solid.Text` entry. Used by block tags once they know that all
  their bodies are blank (see `Solid.Block`)
  """
  @spec remove_text(parse_tree) :: parse_tree
  def remove_text(entries), do: Enum.reject(entries, &match?(%Solid.Text{}, &1))

  defp object(context) do
    case Lexer.tokenize_object(context) do
      {:ok, tokens, context} ->
        case Object.parse(tokens) do
          {:ok, object, [{:end, _}]} ->
            {:ok, [object], context}

          {:error, reason, loc} ->
            {:error, reason, loc, context}
        end

      {:error, "Tag or Object not properly terminated" = reason, rest, loc} ->
        {:error, reason, %{line: context.line, column: context.column},
         %{context | rest: rest, line: loc[:line], column: loc[:column]}}

      {:error, reason, rest, loc} ->
        {:error, reason, loc, %{context | rest: rest, line: loc[:line], column: loc[:column]}}
    end
  end

  defp tag(%ParserContext{line: line, column: column} = context) do
    case Lexer.tokenize_tag_start(context) do
      {:ok, tag_name, context} ->
        tag_loc = %{line: line, column: column}
        parse_tag(tag_name, %Loc{line: line, column: column}, tag_loc, context)

      {:liquid_tag, context} ->
        {:ok, [], %{context | mode: :liquid_tag}}

      {:error, reason, rest, loc} ->
        {:error, reason, loc, %{context | rest: rest, line: loc[:line], column: loc[:column]}}
    end
  end

  defp parse_tag(tag_name, loc, tag_loc, context) do
    case Tag.parse(tag_name, loc, %{context | tag_loc: tag_loc}) do
      {:ok, tag, new_context} ->
        {:ok, [tag], leave_tag(new_context, context)}

      {:error, reason, loc} ->
        {:error, reason, loc, context}

      {:error, reason, %ParserContext{} = stop_context, loc} ->
        {:error, reason, loc, leave_tag(stop_context, context)}

      {:error, "Tag or Object not properly terminated" = reason, rest, loc} ->
        # The input ended inside the tag, so an enclosing liquid tag can't end either
        error_loc = if context.mode == :liquid_tag, do: loc, else: tag_loc

        {:error, reason, error_loc,
         %{context | rest: rest, line: loc[:line], column: loc[:column], mode: :normal}}

      {:error, reason, rest, loc} ->
        {:error, reason, loc, %{context | rest: rest, line: loc[:line], column: loc[:column]}}
    end
  end

  defp leave_tag(context, enclosing),
    do: %{
      context
      | tag_loc: enclosing.tag_loc,
        end_tags: enclosing.end_tags,
        errors: context.errors || enclosing.errors
    }
end
