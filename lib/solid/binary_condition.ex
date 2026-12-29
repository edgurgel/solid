defmodule Solid.BinaryCondition do
  alias Solid.{Argument, Filter}
  alias Solid.Literal.{Blank, Empty}

  defstruct [
    :loc,
    :child_condition,
    :left_argument,
    :operator,
    :right_argument,
    left_argument_filters: [],
    right_argument_filters: []
  ]

  @type t :: %__MODULE__{
          loc: Solid.Parser.Loc.t(),
          child_condition: {:and | :or, t | Solid.UnaryCondition.t()} | nil,
          left_argument: Argument.t(),
          left_argument_filters: [Filter.t()],
          operator: Solid.Lexer.operator(),
          right_argument: Argument.t(),
          right_argument_filters: [Filter.t()]
        }

  @not_equal_operators [:!=, :<>]
  @blank_literals [Blank, Empty]
  @relational_operators [:<, :<=, :>, :>=]
  @calendar_types [Date, DateTime, NaiveDateTime, Time]

  @spec eval({term, Solid.Lexer.operator(), term}) :: {:ok, boolean} | {:error, binary}

  def eval({v1, op, v2}) when op in @relational_operators, do: eval_order(v1, op, v2)

  # `blank` and `empty` are never equal to each other, nor to themselves:
  # `empty == empty` is false and `blank != blank` is true.
  def eval({%s1{}, op, %s2{}})
      when op in [:== | @not_equal_operators] and s1 in @blank_literals and
             s2 in @blank_literals,
      do: {:ok, op != :==}

  # `x != blank` is the negation of `x == blank` (same for `empty` and `<>`).
  # These must come before the wildcard clauses below, which would otherwise
  # swallow the negated operators for maps.
  def eval({v1, op, %struct{} = literal})
      when op in @not_equal_operators and struct in @blank_literals do
    with {:ok, equal?} <- eval({v1, :==, literal}), do: {:ok, not equal?}
  end

  def eval({%struct{} = literal, op, v2})
      when op in @not_equal_operators and struct in @blank_literals do
    with {:ok, equal?} <- eval({literal, :==, v2}), do: {:ok, not equal?}
  end

  def eval({v1, :==, %Empty{}}) when is_binary(v1), do: {:ok, v1 == ""}
  def eval({%Empty{}, :==, v2}) when is_binary(v2), do: {:ok, v2 == ""}

  def eval({v1, :==, %Blank{}}) when is_binary(v1), do: {:ok, Solid.Text.blank_text?(v1)}
  def eval({%Blank{}, :==, v2}) when is_binary(v2), do: {:ok, Solid.Text.blank_text?(v2)}

  def eval({v1, :==, %Blank{}}) when v1 in [nil, false], do: {:ok, true}
  def eval({%Blank{}, :==, v2}) when v2 in [nil, false], do: {:ok, true}

  for struct <- [Blank, Empty] do
    @struct struct
    def eval({v1, :==, %@struct{}}) when is_map(v1) and not is_struct(v1), do: {:ok, v1 == %{}}
    def eval({%@struct{}, :==, v2}) when is_map(v2) and not is_struct(v2), do: {:ok, v2 == %{}}

    def eval({v1, :==, %@struct{}}) when is_list(v1), do: {:ok, v1 == []}
    def eval({%@struct{}, :==, v2}) when is_list(v2), do: {:ok, v2 == []}

    def eval({v1, _, %@struct{}}) when is_map(v1) and not is_struct(v1), do: {:ok, false}
    def eval({%@struct{}, _, v2}) when is_map(v2) and not is_struct(v2), do: {:ok, false}
  end

  def eval({v1, :contains, v2}) when v1 in [nil, false] or v2 in [nil, false], do: {:ok, false}

  def eval({v1, :contains, v2}) when is_map(v1) and not is_struct(v1),
    do: {:ok, Map.has_key?(v1, v2)}

  # A range contains the integers it steps through. With a step of 1, as in a range literal,
  # it also contains any number between its bounds: `(1..3) contains 2.5` is true. Anything
  # else, strings and other ranges included, is not contained
  def eval({%Range{} = v1, :contains, v2}) when is_integer(v2), do: {:ok, v2 in v1}

  def eval({%Range{step: 1} = v1, :contains, v2}) when is_float(v2) or is_struct(v2, Decimal) do
    with {:ok, true} <- compare_decimals(v1.first, :<=, v2) do
      compare_decimals(v2, :<=, v1.last)
    end
  end

  # A string contains `blank` and `empty`, which read as `""` here
  def eval({v1, :contains, %struct{}}) when is_binary(v1) and struct in @blank_literals,
    do: {:ok, true}

  def eval({v1, :contains, v2}) when is_binary(v1) and is_binary(v2),
    do: {:ok, String.contains?(v1, v2)}

  # When the left side is a string, the right side is read as text first: a range as `1..2`,
  # a list as `[1, 2]` and a hash as `{"a"=>1}`
  def eval({v1, :contains, v2}) when is_binary(v1), do: {:ok, String.contains?(v1, to_text(v2))}

  def eval({v1, :contains, v2}) when is_list(v1), do: {:ok, v2 in v1}

  def eval({_v1, :contains, _v2}), do: {:ok, false}

  # Decimals compare by value with numbers and other decimals
  def eval({%Decimal{} = v1, op, v2}) when is_number(v2) or is_struct(v2, Decimal),
    do: compare_decimals(v1, op, v2)

  def eval({v1, op, %Decimal{} = v2}) when is_number(v1),
    do: compare_decimals(v1, op, v2)

  def eval({v1, :==, v2}), do: {:ok, v1 == v2}
  def eval({v1, op, v2}) when op in @not_equal_operators, do: {:ok, v1 != v2}

  # Only two numbers, two strings or two dates of the same type have an order. A number against
  # a string is an error, and any other pair is false
  defp eval_order(v1, op, v2)
       when (is_number(v1) and is_number(v2)) or (is_binary(v1) and is_binary(v2)),
       do: {:ok, apply(Kernel, op, [v1, v2])}

  defp eval_order(%Decimal{} = v1, op, v2) when is_number(v2) or is_struct(v2, Decimal),
    do: compare_decimals(v1, op, v2)

  defp eval_order(v1, op, %Decimal{} = v2) when is_number(v1), do: compare_decimals(v1, op, v2)

  defp eval_order(%type{} = v1, op, %type{} = v2) when type in @calendar_types,
    do: {:ok, order_matches?(type.compare(v1, v2), op)}

  defp eval_order(v1, _op, v2) when is_integer(v1) and is_binary(v2),
    do: {:error, "comparison of Integer with String failed"}

  defp eval_order(v1, _op, v2) when is_float(v1) and is_binary(v2),
    do: {:error, "comparison of Float with String failed"}

  defp eval_order(%Decimal{}, _op, v2) when is_binary(v2),
    do: {:error, "comparison of Decimal with String failed"}

  defp eval_order(v1, _op, v2) when is_binary(v1) and is_number(v2),
    do: {:error, "comparison of String with #{to_text(v2)} failed"}

  defp eval_order(v1, _op, %Decimal{}) when is_binary(v1),
    do: {:error, "comparison of String with Decimal failed"}

  defp eval_order(_v1, _op, _v2), do: {:ok, false}

  defp to_text(%Decimal{} = value), do: Solid.NumberHelper.decimal_to_string(value)
  defp to_text(value) when is_float(value), do: Solid.NumberHelper.float_to_string(value)

  defp to_text(value) when is_list(value) or is_map(value) or is_struct(value, Range),
    do: Solid.Inspect.inspect(value)

  defp to_text(value), do: to_string(value)

  # NaN has no order and equals nothing, itself included: only `!=` and `<>` are true
  defp compare_decimals(%Decimal{coef: :NaN}, op, _v2), do: {:ok, op in @not_equal_operators}
  defp compare_decimals(_v1, op, %Decimal{coef: :NaN}), do: {:ok, op in @not_equal_operators}

  defp compare_decimals(v1, op, v2) do
    {:ok, order_matches?(Decimal.compare(to_decimal(v1), to_decimal(v2)), op)}
  end

  defp order_matches?(order, :==), do: order == :eq
  defp order_matches?(order, op) when op in @not_equal_operators, do: order != :eq
  defp order_matches?(order, :<), do: order == :lt
  defp order_matches?(order, :<=), do: order != :gt
  defp order_matches?(order, :>), do: order == :gt
  defp order_matches?(order, :>=), do: order != :lt

  defp to_decimal(%Decimal{} = decimal), do: decimal
  defp to_decimal(integer) when is_integer(integer), do: Decimal.new(integer)
  defp to_decimal(float) when is_float(float), do: Decimal.from_float(float)
end
