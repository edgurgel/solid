defmodule Solid.StringHelper do
  @moduledoc false

  import Bitwise, only: [band: 2, bor: 2, bxor: 2, bsr: 2]

  # The VM gives `a <> b` a growable buffer of at least 256 bytes. Only a long text
  # needs it, for a loop that goes on extending it. Build other results directly.
  def concat("", b) when is_binary(b), do: b
  def concat(a, "") when is_binary(a), do: a

  def concat(a, b) when byte_size(a) <= 64 do
    size = byte_size(a)
    <<a::binary-size(size), b::binary>>
  end

  def concat(a, b), do: a <> b

  def grapheme_length(string) do
    if ascii?(string), do: byte_size(string), else: String.length(string)
  end

  def slice(string, _offset, 0) when is_binary(string), do: ""

  def slice(string, offset, length) do
    size = byte_size(string)
    # Check one byte past the slice. A combining mark after the last ASCII
    # character would otherwise be cut off. Negative offsets count from the end.
    prefix =
      if offset >= 0 and offset + length < size,
        do: binary_part(string, 0, offset + length + 1),
        else: string

    if ascii?(prefix) do
      start = if offset < 0, do: max(0, size + offset), else: min(size, offset)
      binary_part(string, start, min(length, size - start))
    else
      String.slice(string, offset, length)
    end
  end

  @high_bits 0x80_80_80_80_80_80_80
  @ones 0x01_01_01_01_01_01_01

  def upcase(value) do
    ascii_case(value, (128 - ?a) * @ones, (127 - ?z) * @ones) || String.upcase(value)
  end

  def downcase(value) do
    ascii_case(value, (128 - ?A) * @ones, (127 - ?Z) * @ones) || String.downcase(value)
  end

  # Adding (128 - low) sets each high bit at the first letter. Adding
  # (127 - high) does the same just after the last letter. The XOR marks
  # only letters in that range. No byte carries into its neighbour on ASCII.
  @compile {:inline, toggle: 3}
  defp toggle(word, start, stop) do
    letters = band(bxor(word + start, word + stop), @high_bits)
    bxor(word, bsr(letters, 2))
  end

  defp ascii_case(value, start, stop) when byte_size(value) > 21,
    do: ascii_case(value, start, stop, <<>>)

  # Build short results directly without allocating a growable buffer.
  defp ascii_case(value, start, stop) when is_binary(value) and byte_size(value) <= 7 do
    bits = bit_size(value)
    <<word::size(^bits)>> = value
    if band(word, @high_bits) == 0, do: <<toggle(word, start, stop)::size(bits)>>
  end

  defp ascii_case(value, start, stop) when is_binary(value) and byte_size(value) <= 14 do
    bits = bit_size(value) - 56
    <<a::56, b::size(^bits)>> = value

    if band(bor(a, b), @high_bits) == 0,
      do: <<toggle(a, start, stop)::56, toggle(b, start, stop)::size(bits)>>
  end

  defp ascii_case(value, start, stop) when is_binary(value) and byte_size(value) <= 21 do
    bits = bit_size(value) - 112
    <<a::56, b::56, c::size(^bits)>> = value

    if band(bor(bor(a, b), c), @high_bits) == 0,
      do:
        <<toggle(a, start, stop)::56, toggle(b, start, stop)::56,
          toggle(c, start, stop)::size(bits)>>
  end

  defp ascii_case(_, _, _), do: nil

  defp ascii_case(<<a::56, b::56, rest::binary>>, start, stop, acc)
       when band(bor(a, b), @high_bits) == 0 do
    ascii_case(
      rest,
      start,
      stop,
      <<acc::binary, toggle(a, start, stop)::56, toggle(b, start, stop)::56>>
    )
  end

  defp ascii_case(<<word::56, rest::binary>>, start, stop, acc) when band(word, @high_bits) == 0,
    do: ascii_case(rest, start, stop, <<acc::binary, toggle(word, start, stop)::56>>)

  defp ascii_case(<<>>, _, _, acc), do: acc

  # A fixed-width match keeps the last partial word in a register.
  for bits <- [8, 16, 24, 32, 40, 48] do
    defp ascii_case(<<word::size(unquote(bits))>>, start, stop, acc)
         when band(word, @high_bits) == 0,
         do: <<acc::binary, toggle(word, start, stop)::size(unquote(bits))>>
  end

  defp ascii_case(_, _, _, _), do: nil

  def capitalize(<<head, tail::binary>> = string) when head < 128 do
    if lowercase_ascii?(tail) do
      if head in ?a..?z, do: <<head - 32, tail::binary>>, else: string
    else
      String.capitalize(string)
    end
  end

  def capitalize(string), do: String.capitalize(string)

  @spaces 0x20_20_20_20_20_20_20

  # Use the same letter mask as ascii_case. A set high bit marks a
  # non-ASCII byte or an uppercase letter. Leading zeroes in a short
  # final word match neither.
  defguardp lowercase_word(word)
            when band(
                   bor(word, bxor(word + (128 - ?A) * @ones, word + (127 - ?Z) * @ones)),
                   @high_bits
                 ) == 0

  defp lowercase_ascii?(<<word::56, rest::binary>>),
    do: lowercase_word(word) and lowercase_ascii?(rest)

  defp lowercase_ascii?(<<>>), do: true

  for bits <- [8, 16, 24, 32, 40, 48] do
    defp lowercase_ascii?(<<word::size(unquote(bits))>>), do: lowercase_word(word)
  end

  # Check seven bytes at a time (a small integer on the BEAM). The high bits
  # detect non-ASCII bytes, and subtracting a space sets a high bit for any
  # control byte. Check controls individually because CRLF is one grapheme.
  defguardp printable_pair(a, b)
            when band(bor(bor(a, a - @spaces), bor(b, b - @spaces)), @high_bits) == 0

  defp ascii?(<<a::56, b::56, c::56, d::56, rest::binary>>)
       when printable_pair(a, b) and printable_pair(c, d), do: ascii?(rest)

  defp ascii?(<<a::56, b::56, rest::binary>>) when printable_pair(a, b), do: ascii?(rest)

  defp ascii?(<<chunk::56, rest::binary>>)
       when band(bor(chunk, chunk - @spaces), @high_bits) == 0,
       do: ascii?(rest)

  for bits <- [8, 16, 24, 32, 40, 48] do
    low = band(@spaces, Integer.pow(2, bits) - 1)

    defp ascii?(<<chunk::size(unquote(bits))>>)
         when band(bor(chunk, chunk - unquote(low)), @high_bits) == 0, do: true
  end

  defp ascii?(<<c, rest::binary>>) when c < 128 and c != ?\r, do: ascii?(rest)
  defp ascii?(<<>>), do: true
  defp ascii?(_), do: false
end
