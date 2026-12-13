# Used by "mix format"
[
  inputs: ["{mix,.formatter}.exs", "{config,lib,test,laws}/**/*.{ex,exs}"],
  # Lynx's DSL, listed here because the :lynx dep only exists in the :laws env
  locals_without_parens: [
    law: 2,
    laws: 2,
    termination_suffix: 2,
    cutoff: 1,
    prelude: 1,
    postlude: 1
  ]
]
