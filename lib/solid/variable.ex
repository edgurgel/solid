defmodule Solid.Variable do
  alias Solid.Parser.Loc
  alias Solid.{AccessLiteral, AccessVariable}
  alias Solid.Literal

  @enforce_keys [:loc, :identifier, :accesses, :original_name]
  defstruct [:loc, :identifier, :accesses, :original_name]

  @type accesses :: [AccessVariable | AccessLiteral]
  @type t :: %__MODULE__{loc: Solid.Parser.Loc.t(), identifier: binary | nil, accesses: accesses}

  defimpl String.Chars do
    def to_string(variable), do: variable.original_name
  end

  @literals ~w(empty nil false true blank)

  @doc false
  def literal?(name), do: name in @literals

  @spec parse(Solid.Lexer.tokens()) ::
          {:ok, t | Literal.t(), Solid.Lexer.tokens()} | {:error, binary, Solid.Lexer.loc()}
  def parse(tokens) do
    case tokens do
      [{:identifier, meta, identifier} | rest] ->
        do_parse_identifier(identifier, meta, rest)

      [{:open_square, meta} | _] ->
        with {:ok, rest, accesses, accesses_original_name} <- access(tokens) do
          original_name = IO.iodata_to_binary(accesses_original_name)

          {:ok,
           %__MODULE__{
             loc: Loc.new(meta),
             identifier: nil,
             accesses: accesses,
             original_name: original_name
           }, rest}
        else
          {:error, _, meta} ->
            {:error, "Argument expected", meta}
        end

      _ ->
        {:error, "Variable expected", Solid.Parser.meta_head(tokens)}
    end
  end

  defp do_parse_identifier(identifier, meta, [{kind, _} | _] = rest)
       when kind in [:dot, :open_square] do
    with {:ok, rest, accesses, parts} <- access(rest) do
      name = IO.iodata_to_binary([identifier | parts])
      variable(identifier, meta, accesses, name, rest)
    end
  end

  defp do_parse_identifier(identifier, meta, rest),
    do: variable(identifier, meta, [], identifier, rest)

  # A range delimiter (..) starts with a dot but adds no access.
  defp variable(identifier, meta, [], _name, rest) when identifier in @literals,
    do: {:ok, %Literal{loc: Loc.new(meta), value: literal(identifier)}, rest}

  defp variable(identifier, meta, accesses, name, rest) do
    {:ok,
     %__MODULE__{
       loc: Loc.new(meta),
       identifier: identifier,
       accesses: accesses,
       original_name: name
     }, rest}
  end

  @doc """
  Parse the name a tag binds a value to, such as the loop variable of `for`
  and `tablerow`: a single identifier, with no access. Any identifier is a
  name here, so `{% for true in list %}` binds `true`
  """
  @spec parse_name(Solid.Lexer.tokens()) ::
          {:ok, t, Solid.Lexer.tokens()} | {:error, binary, Solid.Lexer.loc()}
  def parse_name(tokens) do
    case tokens do
      [{:identifier, meta, identifier} | rest] ->
        {:ok,
         %__MODULE__{
           loc: Loc.new(meta),
           identifier: identifier,
           accesses: [],
           original_name: identifier
         }, rest}

      _ ->
        {:error, "Variable name expected", Solid.Parser.meta_head(tokens)}
    end
  end

  # Should return a literal ONLY if there is no access after. Must check if nil, true and false need this also
  defp literal(identifier) do
    case identifier do
      "nil" -> nil
      "true" -> true
      "false" -> false
      "empty" -> %Literal.Empty{}
      "blank" -> %Literal.Blank{}
    end
  end

  # A literal in brackets is the key itself: `[true]` reads the key `true`, and
  # `[empty]` and `[blank]` read the key `""`
  defp bracket_access(%Literal{value: value}, meta) do
    {key, name} =
      case value do
        %Literal.Empty{} -> {"", "empty"}
        %Literal.Blank{} -> {"", "blank"}
        nil -> {nil, "nil"}
        true -> {true, "true"}
        false -> {false, "false"}
      end

    {%AccessLiteral{loc: Loc.new(meta), access_type: :brackets, value: key}, name}
  end

  defp bracket_access(%__MODULE__{} = variable, meta) do
    {%AccessVariable{loc: Loc.new(meta), variable: variable}, variable.original_name}
  end

  defp access(tokens, accesses \\ [], original_name \\ []) do
    case tokens do
      [{:open_square, _}, {:integer, meta, number}, {:close_square, _} | rest] ->
        access = %AccessLiteral{loc: Loc.new(meta), access_type: :brackets, value: number}
        name = "[" <> Integer.to_string(number) <> "]"
        access(rest, [access | accesses], [name | original_name])

      [{:open_square, _}, {:string, meta, string, quotes}, {:close_square, _} | rest] ->
        access = %AccessLiteral{loc: Loc.new(meta), access_type: :brackets, value: string}
        name = "[" <> <<quotes>> <> string <> <<quotes>> <> "]"
        access(rest, [access | accesses], [name | original_name])

      [{:open_square, _}, {:identifier, meta, _identifier} | _] ->
        with {:ok, variable, [{:close_square, _} | rest]} <- parse(tl(tokens)) do
          {access, name} = bracket_access(variable, meta)
          access(rest, [access | accesses], ["[" <> name <> "]" | original_name])
        else
          {:ok, _, rest} ->
            {:error, "Argument access mal terminated", Solid.Parser.meta_head(rest)}

          error ->
            error
        end

      [{:dot, _}, {:identifier, meta, identifier} | rest] ->
        access = %AccessLiteral{loc: Loc.new(meta), access_type: :dot, value: identifier}
        access(rest, [access | accesses], ["." <> identifier | original_name])

      [{:open_square, meta} | _rest] ->
        {:error, "Argument access expected", meta}

      _ ->
        {:ok, tokens, Enum.reverse(accesses), Enum.reverse(original_name)}
    end
  end
end
