defmodule Solid.DateFormat do
  @moduledoc false

  @fields [year: "%Y", month: "%m", day: "%d", hour: "%H", minute: "%M", second: "%S"]
  defp two_digits(n), do: <<?0 + div(n, 10), ?0 + rem(n, 10)>>

  # A single numeric field needs no formatter options or directive parsing.
  def strftime(%{year: year}, "%Y") when year in 1000..9999, do: Integer.to_string(year)

  for {field, format} <- tl(@fields) do
    def strftime(%{unquote(field) => n}, unquote(format)) when n in 0..99, do: two_digits(n)
  end

  def strftime(date, format) do
    Calendar.strftime(date, format)
  end

  # Ordinary strftime directives have neither a width nor a Liquid
  # extension. Skip both regular expressions for those formats. Route
  # every flag, digit and unknown directive through the full checks.
  def calendar_format?(<<"%", c, rest::binary>>) when c in ~c"%aAbBcdDeFhHIjmMpPrRsStuUwWxXyYzZ",
    do: calendar_format?(rest)

  def calendar_format?(<<"%", _::binary>>), do: false
  def calendar_format?(<<_, rest::binary>>), do: calendar_format?(rest)
  def calendar_format?(<<>>), do: true

  # `Calendar.strftime/2` pads a directive such as `%10d` to whatever width it is given, one
  # character at a time, so a huge width takes seconds and gigabytes. A width has no leading
  # zero (`0` is a flag), so more than 4 digits is always too large. `%%` is a literal `%`, so
  # digits after it are text.
  @date_max_width 1000

  def width_too_large?(format) do
    ~r/%%|%[-_0^#]*(\d+)/
    |> Regex.scan(format, capture: :all_but_first)
    |> Enum.any?(fn
      [width] -> byte_size(width) > 4 or String.to_integer(width) > @date_max_width
      [] -> false
    end)
  end
end
