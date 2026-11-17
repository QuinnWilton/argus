# Used by "mix format"
[
  plugins: [Breeze.HTMLFormatter],
  import_deps: [:presubmit, :breeze],
  inputs: ["{mix,.formatter}.exs", "{config,examples,lib,test}/**/*.{ex,exs}"],
  # The statement macros of `Herbrand.Rules` (a test holds the two lists equal).
  locals_without_parens: [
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
]
