# Benchmarks

Run the Benchee suite from the repository root with `mix run bench/run.exs`.
It verifies that each selected fixture renders without errors before measuring
`Solid.parse/2` and rendering an already parsed template. Use `ONLY=004,005`
to select jobs and `WARMUP`, `TIME` and `MEMORY` to set the seconds per job.

## Comparing revisions

Build both revisions with the same Elixir and Erlang/OTP versions. This
example uses the upstream revision immediately before the performance port.

```sh
baseline=$(mktemp -d)
git archive f935793 | tar -xf - -C "$baseline"
(cd "$baseline" && mix deps.get && mix compile)
mix deps.get
BASELINE="$baseline/_build/dev" mix run bench/run.exs
ONLY=partials PARTIALS=memory BASELINE="$baseline/_build/dev" mix run bench/run.exs
```

The runner loads each build in a separate local BEAM with one scheduler.
It checks that the builds return identical nested iolists and errors, warms
up each worker, then alternates which worker runs first over 21 paired rounds.
The displayed times are medians in microseconds per operation. The speedup
is the median of the paired ratios.

Comparisons time repeated renders by default. Set `MEASURE=parse` to time
entry template parsing alone or `MEASURE=total` to parse and render each
time. Partial loading happens within rendering. Worker communication and
result checks stay outside the timer.

## Measuring partials

`ONLY=partials` uses six small templates with the same partials and data as
the vendored fixtures. `header`, `footer`, `snippet` and `post` each render a
single file. `loop_render` calls `render` inside a 50-row loop. `render_for`
passes those same posts to one `render … for` tag. Use any of these names in
`ONLY` to run a single job.

| `PARTIALS` | How the file system loads each requested partial |
| --- | --- |
| `disk` (default) | Read the file on every request |
| `memory` | Look up the raw source in a map |
| `prepared` | Look up a value from `Solid.FileSystem.prepare/1` |
| `bundle` | Look up a pre-parsed entry in `Solid.Bundle` |
| `cached` | Read a raw source map and use a warmed `Solid.Caching` adapter |

In-memory modes load a separate snapshot per fixture before timing. The
ordinary Benchee suite measures preparation or bundle construction as a
separate job. Use `BASELINE_PARTIALS` to compare two modes on the same build
or to specify a mode supported by an older revision.

```sh
ONLY=partials BASELINE_PARTIALS=memory PARTIALS=prepared mix run bench/run.exs
ONLY=loop_render,render_for BASELINE_PARTIALS=memory PARTIALS=bundle mix run bench/run.exs
```

## Fixtures

`bench/fixtures/` is vendored verbatim from golden-liquid's
[`benchmark_fixtures`](https://github.com/jg-rp/golden-liquid/tree/main/benchmark_fixtures)
directory, taken at commit
[`65c2f76`](https://github.com/jg-rp/golden-liquid/commit/65c2f76ea64ef20647c295b000df5fcd9fc471cd)
(2026-06-18). [golden-liquid](https://github.com/jg-rp/golden-liquid) is a
cross-implementation test suite for the Liquid template language, MIT licensed.

Using the upstream fixtures unchanged means our numbers stay comparable with
other Liquid implementations that benchmark against the same set. Each fixture
is a directory:

- `data.json` — the render context.
- `templates/index.liquid` — the entry-point template, which may pull in the
  other templates in `templates/` via `{% include %}` or `{% render %}`.
- `expected_result.txt` — the output the reference implementation produces.

The numbering skips `003` upstream, so the five directories here (`001`, `002`,
`004`, `005`, `006`) are the complete set.

`001` and `006` use the deprecated `{% include %}` tag, which Solid does not
support; `bench/run.exs` reports and drops any fixture it cannot parse, so those
two are skipped rather than measured.

### Updating

Re-copy the upstream directory as-is and bump the commit reference above — keep
the fixtures unmodified so the comparison with other implementations holds.
