# Used by "mix format"

# The statement macros of `Herbrand.Rules` (a test holds the two lists equal).
statements = [
  include: 1,
  type: 1,
  type: 2,
  relation: 1,
  relation: 2,
  input: 1,
  input: 2,
  output: 1,
  output: 2,
  limit: 2,
  rule: 2,
  rule: 3,
  fact: 1,
  facts: 1,
  component: 2,
  component: 3,
  instance: 1,
  instance: 2
]

[
  plugins: [Breeze.HTMLFormatter],
  import_deps: [:presubmit, :breeze],
  inputs: ["{mix,.formatter}.exs", "{config,dev,examples,lib,test}/**/*.{ex,exs}"],
  locals_without_parens: statements,
  # A project that writes rules with these macros takes them from here:
  # `import_deps: [:argus_beam]` in its own `.formatter.exs`.
  export: [locals_without_parens: statements]
]
