defmodule Solid.HTML do
  # Vendored in from Plug.HTML
  #
  #
  # Copyright (c) 2013 Plataformatec.

  # Licensed under the Apache License, Version 2.0 (the "License");
  # you may not use this file except in compliance with the License.
  # You may obtain a copy of the License at

  #     http://www.apache.org/licenses/LICENSE-2.0

  # Unless required by applicable law or agreed to in writing, software
  # distributed under the License is distributed on an "AS IS" BASIS,
  # WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
  # See the License for the specific language governing permissions and
  # limitations under the License.
  #

  @moduledoc """
  Conveniences for generating HTML.
  """

  import Bitwise, only: [band: 2, bor: 2, bxor: 2]

  # Check seven bytes without allocating a large integer on the BEAM.
  # Masking with 0x7A maps ", & and ' to 0x22. Masking with 0x7D maps
  # < and > to 0x3C. Each XOR result is below 128 in every byte, so a
  # high bit after subtracting one signals a possible match. False positives
  # (e.g. #) are resolved by the normal byte-by-byte clauses below.
  @ones 0x01_01_01_01_01_01_01
  defguardp escape_free(chunk)
            when band(
                   bor(
                     bxor(band(chunk, @ones * 0x7A), @ones * 0x22) - @ones,
                     bxor(band(chunk, @ones * 0x7D), @ones * 0x3C) - @ones
                   ),
                   @ones * 0x80
                 ) == 0

  @doc ~S"""
  Escapes the given HTML to string.

  iex> Plug.HTML.html_escape("foo")
  "foo"

  iex> Plug.HTML.html_escape("<foo>")
  "&lt;foo&gt;"

  iex> Plug.HTML.html_escape("quotes: \" & \'")
  "quotes: &quot; &amp; &#39;"
  """
  @spec html_escape(String.t()) :: String.t()
  def html_escape(data) when is_binary(data) do
    IO.iodata_to_binary(to_iodata(data, 0, data, []))
  end

  @doc ~S"""
  Escapes the given HTML to iodata.

  iex> Plug.HTML.html_escape_to_iodata("foo")
  "foo"

  iex> Plug.HTML.html_escape_to_iodata("<foo>")
  [[[] | "&lt;"], "foo" | "&gt;"]

  iex> Plug.HTML.html_escape_to_iodata("quotes: \" & \'")
  [[[[], "quotes: " | "&quot;"], " " | "&amp;"], " " | "&#39;"]

  """
  @spec html_escape_to_iodata(String.t()) :: iodata
  def html_escape_to_iodata(data) when is_binary(data) do
    to_iodata(data, 0, data, [])
  end

  escapes = [
    {?<, "&lt;"},
    {?>, "&gt;"},
    {?&, "&amp;"},
    {?", "&quot;"},
    {?', "&#39;"}
  ]

  for {match, insert} <- escapes do
    defp to_iodata(<<unquote(match), rest::binary>>, skip, original, acc) do
      to_iodata(rest, skip + 1, original, [acc | unquote(insert)])
    end
  end

  defp to_iodata(<<a::56, b::56, rest::binary>>, skip, original, acc)
       when escape_free(a) and escape_free(b),
       do: to_iodata(rest, skip, original, acc, 14)

  defp to_iodata(<<chunk::56, rest::binary>>, skip, original, acc)
       when escape_free(chunk),
       do: to_iodata(rest, skip, original, acc, 7)

  defp to_iodata(<<_char, rest::binary>>, skip, original, acc) do
    to_iodata(rest, skip, original, acc, 1)
  end

  defp to_iodata(<<>>, _skip, _original, acc) do
    acc
  end

  for {match, insert} <- escapes do
    defp to_iodata(<<unquote(match), rest::binary>>, skip, original, acc, len) do
      part = binary_part(original, skip, len)
      to_iodata(rest, skip + len + 1, original, [acc, part | unquote(insert)])
    end
  end

  defp to_iodata(<<a::56, b::56, rest::binary>>, skip, original, acc, len)
       when escape_free(a) and escape_free(b),
       do: to_iodata(rest, skip, original, acc, len + 14)

  defp to_iodata(<<chunk::56, rest::binary>>, skip, original, acc, len)
       when escape_free(chunk),
       do: to_iodata(rest, skip, original, acc, len + 7)

  defp to_iodata(<<_char, rest::binary>>, skip, original, acc, len) do
    to_iodata(rest, skip, original, acc, len + 1)
  end

  defp to_iodata(<<>>, 0, original, _acc, _len) do
    original
  end

  defp to_iodata(<<>>, skip, original, acc, len) do
    [acc | binary_part(original, skip, len)]
  end

  # Addition
  for {match, insert} <- escapes do
    def replacements(<<unquote(match)>>), do: unquote(insert)
  end
end
