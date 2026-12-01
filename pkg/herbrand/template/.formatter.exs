# The statement macros of `Herbrand.Rules` (a test holds the lists equal to
# `Herbrand.Rules.locals_without_parens/0`). A project that depends on
# Herbrand takes them with `import_deps: [:herbrand]`.
locals_without_parens = [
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
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  locals_without_parens: locals_without_parens,
  export: [locals_without_parens: locals_without_parens]
]
