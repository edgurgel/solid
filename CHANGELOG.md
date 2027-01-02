# Unreleased

## Enhancements

* Add the `h` filter, the same as `escape`
* Nesting is limited to 100 levels, so a template can't nest without end (#50):
  * Parsing: more than 100 blocks nested inside each other (`if`, `for`, `case`, `capture`, ...,
    and custom tags that use `Solid.Parser.parse_until/3`) is the parser error "Nesting too deep".
    Nothing after it is parsed. A `comment` can't open past 100 levels either, but the comments
    nested inside it are not counted. The error is never returned to the tag that is parsing,
    built-in or custom, so no tag can catch or reword it: parsing stops wherever it happens
  * Rendering: a partial that renders itself, or partials and `for`/`tablerow` loops nested more
    than 100 levels, writes `Liquid error (line 1): Nesting too deep` where it stops, and the rest
    of the template still renders. The error is a `Solid.StackLevelError` in the list of errors
    `Solid.render/3` returns
* `Solid.Context` has two new fields used for this: `partial_depth` and `scope_depth`
* Rendering with a `custom_filters` module is faster. A standard filter that the module doesn't
  define no longer raises and rescues an `UndefinedFunctionError` on every call. On the benchmark
  fixtures that set one, renders are 1.3× to 1.6× faster
* `sum` on a range with no property adds the integers with a formula instead of building a list.

## Bug fixes

* `contains` on a range checks the number on the right against the range, as in Liquid.
  `{% assign r = (1..3) %}{% if r contains 2 %}` used to be false for every value. An integer
  is contained when the range steps through it, and a float or decimal when it is between the
  bounds, so `r contains 2.5` is true. Strings and other values are never contained
* `escape` keeps `nil` as `nil`, as in Liquid. `{% assign x = nil | escape %}{% if x %}` used
  to be true, because `escape` returned an empty string
* `if` and `unless` report the right error when the end tag is missing. An extra `else` no
  longer gives "Expected 'endif'. Got: Expected endif", and an unclosed `if` inside an `unless`
  is no longer reported as a missing `endunless`
* `date` reads a string of digits as a Unix timestamp whatever its length, as in Liquid. Shorter
  strings used to be read as a spreadsheet date (`"45000"`) or a date without separators
  (`"20201231"`), or were returned as they are (`"946684800"`). A timestamp past the year 9999 is
  returned as it is
* The message of a `Solid.FileSystem.Error` is its reason. It used to be
  `got %Solid.FileSystem.Error{...} while retrieving Exception.message/1 ... (expected a string)`,
  in the list of errors `Solid.render/3` returns and in the message `Solid.render!/3` raises. A
  reason that is not a string is inspected

# 1.5.4 (2026-12-25)

## Enhancements

* The lexer no longer needs Unicode tables to report an unexpected character. The message quotes
  the character's first codepoint, so a character made of several codepoints, such as `@`
  followed by a combining accent or an emoji family, is quoted only up to its first codepoint.
  Other characters, and bytes that are not valid UTF-8, are quoted as before

## Bug fixes

* `url_decode` is an error when the decoded text is not valid UTF-8, as in Liquid.
  `{{ "%FF" | url_decode }}` used to output the raw byte, and now renders
  `Liquid error (line N): invalid byte sequence in UTF-8`
* A custom filter that raises `ArgumentError` is an error, as in Liquid. It renders
  `Liquid error (line N): ` and the exception's message. It used to be read as a filter that does
  not exist: the input was output unchanged, so an escaping filter that raised output its input
  unescaped, and `strict_filters: true` reported an undefined filter. A custom filter with the
  name of a standard one no longer falls back to the standard one when it raises
* `strip_html` no longer takes quadratic time on tags, comments, `<script>` or `<style>` that are
  never closed. 40 KB of `<` took seconds and now takes less than a millisecond. The output is the
  same
* `date` supports `%k` and `%l` (the hour padded with a space), `%L` and `%N` (the fraction of the
  second), and `%V`, `%G` and `%g` (the ISO 8601 week and its year). A format with any of them used
  to render nothing
* After a string literal that spans lines, the lexer reported columns counted on from the line the
  string started on. Columns now restart at 1 after each newline inside the string, so tokens and
  errors after it point at the right place. For `{{ "a` and `b" | | }}` on two lines, "Filter
  expected" was reported at line 2, column 9 and is now reported at line 2, column 4
* A `liquid` tag closed by `-%}` right after a tag name, such as `{% liquid if a` / `endif-%}`
  on two lines, no longer returns a parse error. The `-` was read as part of the name (`endif-`)
* An `elsif` with nothing between it and the next `else`, `endif` or `endunless` is no longer
  ignored. `{% if false %}a{% elsif true %}{% else %}c{% endif %}` used to render `c` and now renders
  nothing, as in Liquid. An invalid condition there, such as `{% elsif %}{% endif %}`, is now a
  parse error
* Errors found in the condition of an `if`, `unless` or `elsif` are kept when its branch is not
  rendered. With `strict_variables: true`, `{% if missing %}a{% endif %}` used to report nothing and
  now reports `missing` as undefined, as in Liquid. The same goes for `strict_filters: true` when
  `filters_in_conditional_tags` is on
* `cycle` accepts a comma after its last value, as in Liquid. `{% cycle "odd", "even", %}` used to
  be a parse error

# 1.5.3 (2026-12-18)

## Bug fixes

* `escape_once`, `newline_to_br`, `strip_html`, `strip_newlines`, `url_decode` and `url_encode`
  accept numbers and `nil`, and `remove_last` and `replace_last` accept an argument longer than
  the input. With `strict_filters: true` they used to fail with an undefined filter error, as in
  `{{ 5 | url_encode }}` or `{{ "a" | remove_last: "rain" }}`
* `escape_once`, `newline_to_br`, `strip_html`, `strip_newlines`, `url_decode` and `url_encode`
  render a list as an array, like the other string filters. `{{ list | strip_html }}` with
  `["a", "b"]` is now `["a", "b"]` and not `ab`
* String filters no longer raise `Protocol.UndefinedError` on a tuple, pid, reference or function
* `for` and `tablerow` over a range no longer build a list of every item in the range. A huge
  range, such as `{% for i in (1..1000000000000) %}{{ i }}{% break %}{% endfor %}`, renders
  right away instead of running out of memory before the first iteration. `offset`, `limit`,
  `reversed`, `forloop` and `tablerowloop` work out their values from the range's bounds
* A float literal too large for a float, such as `{{ 999…9.0 }}` with 400 digits, no longer
  raises `ArgumentError` while parsing. It renders `Infinity` (or `-Infinity`), as in Liquid
  Ruby. The limit is 2^1024 − 2^970, about 1.7976931348623158e308. A literal at or above it
  becomes `Infinity`. A smaller literal rounds to the largest float
* `tablerow` with a list, map or boolean as `offset` or `cols`, such as
  `{% tablerow i in (1..3) cols: v %}` with `v` = `[2]`, renders
  `Liquid error (line N): invalid integer`, as it already did for `limit`. It used to ignore the
  value. `offset`, `limit` and `cols` read `nil` and text without leading digits (`"abc"`) as 0,
  text up to its first non-digit (`"2abc"` is 2), and truncate floats. A `nil` or `"abc"`
  `limit` used to render `invalid integer`. `cols` is now read for an empty collection too
* `times`, `plus`, `minus` and `modulo` no longer raise `Decimal.Error` when Infinity meets a
  value it can't be combined with, such as `{{ inf | times: 0 }}`, `{{ inf | minus: inf }}` or
  `{{ inf | modulo: inf }}`. These render `NaN`, as in Liquid. `modulo` also gives `NaN` for
  Infinity over a number (`{{ inf | modulo: 2 }}` rendered `0.0`), and returns a number over
  ±Infinity unchanged (`{{ -2 | modulo: inf }}` rendered `Infinity` and now renders `-2.0`)
* Comparing NaN, such as `{% if nan > 1 %}`, `{% if nan == nan %}` or `{{ nan | at_least: 1 }}`,
  no longer raises `Decimal.Error`. NaN has no order and equals nothing, itself included: `==`,
  `<`, `<=`, `>` and `>=` are false, and `!=` and `<>` are true. With NaN on either side,
  `at_least` and `at_most` return the input unchanged, so `{{ nan | at_least: 1 }}` renders `NaN`
  and `{{ 1 | at_least: nan }}` renders `1`
* `case` compares decimals by value, as `==` does. `{% case nan %}{% when nan %}` no longer
  matches, and a decimal `1.50` now matches `{% when 1.5 %}`
* An unnamed `cycle` with a range, such as `{% cycle (1..2), 1 %}`, no longer raises
  `FunctionClauseError`. The range renders as text (`1..2`). Tags with the same range share
  their state, even when its bounds are variables: with `a` = 1 and `b` = 3, two
  `{% cycle (a..b), 1 %}` tags render `1..3` and then `1`, as in Liquid
* `tablerow` no longer raises `UnicodeConversionError` when a cell holds bytes that are not
  valid UTF-8, such as `{% tablerow i in (1..1) %}{{ "/w==" | base64_decode }}{% endtablerow %}`.
  The bytes are kept as they are, as in `for` and in Liquid.
* `==`, `!=` and `<>` compare a hash by value, as in Liquid. They were always false, so
  `{% if h == h %}` and `{% if h != 1 %}` were both false. `contains` also finds a hash in a
  list (`{% if list contains h %}`). `<`, `<=`, `>` and `>=` with a hash are still false
* `assign` leaves the variable as it was when a filter fails, as in Liquid. It used to store the
  error message: `{% assign x = 5 %}{% assign x = 1 | modulo: 0 %}{{ x }}` rendered
  `Liquid error (line 1): divided by 0`, and now renders `5`. The error is still collected
* `truncate`, `truncatewords` and `slice` accept an integer argument with whitespace around it.
* `slice` with a negative start before the beginning returns nothing instead of
  starting at the first character or item. `{{ 'abc' | slice: -4, 2 }}` rendered `ab`, and now
  renders nothing
* `truncate` on `nil` returns `nil` whatever its arguments are.
  `{{ nil | truncate: -4 }}` rendered `...`, and `{{ nil | truncate: 'a' }}` rendered
  `Liquid error (line N): invalid integer`. Both now render nothing
* `<`, `<=`, `>` and `>=` only order two numbers or two strings. Any other pair, such as
  `{% if true > 1 %}`, `{% if 'a' > nil %}`, `{% if nil <= nil %}` or `{% if list >= list %}`, is
  false. These used to be true or false depending on the types of the values. A string against a
  float, such as `{% if '1.5' < 0.1 %}`, renders
  `Liquid error (line N): comparison of String with 0.1 failed`, as it already did for an integer
* `<`, `<=`, `>` and `>=` compare two `Date`, `DateTime`, `NaiveDateTime` or `Time` values of the same type by time.
* Unnamed `cycle` tags no longer share their state when their values only print the same, such as
  `nil` and `''`, or `1` and `'1'`. `{% cycle 1, 'a' %}{% cycle '1', 'a' %}` rendered `1a`, and
  now renders `11`

# 1.5.2 (2026-12-13)

## Bug fixes

* A large width in a `date` format, such as `{{ 0 | date: "%99999999Y" }}`, no longer takes
  seconds of CPU and gigabytes of memory to render. A width above 1000 renders
  `Liquid error (line N): internal`
* `contains` with a string on the left and a range or a list holding `nil` on the right, such
  as `{% if 'a1..2' contains (1..2) %}`, no longer raises while rendering. The right side is read
  as text first, so a range reads as `1..2`, a list as `[1, 2]` and a hash as `{"a"=>1}`: the
  example is true, and a hash on the right is now looked for in the string instead of always
  being false. A list is no longer read as its characters joined, so `'ab' contains list` with
  `["a", "b"]` is false
* A range output in its text form, such as `{{ (3..1) | base64_encode }}`, reads `3..1`
  instead of `3..1//1`
* `base64_encode` and `base64_url_safe_encode` on a hash or a range, such as
  `{{ (1..3) | base64_encode }}`, no longer raise while rendering. The value is encoded in the
  same text form it renders as, such as `{"a"=>1}` or `1..3`
* `sort_natural` on a hash no longer raises while rendering. Like `sort`, it treats any value
  that is not an array as an array of one item, so `{{ hash | sort_natural }}` renders the hash
* An error on the right side of `or`, such as `{% if false or 1 > 'a' %}`, no longer raises
  while rendering. It renders `Liquid error (line N): comparison of Integer with String failed`.
  `and` and `or` now stop once the result is known: the right side of `or` is only evaluated
  when the left side is false, and the right side of `and` only when the left side is true. So
  `{% if true or 1 > 'a' %}` is true and `{% if false and 1 > 'a' %}` is false, without an error,
  and with `strict_variables` an undefined variable on a side that is skipped is not reported
* `increment` or `decrement` on a value that is not a number, such as a list, a string or
  `true`, no longer raises while rendering. It renders `Liquid error (line N): internal` and
  leaves the value as it is. A float still counts up or down from its value
* `tablerow` with a `cols` of 0 or less, such as `cols: 0` or `cols: -1`, no longer raises while
  rendering. Every cell goes in one row, and `tablerowloop.col_last` is never `true`
* A list, map or tuple as a `for` or `tablerow` `limit`, `offset` or `cols`, or as a range bound,
  no longer raises while rendering. It is treated like any other value that is not an integer:
  `for`'s `limit` and `offset` render `invalid integer`, and a range bound counts as 0. A list
  of numbers is no longer read as text either, so `limit: [50]` is an error instead of taking 2
  items (#235)
* A `render` tag without a quoted template name, such as `{% render x %}` or `{% render %}`,
  returns a parse error instead of raising (#233)
* An inline comment that reaches the end of the template without `%}`, such as `{%#`, returns
  a parse error instead of raising. Inside a `liquid` tag, a comment on the last line, such as
  `{% liquid # comment %}`, ends at the `%}` that closes the tag instead of raising (#231)
* An unfinished tag inside a `liquid` tag, such as `{% liquid for`, returns a parse error instead
  of raising (#232)
* A `liquid` tag that is never closed, such as `{% liquid echo 1` followed by a newline, returns
  a parse error instead of parsing
* `true`, `false`, `nil`, `empty` or `blank` as the loop variable of `for` or `tablerow`, such as
  `{% for true in list %}`, no longer raises while rendering: the loop binds that name. The loop
  variable must be a plain name, so `{% for a.b in list %}` and `{% for [a] in list %}` return a
  parse error instead of parsing (#234)
* `true`, `false` or `nil` in brackets, such as `{% if [nil] %}` or `{{ hash[true] }}`, returns
  the value at that key instead of raising while parsing. `empty` and `blank` in brackets read the
  key `""` (#234)
* `default` with a second positional argument, such as `{{ x | default: "a", "b" }}`, ignores
  that argument instead of raising while rendering. Only the named `allow_false` option is
  read (#242)
* A `comment` inside a `liquid` tag that reaches the end of the template, such as
  `{% liquid comment` followed by a newline, returns a parse error instead of raising (#241)
* Math filters no longer raise when a float result is beyond the float range. Too large a result
  renders `Infinity` or `-Infinity`, such as `{{ x | times: 2 }}` with `x` = `1.0e308`. Too small
  a result keeps its value, such as `3.85e-322`, or renders `0.0`. A negative zero result renders
  `-0.0` instead of `0.0`, such as `{{ -0.5 | times: 0 }}` (#243)
* Looking up a key on `true` or `false` past the first key or by index, such as `{{ x.a.b }}` or
  `{{ x[0] }}`, renders nothing instead of raising. So does looking up a string with a key that is
  not a string or an integer, such as `{{ str[x] }}` with `x` = `true`, a float or a list (#247)
* A key-value pair of a hash, from `{{ hash.first }}` or from looping over a hash with `for` or
  `tablerow`, is a two-item list `[key, value]`. String filters on it no longer raise, so
  `{{ hash.first | upcase }}` renders `["A", 1]`. `size` and `last` on a pair return `2` and the
  value instead of `0` and nothing
* `first` on an empty hash renders nothing instead of `{}`, and `first` on a struct such as a date
  renders nothing instead of raising
* `map` with a named argument, such as `{{ list | map: k: 1 }}`, no longer raises while rendering.
  The argument is a hash, so on a list of numbers or strings it renders
  `cannot select the property '{"k"=>1}'`, and on hashes it maps to nothing
* `map` reads each item like `where` and `uniq` do. Strings give the property when they contain it
  or the character at an index, so `{{ "abc" | map: "a" }}` renders `a` instead of nothing.
  `nil`, a boolean or a float renders nothing instead of `cannot select the property`, and a
  single hash maps to a one-item array, so `{{ hash | map: "a" | size }}` is `1`
* `compact` with a property, such as `{{ x | compact: "k" }}`, no longer raises while rendering
  when the input is not a list or holds items that are not hashes. Items are read like `where`
  reads them: a string is kept when it contains the property, a list of numbers renders
  `cannot select the property 'k'`, and `nil`, a boolean or a float makes the result nothing.
  A single hash counts as a one-item array, and `nil` as an empty one
* `compact` flattens nested arrays like other array filters do, so
  `{{ nested | compact | size }}` counts the inner items

# 1.5.1 (2026-12-06)

## Bug fixes

* Decimals (`Decimal` structs) passed to string filters such as `append`, `upcase` or `split`
  render as numbers instead of `Decimal.new("1995")` (#181)
* Decimals render in fixed-point notation, without trailing zeros and with at least one digit
  after the point, both in `{{ decimal }}` and in string filters: `Decimal.new("1995")` renders
  `1995.0`, `Decimal.new("1.50")` renders `1.5` and `Decimal.new("1E+20")` renders
  `100000000000000000000.0`. Inside a hash or list passed to a string filter, a decimal renders
  as `0.1995e4` (#181)
* Decimals compare by value with numbers and other decimals, so `{% if price == 19.9 %}` and
  `{% if price < 100 %}` work. Before, `==` with a number was always `false` and a decimal was
  always greater than any number. `<`, `<=`, `>` and `>=` between a decimal and `nil` are
  `false`, and between a decimal and a string are an error (#181)
* `round` on a decimal rounds it instead of returning `0`. It returns an integer when the
  precision is `0` or less, and a float otherwise (#181)
* `split` keeps empty strings at the start and in the middle of the result, and drops only the
  ones at the end: `"a,,b" | split: ","` returns `["a", "", "b"]` instead of `["a", "b"]`, and
  `",a" | split: ","` returns `["", "a"]`

# 1.5.0 (2026-12-02)

## Enhancements

* New filters `has`, `reject`, `find` and `find_index` (#220). Like `where`, they take a property
  name and an optional value. Without a value they test whether the property is truthy:
  * `has` returns `true` when at least one item matches
  * `reject` returns the items that don't match
  * `find` returns the first item that matches, and `find_index` its index. Both return `nil` when
    nothing matches
* `sort`, `sort_natural` and `uniq` accept a property: `{{ products | sort: "price" }}` (#220).
  Items without the property sort last, and `uniq: "key"` keeps the first item for each value
* New `{% ifchanged %}` tag: writes its body only when the output differs from the previous
  `ifchanged` output in the template. A partial loaded with `render` starts fresh (#218)
* A `liquid` line inside `{% liquid %}` now works, and `liquid liquid echo 'a'` nests. A tag opened
  on such a line must end on the same line (#222). Before, it was the error "Unexpected tag
  'liquid'"
* New `{% doc %}` tag to document a template, usually a partial's parameters (#224). It renders
  nothing, and its body isn't parsed. The body is kept as written in `Solid.Tags.DocTag`'s `text`,
  so tools can read it from the parse tree. Arguments on `doc` or `enddoc`, a nested `doc`
  and a `doc` inside `{% liquid %}` are parse errors

## Bug fixes

* Hashes render as `{"a"=>1, "b"=>[nil, "x"]}` instead of `%{"a" => 1, "b" => [nil, "x"]}`, both
  in `{{ hash }}` and when passed to string filters such as `append`. Lists passed to string
  filters use the same format: `[{}, "x"]` instead of `[%{}, "x"]` (#218)
* Floats use scientific notation when their exponent is below -4 or at least 15, everywhere they
  are turned into text: `{{ 0.00001 }}` renders `1.0e-05` and `{{ 1.0e15 }}` renders `1.0e+15`.
  String filters such as `append` now follow the same rule (#218)
* `for` and `tablerow` no longer loop once over a value that can't be iterated, such as a number,
  `true` or a struct. `for` renders its `else` body instead (#218)
* A negative `offset` in `for` and `tablerow` now counts as `0`, and a negative `limit` loops zero
  times. Previously both counted back from the end of the collection (#218)
* `contains` now checks a hash's keys, so `{% if hash contains "a" %}` is `true` when `hash` has
  the key `"a"`. `contains` with `false` on either side is always `false` (#218)
* `split: " "` now splits on any run of whitespace, including tabs and newlines, not only on
  spaces (#218)
* `where: "key"`, without a value, keeps only the items whose `key` is truthy. Previously it kept
  every item that had the key, even when its value was `false` or `nil` (#218)
* `sort_natural` puts `nil` values last, and no longer raises on lists that contain hashes (#218)
* `for` and `tablerow` loops over strings (#218):
  * An empty string loops zero times instead of once
  * A non-empty string loops once, as a whole, and ignores `offset` and `limit`
* `tablerow` fixes (#218):
  * Loops over a hash's key/value pairs, like `for`, instead of rendering the hash as one cell
  * `nil` and `false` render nothing, and an empty collection renders an empty row
    (`<tr class="row1">\n</tr>\n`)
  * `tablerowloop.length` counts the items left after `offset` and `limit`, not the whole
    collection
* `offset: continue` resumes right after the last item the previous loop iterated (#218)
* `{% comment %}` blocks (#218):
  * A nested `{% comment %}` is balanced: the outer comment ends at the `{% endcomment %}` that
    matches it, not the first one found
  * A `{% raw %}` inside a comment is honoured, so an `{% endcomment %}` inside it doesn't end the
    comment
  * Other tags inside a comment are skipped as a whole, so `{% endcommentx %}` or an
    `{% endcomment %}` inside an unclosed tag no longer ends the comment
* Whitespace in blank `if`, `unless`, `case` and `for` blocks (#218):
  * It is stripped from every branch, or from none: a blank branch keeps its whitespace when
    another branch, including `else`, has output. Text between `{% case %}` and the first `when`
    counts too
  * Nested blocks are now taken into account, so an `if` that only holds a blank `if` is blank too
  * `tablerow` never strips whitespace from its body, as every cell renders inside its own `<td>`
  * A `{% raw %}` block that holds whitespace is no longer blank, so its whitespace is kept
* `where` fixes (#220):
  * A list that holds `nil`, a boolean or a float now returns `nil` instead of skipping those items
  * On a list of strings, a string has the property `"oo"` when it contains `"oo"`, so
    `["zoo", "bar"] | where: "oo"` returns `["zoo"]`. Before, it returned `[]`, and raised when
    given a value
* `sort` puts `nil` values last, and raises "cannot sort values of incompatible types" on a list
  that mixes types, such as `[1, "a"]` (#220)
* `{% assign %}` without `=` after the target, such as `{% assign a %}`, is now the parse error
  "Expected '='" instead of a crash (#221)
* A block opened in a `{% liquid %}` tag must close in that same tag. Before, a later
  `{% liquid %}` tag could close it: `{% liquid if true %}x{% liquid endif %}` is now the parse
  error "Expected 'endif'" (#222)
* The target of `{% assign %}` must be a variable name (#225):
  * A literal target, such as `123`, `'foo'`, `true` or `nil`, is now the parse error "Expected a
    variable name". Before, `{% assign 123 = 'x' %}` assigned the variable `"123"`
  * A name ending in `?`, such as `foo?` or `foo.bar?`, is now the parse error "Invalid variable
    name 'foo?'"
* `blank` and `empty` fixes (#226):
  * Outside a comparison they are `""`: `{% assign e = empty %}` stores `""`, and
    `{% case empty %}` compares `""`
  * `when blank` and `when empty` now check the `case` value like `== blank` and `== empty`, so
    `{% case '' %}{% when empty %}` matches. Before, they never matched
  * `blank` and `empty` are never equal to each other or to themselves: `empty == empty` is
    `false` and `blank != blank` is `true`
  * `<`, `<=`, `>` and `>=` with `blank` or `empty` on either side are always `false`.
    Before, `{% if empty >= 1 %}` was `true`
  * `'abc' contains blank` is `true`, and `{% cycle empty, 'a' %}` works. Both used to raise
* `{% render 'x' for items %}` no longer exposes the render loop as `forloop.parentloop` to a
  `for` loop inside the partial. A variable named `forloop` in the partial now hides the render
  loop's `forloop`, for example when the partial is itself named `forloop`

# 1.4.0 (2026-11-15)

## Enhancements

* Looking up a key on a struct that does not implement `Solid.Matcher` (e.g. `{{ user.email }}`
  where `user` is a plain struct) now reports `Solid.MatcherNotImplementedError` when
  `strict_variables: true`, instead of `Solid.UndefinedVariableError`. This also applies to
  built-in structs such as `Date` or `Decimal`. Non-strict rendering is unchanged (renders `nil`)

## Bug fixes

* Only ASCII whitespace counts as `blank`, matching Ruby Liquid's `/\A\s*\z/` check.
  Unicode whitespace such as `U+00A0` (non-breaking space) or `U+3000` (ideographic
  space) is no longer stripped from blank tag bodies, and no longer compares equal to
  the `blank` literal
* Inside `{% liquid %}`, `endcomment` now only ends a `comment` at the start of a line,
  matching Ruby Liquid. Previously `endcomment` anywhere in the comment ended it, and a
  line such as `endcommentx`, or an `endcomment` without the closing `%}`, raised
  `MatchError` instead of returning a parse error
* Variables named `size` or `first` now read their own value, matching Ruby Liquid.
  Previously `{% assign size = "big" %}{{ size }}` rendered `0` (the size of Solid's
  internal loop scope), an undefined `{{ first }}` rendered the first render variable,
  and `{{ first }}` inside a `for` loop raised `Protocol.UndefinedError`. `hash.size`
  and `hash.first` are unchanged (#215)
* A custom `matcher_module` is no longer asked about a name missing from the `for` loop
  or `assign`ed variables, so `size` and `first` read their own value there too. It is
  still asked about every name in the render data. A matcher that hands the whole render
  data to `Solid.Matcher` still reads an undefined `size`/`first` as the render data's
  size or first entry, in `{{ size }}` and as the starting value of `{% increment size %}`
  or `{% decrement size %}`: see the README for a matcher that avoids it (#215)

## Performance

* Optimise lexing further: tag names, identifiers, numbers and strings are now sliced
  out of the input with `binary_part/3` instead of accumulating and reversing a byte
  buffer for every token
* Check `blank` without allocating a trimmed copy of the string
* Parse `comment` and `raw` tag bodies without copying the parser context on every
  byte, and slice the `raw` body out of the input instead of building it byte by byte

# 1.3.4 (2026-09-13)

## Bug fixes

* Fix `!=`/`<>` comparisons against `blank` and `empty`, which were always `true` for
  strings, lists and `nil`. They are now the exact negation of the `==` comparison
* Treat whitespace-only strings and `false` as `blank`, matching Ruby Liquid

## Performance

* Optimise parsing and lexing by matching on raw bytes instead of extracting and comparing single-character sub-binaries
* Optimise argument scope resolution

# 1.3.3

## Features

* Add `squish` filter

## Bug fixes

* Fix custom filters being silently skipped when their module has not been loaded yet

## Security

* Fix denial-of-service where `for`/`tablerow` loops over a range literal (e.g. `(1..1000000000)`) eagerly materialized the whole range into a list before applying `limit`/`offset`, allowing a short attacker-controlled template to exhaust memory. Ranges are now kept lazy so `limit`/`offset` are applied in constant time.

# 1.3.2 (2026-06-14)

## Bug fixes

* Fix `empty` and `blank` comparison cases

# 1.3.1 (2026-06-10)

## Bug fixes

* Update `decimal`

# 1.3.0 (2026-04-25)

## Features

* Add support to `filters_in_conditional_tags` option during parsing to account for a feature that Solid pre-1.0.0 supported that diverged from Liquid. It enables teampltes like:

```liquid
{% if items | size > 0 %}...{% endif %}
{% if name | upcase == "JOHN" %}...{% endif %}
{% unless items | size > 0 %}...{% endunless %}
```

# 1.2.4 (2026-04-18)

## Bug fixes

* Fix identifier with the prefix contains

# 1.2.3 (2026-03-22)

## Bug fixes

* Fix custom tags rendering on partial templates

# 1.2.2 (2026-02-07)

## Bug fixes

* Fix decimal handling - floats and integers are now only converted to string at rendering time. (#193)

# 1.2.1 (2026-01-28)

## Enhancements

* Differentiate between brackets and dot accesses in AccessLiteral. (#189)
## Bug fixes

* Fix incorrect content reversal in case tags. (#191)

# 1.2.0 (2025-12-12)

## Enhancements

* Accept function as custom_filters

# 1.1.1 (2025-09-20)

## Enhancements

* Align the `Solid.UndefinedFilterError` message with `Solid.UndefinedVariableError` - include line number

## Bug fixes

* Return `{:error, errors}` tuple when both strict_filters and strict_variables are enforced while rendering a template
* Use correct variable name in the `Solid.UndefinedVariableError` message
* Fix `strip_html` filter to handle multiline comments
* Fix nil argument for `replace_last` filter
* Fix `replace_last` filter bug with duplicate substrings
* Fix non-list inputs in `sort_natural` filter
* Fix `replace_first` filter for nil argument

# 1.0.1 (2025-07-04)

## Bug fixes

* Fix parsing error when tags were incomplete
* Point to the opening tag/object line and column when they are not closed properly

# 1.0.0 (2025-06-16)

## Enhancements

* Error messages are now more detailed;
* Parsing can now fail with a list of errors instead of stopping on the first error;
* `liquid` and the inline comment tag are now supported;

## Bug fixes

## Breaking changes

* Parsing engine has been rewritten from scratch. Any custom tags will need to reimplemented using the `Solid.Parser` & `Solid.Lexer` functions. See existing tags as example;
* `Solid.parse/2` returns more meaningful errors and it tries to parse the whole file even when some errors are found. Example:

```elixir
"""
{{ - }}

{% unknown %}

{% if true %}
{% endunless % }
{% echo 'yo' %}
"""
|> Solid.parse!()

** (Solid.TemplateError) Unexpected character '-'
1: {{ - }}
      ^
Unexpected tag 'unknown'
3: {% unknown %}
   ^
Expected one of 'elsif', 'else', 'endif' tags. Got: Unexpected tag 'endunless'
6: {% endunless % }
   ^
Unexpected tag 'endunless'
6: {% endunless % }
   ^
    (solid 1.0.0-rc.0) lib/solid.ex:77: Solid.parse!/2
    iex:2: (file)
```

* `Solid.render/3` now always return `{:ok, result, errors}` unless `strict_variables` or `strict_filters` are enabled and a filter or a variable was not found during rendering. See examples below:

```elixir
"""
{{ 1 | base64_url_safe_decode }}
"""
|> Solid.parse!()
|> Solid.render(%{})

{:ok,
 ["Liquid error (line 1): invalid base64 provided to base64_url_safe_decode",
  "\n"],
 [
   %Solid.ArgumentError{
     message: "invalid base64 provided to base64_url_safe_decode",
     loc: %Solid.Parser.Loc{line: 1, column: 8}
   }
 ]}
```

```elixir
"{{ missing_var }} 123"
|> Solid.parse!()
|> Solid.render(%{})

{:ok, ["", " 123"], []}
```

```elixir
"{{ missing_var }}"
|> Solid.parse!()
|> Solid.render(%{}, strict_variables: true)

{:error,
 [
   %Solid.UndefinedVariableError{
     variable: ["missing_var"],
     loc: %Solid.Parser.Loc{line: 1, column: 4}
   }
 ], [""]}
```

```elixir
"{{ 1 | my_sum }}"
|> Solid.parse!()
|> Solid.render(%{})

{:ok, ["1"], []}
```

```elixir
"{{ 1 | my_sum }}"
|> Solid.parse!()
|> Solid.render(%{}, strict_filters: true)

{:error,
 [
   %Solid.UndefinedFilterError{
     filter: "my_sum",
     loc: %Solid.Parser.Loc{line: 1, column: 8}
   }
 ], ["1"]}
```

* `Solid.FileSystem.read_template_file/2` now must return a tuple with the file content or an error tuple.
