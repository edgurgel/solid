defmodule Solid.StandardFilter do
  @moduledoc """
  Standard filters
  """

  alias Solid.Literal.{Blank, Empty}

  import Kernel, except: [abs: 1, ceil: 1, round: 1, floor: 1, apply: 2]

  @ascii_whitespace [" ", "\t", "\n", "\v", "\f", "\r"]

  @spec apply(String.t(), list(), Solid.Parser.Loc.t(), keyword()) ::
          {:ok, any()} | {:error, Exception.t(), any()} | {:error, Exception.t()}
  def apply(filter, args, loc, opts) do
    custom_module_or_callback =
      opts[:custom_filters] || Application.get_env(:solid, :custom_filters, __MODULE__)

    strict_filters = Keyword.get(opts, :strict_filters, false)

    with :error <- apply_filter(custom_module_or_callback, filter, args, loc),
         :error <- apply_filter(__MODULE__, filter, args, loc) do
      if strict_filters do
        {:error, %Solid.UndefinedFilterError{loc: loc, filter: filter}, List.first(args)}
      else
        {:ok, List.first(args)}
      end
    end
  end

  defp find_correct_function(module, fn_name, arity, loc) when is_atom(module) do
    module.__info__(:functions)
    |> Enum.find(&(elem(&1, 0) == fn_name))
    |> case do
      {^fn_name, expected_arity} ->
        {:error,
         %Solid.WrongFilterArityError{
           filter: fn_name,
           expected_arity: expected_arity,
           arity: arity,
           loc: loc
         }}

      _ ->
        :error
    end
  end

  defp find_correct_function(_callback, _fn_name, _arity, _loc), do: :error

  defp apply_filter(mod_or_callback, func, args, loc) do
    if is_function(mod_or_callback, 2) do
      mod_or_callback.(func, args)
    else
      with {:ok, func} <- existing_function(mod_or_callback, func) do
        arity = length(args)

        # `existing_function/2` has loaded the module, so `function_exported?/3`
        # can be trusted even with lazy code loading
        if function_exported?(mod_or_callback, func, arity),
          do: {:ok, Kernel.apply(mod_or_callback, func, args)},
          else: find_correct_function(mod_or_callback, func, arity, loc)
      end
    end
  rescue
    # Raised by the filter itself.
    e in ArgumentError ->
      {:error, %Solid.ArgumentError{message: Exception.message(e), loc: loc}}

    e in Solid.ArgumentError ->
      # augment error with loc
      {:error, %{e | loc: loc}}

    UndefinedFunctionError ->
      find_correct_function(mod_or_callback, String.to_existing_atom(func), Enum.count(args), loc)
  end

  # Resolve the filter name to its function atom with String.to_existing_atom/1,
  # but ensure the module is loaded first. Its function-name atoms are only
  # interned once it is loaded, and lazy code loading meant to_existing_atom/1
  # could otherwise raise a flaky ArgumentError for a perfectly valid filter.
  # Loading first keeps this an O(1) atom-table lookup and still never interns
  # arbitrary atoms from untrusted template input.
  defp existing_function(module, func) do
    Code.ensure_loaded(module)
    {:ok, String.to_existing_atom(func)}
  rescue
    ArgumentError -> :error
  end

  @doc """
  Returns the absolute value of a number.

  iex> Solid.StandardFilter.abs(-17)
  17
  iex> Solid.StandardFilter.abs(17)
  17
  iex> Solid.StandardFilter.abs("-17.5")
  17.5
  """
  @spec abs(term) :: number
  def abs(input) do
    input
    |> to_decimal()
    |> Decimal.abs()
    |> then(fn result ->
      if original_float?(input) do
        decimal_to_float(result)
      else
        try_decimal_to_integer(result)
      end
    end)
  end

  @doc """
  Concatenates two strings and returns the concatenated value.

  iex> Solid.StandardFilter.append("www.example.com", "/index.html")
  "www.example.com/index.html"
  """
  @spec append(any, any) :: String.t()
  def append(input, string), do: to_str(input) <> to_str(string)

  @doc """
  Limits a number to a minimum value.

  iex> Solid.StandardFilter.at_least(5, 3)
  5
  iex> Solid.StandardFilter.at_least(2, 4)
  4
  """
  @spec at_least(term, term) :: number
  def at_least(input, minimum) do
    decimal_input = to_decimal(input)
    decimal_minimum = to_decimal(minimum)

    if compare_decimals(decimal_input, decimal_minimum) == :lt do
      if original_float?(minimum) do
        decimal_to_float(decimal_minimum)
      else
        try_decimal_to_integer(decimal_minimum)
      end
    else
      if original_float?(input) do
        decimal_to_float(decimal_input)
      else
        try_decimal_to_integer(decimal_input)
      end
    end
  end

  @doc """
  Limits a number to a maximum value.

  iex> Solid.StandardFilter.at_most(5, 3)
  3
  iex> Solid.StandardFilter.at_most(2, 4)
  2
  iex> Solid.StandardFilter.at_most(1.0, 3)
  1.0
  """
  @spec at_most(term, term) :: number
  def at_most(input, maximum) do
    decimal_input = to_decimal(input)
    decimal_maximum = to_decimal(maximum)

    if compare_decimals(decimal_input, decimal_maximum) == :gt do
      if original_float?(maximum) do
        decimal_to_float(decimal_maximum)
      else
        try_decimal_to_integer(decimal_maximum)
      end
    else
      if original_float?(input) do
        decimal_to_float(decimal_input)
      else
        try_decimal_to_integer(decimal_input)
      end
    end
  end

  @doc """
  Makes the first character of a string capitalized.

  iex> Solid.StandardFilter.capitalize("my great title")
  "My great title"
  iex> Solid.StandardFilter.capitalize(1)
  "1"
  """
  @spec capitalize(any) :: String.t()
  def capitalize(input), do: to_str(input) |> String.capitalize()

  @doc """
  Rounds the input up to the nearest whole number. Liquid tries to convert the input to a number before the filter is applied.

  iex> Solid.StandardFilter.ceil(16.1)
  17
  iex> Solid.StandardFilter.ceil(5)
  5
  iex> Solid.StandardFilter.ceil(20.9999)
  21
  """
  @spec ceil(term) :: integer
  def ceil(input) do
    input
    |> to_decimal()
    |> round_decimal(0, :ceiling)
    |> Decimal.to_integer()
  end

  @doc """
  Converts a `DateTime`/`NaiveDateTime` struct into another date format.
  The input may also be a Unix timestamp or an ISO 8601 date string.

  The format for this syntax is the same as `Calendar.strftime/2`, plus:

    * `%k` and `%l` - the hour from 0 to 23 and from 1 to 12, padded with a space
    * `%L` and `%N` - the fraction of the second, in 3 and 9 digits. A width is the number of
      digits, as in `%6N`
    * `%V` - the ISO 8601 week number
    * `%G` and `%g` - the year the ISO 8601 week belongs to, in 4 and 2 digits
    * `%U` and `%W` - the week number of the year, for weeks that start on Sunday and on Monday
    * `%w` - the day of the week, from 0 for Sunday to 6
    * `%e` - the day of the month, padded with a space
    * `%C` - the century, as in 20 for 2024
    * `%h` - the same as `%b`
    * `%D`, `%F`, `%R`, `%T`, `%r` and `%v` - the same as `%m/%d/%y`, `%Y-%m-%d`, `%H:%M`,
      `%H:%M:%S`, `%I:%M:%S %p` and `%e-%^b-%Y`
    * `%n` and `%t` - a newline and a tab
    * the `^` flag - upper case, as in `%^b`

  To get the current time, pass the special word `"now"` (or `"today"`) to `date`.

  iex> Solid.StandardFilter.date("1970-01-01 00:00:00Z", "%s")
  "0"
  iex> Solid.StandardFilter.date("1970-01-01 00:00:01Z", "%s")
  "1"
  iex> Solid.StandardFilter.date("2024-01-01 09:00:00Z", "%k|%l")
  " 9| 9"
  iex> Solid.StandardFilter.date("2024-12-30 09:00:00.005Z", "%L|%6N|%G-W%V")
  "005|005000|2025-W01"
  iex> Solid.StandardFilter.date("2024-03-05 14:07:09Z", "%e %^b|%F|%T")
  " 5 MAR|2024-03-05|14:07:09"
  """
  @spec date(term, term) :: String.t()
  def date(date, format) when format in [nil, ""] or is_struct(format, Empty), do: date

  def date(date, format) when is_map(date) and is_binary(format) do
    if date_width_too_large?(format), do: raise(%Solid.ArgumentError{message: "internal"})

    try do
      Calendar.strftime(date, expand_directives(format, date))
    rescue
      _ -> ""
    end
  end

  def date(date, format) when is_integer(date) do
    case DateTime.from_unix(date, :second) do
      {:ok, datetime} -> date(datetime, format)
      _ -> ""
    end
  end

  def date(date, format) when date in ["now", "today"] do
    date(NaiveDateTime.utc_now(), format)
  end

  def date(date, format) when is_binary(date) do
    case parse_date(date) do
      {:ok, datetime} ->
        date(datetime, format)

      _ ->
        date
    end
  end

  def date(date, _), do: date

  # A string of digits is a Unix timestamp, as an integer is. A sign is not a digit, so `"-5"`
  # and `"+5"` are date strings
  defp parse_date(<<digit, _::binary>> = date) when digit in ?0..?9 do
    case Integer.parse(date) do
      {timestamp, ""} -> DateTime.from_unix(timestamp)
      _ -> parse_date_string(date)
    end
  end

  defp parse_date(date), do: parse_date_string(date)

  defp parse_date_string(date) do
    # Try our best to parse whatever comes
    parsers = [
      # Our own epoch parser, which does not read a negative timestamp
      Solid.EpochDateTimeParser,
      DateTimeParser.Parser.Tokenizer
    ]

    DateTimeParser.parse_datetime(date, assume_time: true, parsers: parsers)
  end

  # `Calendar.strftime/2` pads a directive such as `%10d` to whatever width it is given, one
  # character at a time, so a huge width takes seconds and gigabytes. A width has no leading
  # zero (`0` is a flag), so more than 4 digits is always too large. `%%` is a literal `%`, so
  # digits after it are text.
  @date_max_width 1000

  defp date_width_too_large?(format) do
    ~r/%%|%[-_0^#]*(\d+)/
    |> Regex.scan(format, capture: :all_but_first)
    |> Enum.any?(fn
      [width] -> byte_size(width) > 4 or String.to_integer(width) > @date_max_width
      [] -> false
    end)
  end

  # Replaces the directives that `Calendar.strftime/2` does not have. `%%` is matched so that the
  # `k` in `%%k` stays text.
  defp expand_directives(format, date) do
    Regex.replace(~r/%%|%([-_0^]*)(\d*)([a-zA-Z])/, format, fn
      "%%", _, _, _ ->
        "%%"

      _, flags, width, directive ->
        padding_flag = flags |> String.replace("^", "") |> String.slice(-1, 1)
        expanded = expand_directive(directive, padding_flag, width, date)

        if String.contains?(flags, "^"),
          do: date |> Calendar.strftime(expanded) |> String.upcase(),
          else: expanded
    end)
  end

  # The hour is padded with a space, unless the directive has its own padding flag
  defp expand_directive("k", "", width, _date), do: "%_#{width}H"
  defp expand_directive("k", flag, width, _date), do: "%#{flag}#{width}H"
  defp expand_directive("l", "", width, _date), do: "%_#{width}I"
  defp expand_directive("l", flag, width, _date), do: "%#{flag}#{width}I"

  # The width is the number of digits after the decimal point, and a padding flag has no effect
  defp expand_directive("N", _flag, width, date), do: fraction(date, width_or(width, 9))
  defp expand_directive("L", _flag, width, date), do: fraction(date, width_or(width, 3))

  defp expand_directive("V", flag, width, date) do
    {_year, week} = iso_week(date)
    pad_number(week, flag, width_or(width, 2))
  end

  defp expand_directive("G", flag, width, date) do
    {year, _week} = iso_week(date)
    pad_number(year, flag, width_or(width, 4))
  end

  defp expand_directive("g", flag, width, date) do
    {year, _week} = iso_week(date)
    pad_number(rem(year, 100), flag, width_or(width, 2))
  end

  defp expand_directive("U", flag, width, date) do
    pad_number(week_of_year(date, :sunday), flag, width_or(width, 2))
  end

  defp expand_directive("W", flag, width, date) do
    pad_number(week_of_year(date, :monday), flag, width_or(width, 2))
  end

  defp expand_directive("w", flag, width, date) do
    pad_number(Date.day_of_week(date, :sunday) - 1, flag, width_or(width, 1))
  end

  defp expand_directive("C", flag, width, date) do
    pad_number(div(date.year, 100), flag, width_or(width, 2))
  end

  defp expand_directive("e", "", width, _date), do: "%_#{width}d"
  defp expand_directive("e", flag, width, _date), do: "%#{flag}#{width}d"
  defp expand_directive("h", flag, width, _date), do: "%#{flag}#{width}b"

  defp expand_directive("D", flag, width, date), do: combined("%m/%d/%y", flag, width, date)
  defp expand_directive("F", flag, width, date), do: combined("%Y-%m-%d", flag, width, date)
  defp expand_directive("R", flag, width, date), do: combined("%H:%M", flag, width, date)
  defp expand_directive("T", flag, width, date), do: combined("%H:%M:%S", flag, width, date)
  defp expand_directive("r", flag, width, date), do: combined("%I:%M:%S %p", flag, width, date)

  defp expand_directive("v", flag, width, date),
    do: "%_d-%b-%Y" |> combined(flag, width, date) |> String.upcase()

  defp expand_directive("n", _flag, _width, _date), do: "\n"
  defp expand_directive("t", _flag, _width, _date), do: "\t"

  defp expand_directive(directive, flag, width, _date), do: "%#{flag}#{width}#{directive}"

  defp combined(format, flag, width, date) do
    padding = if flag == "0", do: "0", else: " "
    date |> Calendar.strftime(format) |> String.pad_leading(width_or(width, 0), padding)
  end

  # Days before the first Sunday (or Monday) of the year are in week 0
  defp week_of_year(date, starting_on) do
    div(Date.day_of_year(date) + 7 - Date.day_of_week(date, starting_on), 7)
  end

  defp fraction(%{microsecond: {microsecond, _precision}}, digits) do
    microsecond
    |> pad_number("0", 6)
    |> String.pad_trailing(digits, "0")
    |> binary_part(0, digits)
  end

  defp iso_week(%{year: year, month: month, day: day}),
    do: :calendar.iso_week_number({year, month, day})

  defp pad_number(number, "-", _width), do: Integer.to_string(number)

  defp pad_number(number, flag, width) do
    padding = if flag == "_", do: " ", else: "0"
    number |> Integer.to_string() |> String.pad_leading(width, padding)
  end

  defp width_or("", default), do: default
  defp width_or(width, _default), do: String.to_integer(width)

  @doc """
  Allows you to specify a fallback in case a value doesn’t exist.
  `default` will show its value if the left side is nil, false, or empty

  iex> Solid.StandardFilter.default(123, 456)
  123

  iex> Solid.StandardFilter.default(nil, 456)
  456

  iex> Solid.StandardFilter.default(false, 456)
  456

  iex> Solid.StandardFilter.default([], 456)
  456

  iex> Solid.StandardFilter.default("", 456)
  456
  """

  @empty_values [nil, false, [], "", %{}, %Empty{}, %Blank{}]

  @spec default(any, any, map) :: any
  def default(input, value \\ "", opts \\ %{}) do
    # A positional third argument is not named options and is ignored
    allow_false = (is_map(opts) and opts["allow_false"]) || false

    case {input, value, allow_false} do
      {false, _, true} -> false
      {input, _, _} when input in @empty_values -> value
      _ -> input
    end
  end

  @doc """
  Divides a number by the specified number.

  The result is rounded down to the nearest integer (that is, the floor) if the divisor is an integer.

  {{ 16 | divided_by: 4 }}
  iex> Solid.StandardFilter.divided_by(16, 4)
  4
  iex> Solid.StandardFilter.divided_by(5, 3)
  1
  iex> Solid.StandardFilter.divided_by(20, 7)
  2
  iex> Solid.StandardFilter.divided_by(-7, 2)
  -4
  """
  @spec divided_by(term, term) :: number
  def divided_by(input, operand) do
    apply_operation(input, operand, &Integer.floor_div/2, untrapped(&Decimal.div/2))
  rescue
    ArithmeticError ->
      raise %Solid.ArgumentError{message: "divided by 0"}
  end

  @doc """
  Makes each character in a string uppercase.
  It has no effect on strings which are already all uppercase.

  iex> Solid.StandardFilter.upcase("aBc")
  "ABC"

  iex> Solid.StandardFilter.upcase(456)
  "456"

  iex> Solid.StandardFilter.upcase(nil)
  ""
  """
  @spec upcase(any) :: String.t()
  def upcase(input), do: input |> to_str() |> String.upcase()

  @doc """
  Makes each character in a string lowercase.
  It has no effect on strings which are already all lowercase.

  iex> Solid.StandardFilter.downcase("aBc")
  "abc"

  iex> Solid.StandardFilter.downcase(456)
  "456"

  iex> Solid.StandardFilter.downcase(nil)
  ""
  """
  @spec downcase(any) :: String.t()
  def downcase(input), do: input |> to_str() |> String.downcase()

  @doc """
  Returns the first item of an array.

  iex> Solid.StandardFilter.first([1, 2, 3])
  1
  iex> Solid.StandardFilter.first([])
  nil
  iex> Solid.StandardFilter.first(%{"a" => "b"})
  ["a", "b"]
  iex> Solid.StandardFilter.first(%{})
  nil
  """
  @spec first(term) :: any
  def first(input) when is_list(input), do: List.first(input)
  def first(input) when is_binary(input), do: String.first(input)
  def first(start.._//_), do: start
  # Maps are not ordered, so the "first" pair is whichever one the map yields first
  def first(input) when is_map(input) and not is_struct(input) do
    case Enum.take(input, 1) do
      [{key, value}] -> [key, value]
      [] -> nil
    end
  end

  def first(_), do: nil

  @doc """
  Rounds a number down to the nearest whole number.
  Solid tries to convert the input to a number before the filter is applied.

  iex> Solid.StandardFilter.floor(1.2)
  1
  iex> Solid.StandardFilter.floor(2.0)
  2
  iex> Solid.StandardFilter.floor("3.5")
  3
  """
  @spec floor(term) :: integer
  def floor(input) do
    input
    |> to_decimal
    |> round_decimal(0, :floor)
    |> Decimal.to_integer()
  end

  @doc """
  Removes all occurrences of nil from an array.

  With a `property`, removes instead the items whose `property` is `nil`. Items are read like
  `where` reads them. If any item has no properties at all (`nil`, a boolean, a float), the
  whole result is `nil`.

  A value that is not an array counts as an array with only that value, and `nil` as an empty
  array.

  iex> Solid.StandardFilter.compact([1, nil, 2, nil, 3])
  [1, 2, 3]
  iex> Solid.StandardFilter.compact([%{"a" => 1}, %{"a" => nil}, %{"b" => 2}], "a")
  [%{"a" => 1}]
  iex> Solid.StandardFilter.compact(["abc", "xyz"], "b")
  ["abc"]
  """
  @spec compact(term, term) :: list | nil
  def compact(input, property \\ nil)

  def compact(input, nil) do
    input
    |> to_array()
    |> Enum.reject(&is_nil/1)
  end

  def compact(input, property) do
    input
    |> to_array()
    |> Enum.reject(fn item ->
      case fetch_property(item, property) do
        {:ok, value} -> value == nil
        :error -> throw({__MODULE__, :no_properties})
      end
    end)
  catch
    :throw, {__MODULE__, :no_properties} -> nil
  end

  @doc """
  Concatenates (joins together) multiple arrays.
  The resulting array contains all the items from the input arrays.

  iex> Solid.StandardFilter.concat([1, 2], [3, 4])
  [1, 2, 3, 4]

  iex> Solid.StandardFilter.concat(nil, [3, 4])
  [3, 4]
  """
  @spec concat(list, list) :: list
  def concat(input, list) when is_list(input) and is_list(list) do
    List.flatten(input) ++ list
  end

  def concat(input, list) when is_struct(input, Range) do
    input = Enum.to_list(input)
    concat(input, list)
  end

  def concat(input, list) when is_struct(list, Range) do
    list = Enum.to_list(list)
    concat(input, list)
  end

  def concat(nil, list) when is_list(list), do: concat([], list)
  def concat(input, list) when is_list(list), do: concat([input], list)

  def concat(_, _) do
    raise %Solid.ArgumentError{message: "concat filter requires an array argument"}
  end

  @doc """
  Join a list of strings returning one String glued by `glue`

  iex> Solid.StandardFilter.join(["a", "b", "c"])
  "a b c"
  iex> Solid.StandardFilter.join(["a", "b", "c"], "-")
  "a-b-c"
  iex> Solid.StandardFilter.join(["a", "b", "c"], 5)
  "a5b5c"
  iex> Solid.StandardFilter.join((0..3), "-")
  "0-1-2-3"
  iex> Solid.StandardFilter.join((3..0//-1), "-")
  "3-2-1-0"
  iex> Solid.StandardFilter.join(5, "-")
  "5"
  """
  @spec join(term, term) :: term
  def join(input, glue \\ " ") do
    input
    |> to_enum()
    |> Enum.map(&to_str/1)
    |> Enum.join(to_str(glue))
  end

  @doc """
  Returns the last item of an array.

  iex> Solid.StandardFilter.last([1, 2, 3])
  3
  iex> Solid.StandardFilter.last([])
  nil
  """
  @spec last(list) :: any
  def last(input) when is_list(input), do: List.last(input)
  def last(input) when is_binary(input), do: String.last(input)
  def last(_..finish//_), do: finish
  def last(_), do: nil

  @doc """
  Removes all whitespaces (tabs, spaces, and newlines) from the beginning of a string.
  The filter does not affect spaces between words.

  iex> Solid.StandardFilter.lstrip("          So much room for activities!          ")
  "So much room for activities!          "
  """
  @spec lstrip(term) :: term
  def lstrip(input), do: String.trim_leading(to_str(input))

  @doc """
  Split input string into an array of substrings separated by given pattern.

  iex> Solid.StandardFilter.split("a b c", " ")
  ~w(a b c)
  iex> Solid.StandardFilter.split("", " ")
  []
  iex> Solid.StandardFilter.split(" a  b\\tc\\nd ", " ")
  ~w(a b c d)
  iex> Solid.StandardFilter.split(",a,,b,,", ",")
  ["", "a", "", "b"]
  iex> Solid.StandardFilter.split("abc", "")
  ~w(a b c)
  """
  @spec split(term, term) :: list(String.t())
  def split(input, pattern) do
    input = to_str(input)

    case to_str(pattern) do
      " " ->
        String.split(input, @ascii_whitespace, trim: true)

      "" ->
        String.codepoints(input)

      pattern ->
        input
        |> String.split(pattern)
        |> Enum.reverse()
        |> Enum.drop_while(&(&1 == ""))
        |> Enum.reverse()
    end
  end

  @doc """
  Creates an array with the value of `property` of each item in an array.

  A value that is not an array counts as an array with only that value, and `nil` as an empty
  array. Items without properties, such as `nil`, booleans and floats, map to `nil`.

  iex> Solid.StandardFilter.map([%{"a" => "A"}, %{"a" => 1}], "a")
  ["A", 1]
  iex> Solid.StandardFilter.map(%{"a" => "A"}, "a")
  ["A"]
  iex> Solid.StandardFilter.map([%{"a" => "A"}, nil, 1.5], "a")
  ["A", nil, nil]
  """
  def map(input, property) do
    input
    |> to_array()
    |> Enum.map(fn item ->
      case fetch_property(item, property) do
        {:ok, value} -> value
        :error -> nil
      end
    end)
  end

  @doc """
  Subtracts a number from another number.

  iex> Solid.StandardFilter.minus(4, 2)
  2
  iex> Solid.StandardFilter.minus(16, 4)
  12
  iex> Solid.StandardFilter.minus(183.357, 12)
  171.357
  """
  @spec minus(term, term) :: number
  def minus(input, number) do
    apply_operation(input, number, &Kernel.-/2, untrapped(&Decimal.sub/2))
  end

  @doc """
  Subtracts a number from another number.

  iex> Solid.StandardFilter.modulo(3, 2)
  1
  iex> Solid.StandardFilter.modulo(24, 7)
  3
  iex> Solid.StandardFilter.modulo(183.357, 12)
  3.357
  iex> Solid.StandardFilter.modulo(-7, 3)
  2
  """
  @spec modulo(term, term) :: number
  def modulo(dividend, divisor) do
    if Decimal.equal?(Decimal.new(0), to_decimal(divisor)) do
      raise %Solid.ArgumentError{message: "divided by 0"}
    end

    apply_operation(dividend, divisor, &Integer.mod/2, &decimal_mod/2)
  end

  # Infinity has no remainder, so it gives NaN instead of raising. A number
  # over ±Infinity is returned unchanged, without taking the divisor's sign
  defp decimal_mod(%Decimal{coef: :inf}, _divisor), do: %Decimal{coef: :NaN}
  defp decimal_mod(dividend, %Decimal{coef: :inf}), do: dividend

  # The result takes the sign of the divisor, and a zero result is never -0.0
  defp decimal_mod(dividend, divisor) do
    result = Decimal.rem(dividend, divisor)

    cond do
      Decimal.equal?(result, 0) -> %{result | sign: 1}
      result.sign == divisor.sign -> result
      true -> Decimal.add(result, divisor)
    end
  end

  @doc """
  Adds a number to another number.

  iex> Solid.StandardFilter.plus(4, 2)
  6
  iex> Solid.StandardFilter.plus(16, 4)
  20
  iex> Solid.StandardFilter.plus("16", 4)
  20
  iex> Solid.StandardFilter.plus(183.357, 12)
  195.357
  iex> Solid.StandardFilter.plus("183.357", 12)
  195.357
  iex> Solid.StandardFilter.plus("183.ABC357", 12)
  195
  """
  @spec plus(term, term) :: number
  def plus(input, number) do
    apply_operation(input, number, &Kernel.+/2, untrapped(&Decimal.add/2))
  end

  @doc """
  Returns sum of all elements in an enumerable
  Allowing for an optional property to be passed in

  iex> Solid.StandardFilter.sum([1])
  1
  iex> Solid.StandardFilter.sum([1.0])
  1.0
  iex> Solid.StandardFilter.sum([0.1, 0.2])
  0.3
  iex> Solid.StandardFilter.sum([])
  0
  iex> Solid.StandardFilter.sum([1, 2, 3])
  6
  iex> Solid.StandardFilter.sum(1..3)
  6
  iex> Solid.StandardFilter.sum([%{"a" => 1}, %{"a" => 10}])
  0
  iex> Solid.StandardFilter.sum([%{"a" => 1}, %{"a" => 10}], "a")
  11
  """
  @spec sum(term, term) :: number
  def sum(input, property \\ nil)

  # A range holds only integers, so its sum has a closed formula and no list is built
  def sum(%Range{} = range, nil), do: Enum.sum(range)

  def sum(input, property) do
    property = if property, do: to_str(property), else: nil

    # Track if any value is a float
    {sum_decimal, has_float?} =
      input
      |> to_enum
      |> Enum.reduce({Decimal.new(0), false}, fn value, {acc, has_float} ->
        actual_value =
          cond do
            property == nil ->
              value

            true ->
              cond do
                is_struct(value, Empty) or is_struct(value, Blank) or is_binary(value) or
                  is_boolean(value) or is_nil(value) ->
                  0

                is_map(value) ->
                  value[property] || 0

                true ->
                  raise %Solid.ArgumentError{message: "cannot select the property '#{property}'"}
              end
          end

        # Check if this value is a float
        is_float = original_float?(actual_value)

        {Decimal.add(acc, to_decimal(actual_value)), has_float or is_float}
      end)

    if has_float? do
      decimal_to_float(sum_decimal)
    else
      try_decimal_to_integer(sum_decimal)
    end
  end

  defp to_enum(input) do
    cond do
      is_list(input) -> List.flatten(input)
      is_struct(input, Range) -> Enum.to_list(input)
      is_tuple(input) -> Tuple.to_list(input)
      true -> [input]
    end
  end

  @doc """
  Adds the specified string to the beginning of another string.

  iex> Solid.StandardFilter.prepend("/index.html", "www.example.com")
  "www.example.com/index.html"
  """
  @spec prepend(any, any) :: String.t()
  def prepend(input, string), do: to_str(string) <> to_str(input)

  @doc """
  Removes every occurrence of the specified substring from a string.

  iex> Solid.StandardFilter.remove("I strained to see the train through the rain", "rain")
  "I sted to see the t through the "
  """
  @spec remove(String.t(), String.t()) :: String.t()
  def remove(input, string) do
    String.replace(to_str(input), to_str(string), "")
  end

  @doc """
  Removes only the first occurrence of the specified substring from a string.

  iex> Solid.StandardFilter.remove_first("I strained to see the train through the rain", "rain")
  "I sted to see the train through the rain"
  """
  @spec remove_first(String.t(), String.t()) :: String.t()
  def remove_first(input, string) do
    String.replace(to_str(input), to_str(string), "", global: false)
  end

  @doc """
  Removes only the last occurrence of the specified substring from a string.

  iex> Solid.StandardFilter.remove_last("I strained to see the train through the rain", "rain")
  "I strained to see the train through the "
  """
  @spec remove_last(String.t(), String.t()) :: String.t()
  def remove_last(input, string) do
    replace_last(input, string, "")
  end

  @doc """
  Replaces every occurrence of an argument in a string with the second argument.

  iex> Solid.StandardFilter.replace("Take my protein pills and put my helmet on", "my", "your")
  "Take your protein pills and put your helmet on"
  """
  @spec replace(term, term, term) :: String.t()
  def replace(input, string, replacement \\ "") do
    String.replace(to_str(input), to_str(string), to_str(replacement))
  end

  defp to_str(%Empty{}), do: ""
  defp to_str(%Blank{}), do: ""

  # defp to_str(%datetime_module{} = datetime)
  #      when datetime_module in [DateTime, NaiveDateTime, Date, Time] do
  #   to_string(datetime)
  # end

  defp to_str(%Decimal{} = input), do: Solid.NumberHelper.decimal_to_string(input)
  defp to_str(input) when is_map(input) or is_list(input), do: Solid.Inspect.inspect(input)

  defp to_str(input) when is_float(input), do: Solid.NumberHelper.float_to_string(input)

  # Tuples, pids, references and functions have no String.Chars implementation
  defp to_str(input) do
    if String.Chars.impl_for(input), do: to_string(input), else: Kernel.inspect(input)
  end

  @doc """
  Replaces only the first occurrence of the first argument in a string with the second argument.

  iex> Solid.StandardFilter.replace_first("Take my protein pills and put my helmet on", "my", "your")
  "Take your protein pills and put my helmet on"
  """
  @spec replace_first(String.t(), String.t(), String.t()) :: String.t()
  def replace_first(input, string, replacement \\ "") do
    input |> to_str() |> String.replace(to_str(string), to_str(replacement), global: false)
  end

  @doc """
  Replaces only the last occurrence of the first argument in a string with the second argument.

  iex> Solid.StandardFilter.replace_last("Take my protein pills and put my helmet on", "my", "your")
  "Take my protein pills and put your helmet on"
  iex> Solid.StandardFilter.replace_last("hello", "l", "p")
  "helpo"
  iex> Solid.StandardFilter.replace_last("hello", "ll", "")
  "heo"
  iex> Solid.StandardFilter.replace_last("abab", "b", "c")
  "abac"
  iex> Solid.StandardFilter.replace_last("abab", "a", "c")
  "abcb"
  iex> Solid.StandardFilter.replace_last("aaaaa", "a", "b")
  "aaaab"
  iex> Solid.StandardFilter.replace_last("aaaaa", "aa", "b")
  "aaab"
  iex> Solid.StandardFilter.replace_last("foo", "bar", "baz")
  "foo"
  iex> Solid.StandardFilter.replace_last("foo", "f", "b")
  "boo"
  iex> Solid.StandardFilter.replace_last("Take my protein", nil, "#")
  "Take my protein#"
  """
  @spec replace_last(String.t(), String.t(), String.t()) :: String.t()
  def replace_last(input, string, replacement) do
    input = to_str(input)
    string_arg = to_str(string)
    replacement = to_str(replacement)

    case last_index(input, string_arg) do
      nil ->
        if string_arg == "" do
          input <> replacement
        else
          input
        end

      index ->
        prefix = :binary.part(input, 0, index)

        suffix =
          :binary.part(
            input,
            index + byte_size(string_arg),
            byte_size(input) - (index + byte_size(string_arg))
          )

        prefix <> replacement <> suffix
    end
  end

  defp last_index(input, string) do
    input_len = byte_size(input)
    string_len = byte_size(string)

    if string_len == 0 or string_len > input_len do
      nil
    else
      0..(input_len - string_len)
      |> Enum.reverse()
      |> Enum.find(fn i ->
        :binary.part(input, i, string_len) == string
      end)
    end
  end

  @doc """
  Reverses the order of the items in an array. reverse cannot reverse a string.

  iex> Solid.StandardFilter.reverse(["a", "b", "c"])
  ["c", "b", "a"]
  """
  @spec reverse(term) :: list
  def reverse(input) do
    input
    |> to_enum()
    |> Enum.reverse()
  end

  @doc """
  Rounds an input number to the nearest integer or,
  if a number is specified as an argument, to that number of decimal places.

  iex> Solid.StandardFilter.round(1.2)
  1
  iex> Solid.StandardFilter.round(2.7)
  3
  iex> Solid.StandardFilter.round(183.357, 2)
  183.36
  iex> Solid.StandardFilter.round(nil, 2)
  0
  iex> Solid.StandardFilter.round(5.666, 1.2)
  5.7
  """
  @spec round(term, term) :: number
  def round(input, precision \\ nil)

  def round(input, precision) when is_binary(input) do
    precision = to_integer(precision)

    input
    |> to_decimal()
    |> round_decimal(precision)
    |> then(fn result ->
      if original_float?(input) and precision > 0 do
        decimal_to_float(result)
      else
        try_decimal_to_integer(result)
      end
    end)
  end

  def round(input, precision) when is_integer(input) do
    precision = to_integer(precision)

    if precision < 0 do
      input
      |> Decimal.new()
      |> round_decimal(precision)
      |> Decimal.to_integer()
    else
      input
    end
  end

  def round(input, precision) when is_float(input) do
    precision = to_integer(precision)

    if precision <= 0 do
      Decimal.from_float(input)
      |> round_decimal(precision)
      |> Decimal.to_integer()
    else
      Decimal.from_float(input)
      |> round_decimal(precision)
      |> decimal_to_float()
      |> Kernel.+(0.0)
    end
  end

  def round(%Decimal{} = input, precision) do
    precision = to_integer(precision)
    result = round_decimal(input, precision)

    if precision <= 0, do: Decimal.to_integer(result), else: decimal_to_float(result)
  end

  def round(_, _), do: 0

  @doc """
  Removes all whitespace (tabs, spaces, and newlines) from the right side of a string.

  iex> Solid.StandardFilter.rstrip("          So much room for activities!          ")
  "          So much room for activities!"
  """
  @spec rstrip(term) :: String.t()
  def rstrip(input), do: String.trim_trailing(to_str(input))

  @doc """
  Returns the number of characters in a string or the number of items in an array.

  iex> Solid.StandardFilter.size("Ground control to Major Tom.")
  28
  iex> Solid.StandardFilter.size(~w(ground control to Major Tom.))
  5
  """
  @spec size(term) :: non_neg_integer
  def size(input) when is_binary(input), do: String.length(input)

  def size(range) when is_struct(range, Range), do: Enum.count(range)

  def size(input) when (not is_struct(input) and is_map(input)) or is_list(input) do
    Enum.count(input)
  end

  def size(_), do: 0

  @doc """
  Returns a substring of 1 character beginning at the index specified by the argument passed in.
  An optional second argument specifies the length of the substring to be returned.

  String indices are numbered starting from 0.

  iex> Solid.StandardFilter.slice("Liquid", 0)
  "L"

  iex> Solid.StandardFilter.slice("Liquid", 2)
  "q"

  iex> Solid.StandardFilter.slice("Liquid", 2, 5)
  "quid"
  iex> Solid.StandardFilter.slice("Liquid", -3, 2)
  "ui"

  A negative index counts from the end. Nothing is returned when it is before the beginning.

  iex> Solid.StandardFilter.slice("Liquid", -7, 2)
  ""

  iex> Solid.StandardFilter.slice([1, 2, 3], 1, 2)
  [2, 3]
  """
  @spec slice(term, term, term) :: String.t() | list
  def slice(input, offset, length \\ nil)

  def slice(input, offset, length) do
    offset = to_integer!(offset)

    length =
      if length do
        max(0, to_integer!(length))
      else
        1
      end

    input = if is_list(input), do: input, else: to_str(input)

    # Elixir clamps a start before the beginning to 0, Liquid returns nothing
    length = if offset < 0 and -offset > size(input), do: 0, else: length

    if is_list(input) do
      Enum.slice(input, offset, length)
    else
      String.slice(input, offset, length)
    end
  end

  @doc """
  Sorts items in an array, or by a property of each item when `property` is given.
  The order is case-sensitive. `nil` values, and items without the property, are placed last.

  Numbers are compared with numbers and strings with strings. Comparing values of other
  combinations of types is an error.

  iex> Solid.StandardFilter.sort(~w(zebra octopus giraffe SallySnake))
  ~w(SallySnake giraffe octopus zebra)

  iex> Solid.StandardFilter.sort([%{"n" => 10}, %{"m" => 1}, %{"n" => 9}], "n")
  [%{"n" => 9}, %{"n" => 10}, %{"m" => 1}]
  """
  @spec sort(any, any) :: list | nil
  def sort(input, property \\ nil) do
    sort_by_property(input, property, &compare_values/2)
  end

  @doc """
  Sorts items in an array in case-insensitive order, or by a property of each item when
  `property` is given. `nil` values, and items without the property, are placed last.

  iex> Solid.StandardFilter.sort_natural(~w(zebra octopus giraffe SallySnake))
  ~w(giraffe octopus SallySnake zebra)

  iex> Solid.StandardFilter.sort_natural(["b", "a", nil, "C", "B", "A"])
  ["a", "A", "b", "B", "C", nil]

  iex> Solid.StandardFilter.sort_natural([%{"t" => "b"}, %{"t" => "C"}, %{"t" => "a"}], "t")
  [%{"t" => "a"}, %{"t" => "b"}, %{"t" => "C"}]

  iex> Solid.StandardFilter.sort_natural(123)
  [123]
  """
  @spec sort_natural(any, any) :: list | nil
  def sort_natural(input, property \\ nil) do
    sort_by_property(input, property, &compare_natural/2)
  end

  # Without a property, items are compared directly. With one, each item is compared by
  # the value of that property, and the result is nil if any item doesn't have properties.
  defp sort_by_property(input, property, compare) do
    items = to_array(input)

    cond do
      items == [] ->
        []

      property == nil ->
        Enum.sort(items, &(compare.(&1, &2) != :gt))

      Enum.all?(items, &has_properties?/1) ->
        items
        |> Enum.map(&{elem(fetch_property(&1, property), 1), &1})
        |> Enum.sort(fn {a, _}, {b, _} -> compare.(a, b) != :gt end)
        |> Enum.map(&elem(&1, 1))

      true ->
        nil
    end
  end

  # `nil` sorts after everything else
  defp compare_values(a, b) do
    case compare_same_type(a, b) do
      nil when a == nil -> :gt
      nil when b == nil -> :lt
      nil -> raise %Solid.ArgumentError{message: "cannot sort values of incompatible types"}
      result -> result
    end
  end

  defp compare_same_type(a, b) when is_number(a) and is_number(b), do: compare_ordered(a, b)
  defp compare_same_type(a, b) when is_binary(a) and is_binary(b), do: compare_ordered(a, b)
  defp compare_same_type(a, b) when is_list(a) and is_list(b), do: compare_lists(a, b)
  defp compare_same_type(a, b) when a == b, do: :eq
  defp compare_same_type(_a, _b), do: nil

  defp compare_ordered(a, b) do
    cond do
      a < b -> :lt
      a > b -> :gt
      true -> :eq
    end
  end

  # Element by element, then the shorter list first. nil if any pair can't be compared.
  defp compare_lists([], []), do: :eq
  defp compare_lists([], _), do: :lt
  defp compare_lists(_, []), do: :gt

  defp compare_lists([a | rest_a], [b | rest_b]) do
    case compare_same_type(a, b) do
      :eq -> compare_lists(rest_a, rest_b)
      result -> result
    end
  end

  # `nil` sorts after everything else, other values are compared
  # case-insensitively as strings
  defp compare_natural(nil, nil), do: :eq
  defp compare_natural(nil, _), do: :gt
  defp compare_natural(_, nil), do: :lt

  defp compare_natural(a, b) do
    compare_ordered(String.downcase(to_str(a)), String.downcase(to_str(b)))
  end

  @doc """
  Removes all whitespace (tabs, spaces, and newlines) from both the left and right side of a string.
  It does not affect spaces between words.

  iex> Solid.StandardFilter.strip("          So much room for activities!          ")
  "So much room for activities!"
  """
  @spec strip(term) :: String.t()
  def strip(input), do: String.trim(to_str(input))

  @doc """
  Removes leading and trailing whitespace and collapses consecutive whitespace to a single space.

  iex> Solid.StandardFilter.squish("  foo   bar  baz  ")
  "foo bar baz"

  iex> Solid.StandardFilter.squish("foo\\n  bar\\t baz")
  "foo bar baz"

  iex> Solid.StandardFilter.squish("   ")
  ""

  iex> Solid.StandardFilter.squish(nil)
  ""
  """
  @spec squish(term) :: String.t()
  def squish(input) do
    input
    |> to_str()
    |> String.split()
    |> Enum.join(" ")
  end

  @doc """
  Multiplies a number by another number.

  iex> Solid.StandardFilter.times(3, 2)
  6
  iex> Solid.StandardFilter.times(24, 7)
  168
  iex> Solid.StandardFilter.times(183.357, 12)
  2200.284
  """
  @spec times(term, term) :: number
  def times(input, operand) do
    apply_operation(input, operand, &Kernel.*/2, untrapped(&Decimal.mult/2))
  end

  # As with floats, an invalid operation such as Infinity - Infinity or
  # 0 * Infinity gives NaN, and a division by zero gives ±Infinity or NaN
  defp untrapped(decimal_fun) do
    fn input, operand ->
      Decimal.Context.with(%{Decimal.Context.get() | traps: []}, fn ->
        decimal_fun.(input, operand)
      end)
    end
  end

  # Integers are operated on directly so big integers keep their precision
  defp apply_operation(input, operand, integer_fun, decimal_fun) do
    input_number = to_decimal(input)
    operand_number = to_decimal(operand)

    if original_float?(input) or original_float?(operand) do
      decimal_fun.(input_number, operand_number)
      |> decimal_to_float()
    else
      integer_fun.(Decimal.to_integer(input_number), Decimal.to_integer(operand_number))
    end
  end

  @doc """
  truncate shortens a string down to the number of characters passed as a parameter.
  If the number of characters specified is less than the length of the string, an ellipsis (…) is appended to the string
  and is included in the character count.

  iex> Solid.StandardFilter.truncate("Ground control to Major Tom.", 20)
  "Ground control to..."

  # Custom ellipsis

  truncate takes an optional second parameter that specifies the sequence of characters to be appended to the truncated string.
  By default this is an ellipsis (…), but you can specify a different sequence.

  The length of the second parameter counts against the number of characters specified by the first parameter.
  For example, if you want to truncate a string to exactly 10 characters, and use a 3-character ellipsis,
  use 13 for the first parameter of truncate, since the ellipsis counts as 3 characters.

  iex> Solid.StandardFilter.truncate("Ground control to Major Tom.", 25, ", and so on")
  "Ground control, and so on"

  # No ellipsis

  You can truncate to the exact number of characters specified by the first parameter
  and show no trailing characters by passing a blank string as the second parameter:

  iex> Solid.StandardFilter.truncate("Ground control to Major Tom.", 20, "")
  "Ground control to Ma"
  """
  @spec truncate(term, term, term) :: String.t() | nil
  def truncate(input, length \\ 50, ellipsis \\ "...")
  def truncate(nil, _length, _ellipsis), do: nil

  def truncate(input, length, ellipsis) do
    length = to_integer!(length)
    input = to_str(input)
    ellipsis = to_str(ellipsis)

    if String.length(input) > length do
      length = max(0, length - String.length(ellipsis))
      slice(input, 0, length) <> ellipsis
    else
      input
    end
  end

  @doc """
  Shortens a string down to the number of words passed as the argument.
  If the specified number of words is less than the number of words in the string, an ellipsis (…) is appended to the string.

  iex> Solid.StandardFilter.truncatewords("Ground control to Major Tom.", 3)
  "Ground control to..."

  # Custom ellipsis

  `truncatewords` takes an optional second parameter that specifies the sequence of characters to be appended to the truncated string.
  By default this is an ellipsis (…), but you can specify a different sequence.

  iex> Solid.StandardFilter.truncatewords("Ground control to Major Tom.", 3, "--")
  "Ground control to--"

  # No ellipsis

  You can avoid showing trailing characters by passing a blank string as the second parameter:

  iex> Solid.StandardFilter.truncatewords("Ground control to Major Tom.", 3, "")
  "Ground control to"
  """
  @spec truncatewords(term, term, term) :: String.t()
  def truncatewords(input, max_words \\ 15, ellipsis \\ "...")
  def truncatewords(nil, _max_words, _ellipsis), do: ""

  def truncatewords(input, max_words, ellipsis) do
    input = to_str(input)
    max_words = to_integer!(max_words)
    max_words = max(max_words, 1)
    ellipsis = to_str(ellipsis)

    words =
      input
      |> String.split([" ", "\n", "\t"], trim: true)

    if length(words) > max_words do
      Enum.take(words, max_words)
      |> Enum.intersperse(" ")
      |> to_string
      |> Kernel.<>(ellipsis)
    else
      input
    end
  end

  @doc """
  Removes any duplicate elements in an array. When `property` is given, items are duplicates
  when they have the same value for that property, and the first one is kept.

  Output
  iex> Solid.StandardFilter.uniq(~w(ants bugs bees bugs ants))
  ~w(ants bugs bees)

  iex> Solid.StandardFilter.uniq([%{"t" => "a", "i" => 1}, %{"t" => "a", "i" => 2}], "t")
  [%{"t" => "a", "i" => 1}]
  """
  @spec uniq(any, any) :: list | nil
  def uniq(input, property \\ nil)

  def uniq(input, nil) do
    input
    |> to_enum()
    |> Enum.uniq()
  end

  def uniq(input, property) do
    input
    |> to_array()
    |> Enum.uniq_by(fn item ->
      case fetch_property(item, property) do
        {:ok, value} -> value
        :error -> throw({__MODULE__, :no_properties})
      end
    end)
  catch
    :throw, {__MODULE__, :no_properties} -> nil
  end

  @doc """
  Removes any newline characters (line breaks) from a string.

  Output
  iex> Solid.StandardFilter.strip_newlines("Test \\ntext\\r\\n with line breaks.")
  "Test text with line breaks."
  """
  @spec strip_newlines(term) :: String.t()
  def strip_newlines(input) do
    binary = to_str(input)
    pattern = :binary.compile_pattern(["\r\n", "\n"])
    String.replace(binary, pattern, "")
  end

  @doc """
  Replaces every newline in a string with an HTML line break (<br />).

  Output
  iex> Solid.StandardFilter.newline_to_br("Test \\ntext\\r\\n with line breaks.")
  "Test <br />\\ntext<br />\\n with line breaks."
  """
  @spec newline_to_br(term) :: String.t()
  def newline_to_br(input) do
    binary = to_str(input)
    pattern = :binary.compile_pattern(["\r\n", "\n"])
    String.replace(binary, pattern, "<br />\n")
  end

  @doc """
  Creates an array including only the objects with a given property value,
  or any truthy value by default.

  Output
  iex> input = [
  ...>   %{"id" => 1, "type" => "kitchen"},
  ...>   %{"id" => 2, "type" => "bath"},
  ...>   %{"id" => 3, "type" => "kitchen"}
  ...> ]
  iex> Solid.StandardFilter.where(input, "type", "kitchen")
  [%{"id" => 1, "type" => "kitchen"}, %{"id" => 3, "type" => "kitchen"}]

  iex> input = [
  ...>   %{"id" => 1, "available" => true},
  ...>   %{"id" => 2, "available" => false},
  ...>   %{"id" => 3, "available" => true},
  ...>   %{"id" => 4, "available" => nil},
  ...>   %{"id" => 5}
  ...> ]
  iex> Solid.StandardFilter.where(input, "available")
  [%{"id" => 1, "available" => true}, %{"id" => 3, "available" => true}]
  """
  @spec where(term, term, term) :: list | nil
  def where(input, property, value \\ nil) do
    filter_array(input, property, value, [], &Enum.filter/2)
  end

  @doc """
  Creates an array excluding the objects with a given property value,
  or any truthy value by default.

  iex> input = [
  ...>   %{"id" => 1, "type" => "kitchen"},
  ...>   %{"id" => 2, "type" => "bath"},
  ...>   %{"id" => 3}
  ...> ]
  iex> Solid.StandardFilter.reject(input, "type", "kitchen")
  [%{"id" => 2, "type" => "bath"}, %{"id" => 3}]
  iex> Solid.StandardFilter.reject(input, "type")
  [%{"id" => 3}]
  """
  @spec reject(term, term, term) :: list | nil
  def reject(input, property, value \\ nil) do
    filter_array(input, property, value, [], &Enum.reject/2)
  end

  @doc """
  Tests whether any object in an array has a given property value,
  or any truthy value by default.

  iex> input = [%{"id" => 1, "type" => "kitchen"}, %{"id" => 2}]
  iex> Solid.StandardFilter.has(input, "type", "kitchen")
  true
  iex> Solid.StandardFilter.has(input, "type", "bath")
  false
  iex> Solid.StandardFilter.has(input, "id")
  true
  """
  @spec has(term, term, term) :: boolean | nil
  def has(input, property, value \\ nil) do
    filter_array(input, property, value, false, &Enum.any?/2)
  end

  @doc """
  Returns the first object in an array with a given property value,
  or any truthy value by default. Returns `nil` when nothing matches.

  iex> input = [%{"id" => 1, "type" => "kitchen"}, %{"id" => 2, "type" => "bath"}]
  iex> Solid.StandardFilter.find(input, "type", "bath")
  %{"id" => 2, "type" => "bath"}
  iex> Solid.StandardFilter.find(input, "type", "garage")
  nil
  """
  @spec find(term, term, term) :: term
  def find(input, property, value \\ nil) do
    filter_array(input, property, value, nil, &Enum.find/2)
  end

  @doc """
  Returns the index of the first object in an array with a given property value,
  or any truthy value by default. Returns `nil` when nothing matches.

  iex> input = [%{"id" => 1, "type" => "kitchen"}, %{"id" => 2, "type" => "bath"}]
  iex> Solid.StandardFilter.find_index(input, "type", "bath")
  1
  iex> Solid.StandardFilter.find_index(input, "type", "garage")
  nil
  """
  @spec find_index(term, term, term) :: non_neg_integer | nil
  def find_index(input, property, value \\ nil) do
    filter_array(input, property, value, nil, &Enum.find_index/2)
  end

  # Shared by `where`, `reject`, `has`, `find` and `find_index`.
  #
  # An item matches when its `property` equals `value`, or, without a value, when the
  # property is truthy (anything except `nil` and `false`). An empty input returns
  # `default`. If the items are checked up to one that doesn't have properties at all
  # (`nil`, a boolean, a float), the whole result is `nil`.
  defp filter_array(input, property, value, default, enum_fun) do
    case to_array(input) do
      [] ->
        default

      items ->
        enum_fun.(items, fn item ->
          case fetch_property(item, property) do
            {:ok, found} when value == nil -> found not in [nil, false]
            {:ok, found} -> found == value
            :error -> throw({__MODULE__, :no_properties})
          end
        end)
    end
  catch
    :throw, {__MODULE__, :no_properties} -> nil
  end

  # Like `to_enum/1`, but `nil` is an empty array
  defp to_array(nil), do: []
  defp to_array(input), do: to_enum(input)

  defp has_properties?(item) do
    is_map(item) or is_binary(item) or is_integer(item)
  end

  # Reads `property` from an array item:
  #
  #   * maps return the value under that key
  #   * strings return `property` itself when they contain it, or the character at an
  #     integer position
  #   * integers return the bit at an integer position
  #
  # Returns `:error` for items that don't have properties, and raises when the item has
  # properties but `property` has the wrong type for it.
  defp fetch_property(item, property) when is_struct(item) do
    case Solid.Matcher.match(item, [property]) do
      {:ok, value} -> {:ok, value}
      {:error, _} -> {:ok, nil}
    end
  end

  defp fetch_property(item, property) when is_map(item), do: {:ok, Map.get(item, property)}

  defp fetch_property(item, property) when is_binary(item) and is_binary(property) do
    {:ok, if(String.contains?(item, property), do: property)}
  end

  defp fetch_property(item, property) when is_binary(item) and is_integer(property) do
    {:ok, String.at(item, property)}
  end

  defp fetch_property(item, property) when is_integer(item) and is_integer(property) do
    {:ok, if(property < 0, do: 0, else: Bitwise.band(Bitwise.bsr(item, property), 1))}
  end

  defp fetch_property(item, property) do
    if has_properties?(item) do
      raise %Solid.ArgumentError{message: "cannot select the property '#{to_str(property)}'"}
    else
      :error
    end
  end

  @doc """
  Removes any HTML tags from a string.

  `<script>` and `<style>` elements and comments are removed with their content. An opening
  without its closing is kept as it is.

  Output
  iex> Solid.StandardFilter.strip_html("Have <em>you</em> read <strong>Ulysses</strong>?")
  "Have you read Ulysses?"
  iex> Solid.StandardFilter.strip_html("<!-- foo bar \\n test -->test")
  "test"
  """
  @html_blocks %{"<script" => "</script>", "<!--" => "-->", "<style" => "</style>"}
  @html_tags %{"<" => ">"}
  @spec strip_html(term) :: String.t()
  def strip_html(input) do
    input
    |> to_str()
    |> remove_between(@html_blocks)
    |> IO.iodata_to_binary()
    |> remove_between(@html_tags)
    |> IO.iodata_to_binary()
  end

  defp remove_between(text, pairs) when pairs == %{}, do: [text]

  defp remove_between(text, pairs) do
    case :binary.match(text, Map.keys(pairs)) do
      {start, length} ->
        <<before::binary-size(start), opening::binary-size(length), rest::binary>> = text

        case :binary.split(rest, pairs[opening]) do
          [_removed, rest] -> [before | remove_between(rest, pairs)]
          # No later opening of this kind can be closed either
          [rest] -> [before, opening | remove_between(rest, Map.delete(pairs, opening))]
        end

      :nomatch ->
        [text]
    end
  end

  @doc """
  URL encodes the string.

  Output
  iex> Solid.StandardFilter.url_encode("john@liquid.com")
  "john%40liquid.com"

  iex> Solid.StandardFilter.url_encode("Tetsuro Takara")
  "Tetsuro+Takara"
  """
  @spec url_encode(term) :: String.t() | nil
  def url_encode(nil), do: nil

  def url_encode(input) do
    input
    |> to_str()
    |> URI.encode_www_form()
  end

  @doc """
  URL decodes the string.

  Output
  iex> Solid.StandardFilter.url_decode("%27Stop%21%27+said+Fred")
  "'Stop!' said Fred"
  """
  @spec url_decode(term) :: String.t() | nil
  def url_decode(nil), do: nil

  def url_decode(input) do
    result =
      input
      |> to_str()
      |> URI.decode_www_form()

    if String.valid?(result) do
      result
    else
      raise %Solid.ArgumentError{message: "invalid byte sequence in UTF-8"}
    end
  end

  @doc """
  HTML encodes the string.

  Output
  iex> Solid.StandardFilter.escape("Have you read 'James & the Giant Peach'?")
  "Have you read &#39;James &amp; the Giant Peach&#39;?"
  """
  @spec escape(term) :: String.t() | nil
  def escape(nil), do: nil

  def escape(input) do
    input
    |> to_str()
    |> Solid.HTML.html_escape()
  end

  @doc """
  HTML encodes the string. The same as `escape/1`.

  Output
  iex> Solid.StandardFilter.h("Have you read 'James & the Giant Peach'?")
  "Have you read &#39;James &amp; the Giant Peach&#39;?"
  """
  @spec h(term) :: String.t() | nil
  def h(input), do: escape(input)

  @doc """
  HTML encodes the string without encoding already encoded characters again.

  This mimics the regex based approach of the ruby library.

  Output
  "1 &lt; 2 &amp; 3"

  iex> Solid.StandardFilter.escape_once("1 &lt; 2 &amp; 3")
  "1 &lt; 2 &amp; 3"
  """
  @escape_once_regex ~r{["><']|&(?!([a-zA-Z]+|(#\d+));)}
  @spec escape_once(term) :: String.t()
  def escape_once(input) do
    input
    |> to_str()
    |> String.replace(@escape_once_regex, &Solid.HTML.replacements/1)
  end

  @doc """
  Encodes a string to Base64 format.

  iex> Solid.StandardFilter.base64_encode("apples")
  "YXBwbGVz"
  iex> Solid.StandardFilter.base64_encode(3)
  "Mw=="
  """
  @spec base64_encode(term) :: String.t()
  def base64_encode(input) do
    input
    |> to_str()
    |> Base.encode64()
  end

  @doc """
  Decodes a string in Base64 format.

  iex> Solid.StandardFilter.base64_decode("YXBwbGVz")
  "apples"
  """
  @spec base64_decode(term) :: String.t()
  def base64_decode(nil), do: ""

  def base64_decode(input) do
    input
    |> IO.iodata_to_binary()
    |> Base.decode64!()
  rescue
    ArgumentError ->
      raise %Solid.ArgumentError{message: "invalid base64 provided to base64_decode"}
  end

  @doc """
  Encodes a string to URL-safe Base64 format.

  iex> Solid.StandardFilter.base64_url_safe_encode("apples")
  "YXBwbGVz"

  iex> Solid.StandardFilter.base64_url_safe_encode(3)
  "Mw=="
  """
  @spec base64_url_safe_encode(term) :: String.t()
  def base64_url_safe_encode(input) do
    input
    |> to_str()
    |> Base.url_encode64()
  end

  @doc """
  Decodes a string in URL-safe Base64 format.

  iex> Solid.StandardFilter.base64_url_safe_decode("YXBwbGVz")
  "apples"
  """
  @spec base64_url_safe_decode(iodata()) :: String.t()
  def base64_url_safe_decode(nil), do: ""

  def base64_url_safe_decode(iodata) do
    iodata
    |> IO.iodata_to_binary()
    |> Base.url_decode64!()
  rescue
    ArgumentError ->
      raise %Solid.ArgumentError{message: "invalid base64 provided to base64_url_safe_decode"}
  end

  defp to_integer!(input) when is_integer(input), do: input

  defp to_integer!(input) when is_binary(input) do
    input |> String.trim() |> String.to_integer()
  rescue
    _ -> raise %Solid.ArgumentError{message: "invalid integer"}
  end

  defp to_integer!(_), do: raise(%Solid.ArgumentError{message: "invalid integer"})

  defp to_integer(input) when is_integer(input), do: input
  defp to_integer(input) when is_float(input), do: Kernel.round(input)

  defp to_integer(input) when is_binary(input) do
    case input |> String.trim() |> Integer.parse() do
      {integer, _} -> integer
      _ -> 0
    end
  end

  defp to_integer(_), do: 0

  @zero Decimal.new(0)
  # Decimal exponents beyond which a value is certainly ±0.0 or ±Infinity as a float
  @min_float_exponent -325
  @max_float_exponent 308

  defp to_decimal(input) when is_binary(input) do
    # It must accept "1ABC" being integer 1
    # It must NOT accept "1.0ABC" being float 1.0
    # Surrounding whitespace is ignored
    # That's just how Liquid ruby does
    input = String.trim(input)

    if Regex.match?(~r/\A-?\d+\.\d+\z/, input) do
      case Decimal.parse(input) do
        {decimal, ""} -> decimal
        _ -> @zero
      end
    else
      case Integer.parse(input) do
        {integer, _} -> Decimal.new(integer)
        _ -> @zero
      end
    end
  end

  defp to_decimal(input) when is_integer(input), do: Decimal.new(input)
  defp to_decimal(input) when is_float(input), do: Decimal.from_float(input)
  defp to_decimal(%Decimal{} = input), do: input
  defp to_decimal(_input), do: @zero

  # Decimal.round/3 raises when the result has more digits than the context
  # precision or when places is outside the exponent range. A value with no
  # digits beyond places is already rounded. Otherwise digits are only dropped,
  # so a precision one digit above the coefficient's (for a carry) always fits
  defp round_decimal(value, places, mode \\ :half_up)

  defp round_decimal(%Decimal{coef: coef} = value, _places, _mode) when not is_integer(coef),
    do: value

  defp round_decimal(%Decimal{exp: exp} = value, places, _mode) when exp >= -places, do: value

  defp round_decimal(%Decimal{coef: coef} = value, places, mode) do
    context = Decimal.Context.get()
    precision = max(context.precision, byte_size(Integer.to_string(coef)) + 1)
    context = %{context | precision: precision, emin: :infinity, emax: :infinity}

    Decimal.Context.with(context, fn -> Decimal.round(value, places, mode) end)
  end

  # Infinity and NaN have no float representation on the BEAM
  defp decimal_to_float(%Decimal{coef: coef} = value) when not is_integer(coef), do: value

  # Rounds to the nearest float as IEEE 754 does: results too large for a float
  # overflow to ±Infinity and results too small become subnormal or ±0.0
  defp decimal_to_float(%Decimal{sign: sign, coef: coef, exp: exp}) do
    sign_str = if sign == -1, do: "-", else: ""
    <<first::binary-size(1), rest::binary>> = Integer.to_string(coef)
    exponent = exp + byte_size(rest)

    cond do
      coef == 0 or exponent < @min_float_exponent ->
        :erlang.binary_to_float(sign_str <> "0.0")

      exponent > @max_float_exponent ->
        %Decimal{sign: sign, coef: :inf}

      true ->
        :erlang.binary_to_float("#{sign_str}#{first}.#{rest}0e#{exponent}")
    end
  rescue
    # Rounds beyond the largest float
    ArgumentError -> %Decimal{sign: sign, coef: :inf}
  end

  defp try_decimal_to_integer(value) do
    if Decimal.integer?(value) do
      Decimal.to_integer(value)
    else
      decimal_to_float(value)
    end
  end

  # NaN has no order with any number, itself included
  defp compare_decimals(%Decimal{coef: :NaN}, _decimal), do: :unordered
  defp compare_decimals(_decimal, %Decimal{coef: :NaN}), do: :unordered
  defp compare_decimals(decimal1, decimal2), do: Decimal.compare(decimal1, decimal2)

  defp original_float?(input) when is_float(input), do: true
  defp original_float?(%Decimal{}), do: true

  defp original_float?(input) when is_binary(input),
    do: Regex.match?(~r/\A-?\d+\.\d+\z/, String.trim(input))

  defp original_float?(_), do: false
end
