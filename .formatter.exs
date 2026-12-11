# Used by "mix format"
#
# The Lynx law macros, as deps/lynx/.formatter.exs exports them. They are listed here instead of
# through `import_deps: [:lynx]` because Lynx is a :test dependency: importing it makes `mix format`
# fail in :dev, and making it a :dev dependency would build the Lean toolchain on every dev compile.
[
  plugins: [Styler],
  locals_without_parens: [
    law: 2,
    laws: 2,
    server_law: 2,
    termination_suffix: 2,
    termination_suffix: 3,
    dynamic: 1,
    cutoff: 1,
    cutoff_impls: 1,
    cutoff_impls: 2,
    prelude: 1,
    postlude: 1
  ],
  line_length: 120,
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"]
]
