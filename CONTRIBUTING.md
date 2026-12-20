# Contributing to Solid

Thanks for taking the time to help us build Solid 🎉

The most important part of our test suite is the directory `test/solid/integration/scenarios`.
We have `input.liquid` files that are tested against Solid and against the Liquid gem.

Whenever possible we want to include a new test case that covers the new feature that was added or bug that has been fixed. So if it makes sense please include a new test case or change an existing one that makes sense.

## Golden Liquid

Solid also runs the [Golden Liquid](https://github.com/jg-rp/golden-liquid) conformance suite, pinned
in `test/golden_liquid` (the commit is in `VERSION`). It runs with `mix test`; `mix test --only golden`
runs only this suite.

Every case runs, and a case Solid does not pass fails with its template, data, expected and actual
output. Only these cases are skipped:

- Cases listed in `test/golden_liquid/skips.exs` with a reason: by tag, for features Solid does not
  implement, such as `include`, or by name.
- A lax case with a twin named `"<name>, strict2"`: Solid parses strictly and follows the twin.

To move to a newer suite, run `mix golden.update` (or `mix golden.update <ref>`), then
`mix test --only golden`.
