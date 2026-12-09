defmodule Solid.NumberHelper do
  @moduledoc false

  @spec to_integer(term) :: {:ok, integer} | {:error, binary}
  def to_integer(input) when is_integer(input), do: {:ok, input}

  # A list is not read as text: `to_string/1` would take it as a charlist
  # (`[50]` is `"2"`) or raise on a non-code point like `[-1]`.
  def to_integer(input) when is_list(input), do: {:error, "invalid integer"}

  def to_integer(input) do
    with impl when impl != nil <- String.Chars.impl_for(input),
         {integer, _} <- Integer.parse(impl.to_string(input)) do
      {:ok, integer}
    else
      _ -> {:error, "invalid integer"}
    end
  end

  @doc """
  Text form of a float: the shortest digits that read back as the same float,
  in scientific notation when the exponent is below -4 or at least 15.

      2.5     -> "2.5"
      100.0   -> "100.0"
      1.0e15  -> "1.0e+15"
      1.0e-5  -> "1.0e-05"
  """
  @spec float_to_string(float) :: String.t()
  def float_to_string(float) when is_float(float) do
    %Decimal{sign: sign, coef: coef, exp: exp} = decimal = Decimal.from_float(float)
    digits = Integer.digits(coef)
    exponent = length(digits) - 1 + exp

    if coef != 0 and (exponent < -4 or exponent >= 15) do
      [first | rest] = digits |> Enum.reverse() |> Enum.drop_while(&(&1 == 0)) |> Enum.reverse()
      fraction = if rest == [], do: "0", else: Enum.join(rest)
      exponent_sign = if exponent < 0, do: "-", else: "+"
      exponent_digits = exponent |> abs() |> Integer.to_string() |> String.pad_leading(2, "0")

      "#{if sign < 0, do: "-"}#{first}.#{fraction}e#{exponent_sign}#{exponent_digits}"
    else
      Decimal.to_string(decimal, :xsd)
    end
  end

  @doc """
  Text form of a decimal: fixed-point, without trailing zeros, and with at
  least one digit after the point.

      1995     -> "1995.0"
      19.90    -> "19.9"
      1E-7     -> "0.0000001"
      1E+20    -> "100000000000000000000.0"
  """
  @spec decimal_to_string(Decimal.t()) :: String.t()
  def decimal_to_string(%Decimal{coef: coef} = decimal) when coef in [:NaN, :inf],
    do: Decimal.to_string(decimal)

  def decimal_to_string(%Decimal{} = decimal) do
    string = decimal |> Decimal.normalize() |> Decimal.to_string(:normal)
    if String.contains?(string, "."), do: string, else: string <> ".0"
  end

  @doc """
  Form of a decimal inside an inspected map or list: `0.<digits>e<exponent>`,
  without trailing zeros.

      1995     -> "0.1995e4"
      19.90    -> "0.199e2"
      1E-7     -> "0.1e-6"
      0        -> "0.0"
  """
  @spec decimal_inspect(Decimal.t()) :: String.t()
  def decimal_inspect(%Decimal{coef: coef} = decimal) when coef in [:NaN, :inf],
    do: Decimal.to_string(decimal)

  def decimal_inspect(%Decimal{sign: sign, coef: 0}),
    do: if(sign < 0, do: "-0.0", else: "0.0")

  def decimal_inspect(%Decimal{} = decimal) do
    %Decimal{sign: sign, coef: coef, exp: exp} = Decimal.normalize(decimal)
    digits = Integer.to_string(coef)
    exponent = exp + String.length(digits)
    "#{if sign < 0, do: "-"}0.#{digits}e#{exponent}"
  end
end
