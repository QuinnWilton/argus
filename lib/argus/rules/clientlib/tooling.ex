defmodule Argus.Rules.Clientlib.Tooling do
  @moduledoc """
  Tooling and test modules whose findings receive lower severity. `tooling` records
  structural mix/test_support evidence at 1000 permille or a prior at confidence at
  least 0.9. Uncertain classifications retain normal severity.
  Product reach overrides names and paths. Unresolved dynamic calls can miss that reach
  and leave a module classified as tooling. Consumers declare `output tooling`; these
  rows adjust findings rather than create them. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  relation tooling(mod: module_name, basis: symbol, permille: number)

  rule tooling(m, basis, p) do
    tooling_named(m, basis, p)
    not product_reached(m)
  end

  # What the structure says of a module is certain: the whole of the
  # scale a prior's confidence is on, in thousandths.
  @certain_permille 1000

  # The least confidence, in thousandths, at which the prior's word makes
  # a module tooling. The question's calibration
  # (`Argus.Priors.Questions.Tooling`) found the modules it re-tiers at
  # this confidence nearly all tooling, and a stricter one to leave out
  # tooling and keep the mistake.
  @tooling_permille 900

  @doc """
  Tooling classification from structural evidence or a prior with confidence at least
  0.9.
  """
  relation tooling_named(mod: module_name, basis: symbol, permille: number),
    private: true,
    prefer: [by: [:mod]]

  rule tooling_named(m, basis, @certain_permille), do: tooling_module(m, basis)
  rule tooling_named(m, basis, @certain_permille), do: tooling_helper(m, basis)

  rule tooling_named(m, "prior", p), tier: 1 do
    prior_tooling(mod: m, permille: p)
    p >= @tooling_permille
  end

  relation named_tooling(mod: module_name), private: true

  rule named_tooling(m), do: tooling_named(mod: m)

  @doc """
  A helper Mix tasks (or test support) share, outside the `Mix.` namespace or the
  test directories: ex_quality's `ExQuality.Stages.Credo`, which only
  `Mix.Tasks.Quality` runs. A module the structure names reaches it on calls, through
  modules that are helpers themselves, and nothing the product runs does. The product
  is entered where the program has an export nothing in it calls (`api_export`, so
  not reflection or `module_info`): a library's API, a callback a behaviour runs, a
  way in for callers argus does not see. Such a module, and every module it calls, is
  product, even where the program's own callers are all tooling. Unlike
  `library_face`, an unused export of a module the program uses still counts: the
  step-down needs every way in to be tooling's. It carries the basis of the named
  module it is reached from.
  """
  relation tooling_helper(mod: module_name, basis: tooling_basis), private: true

  rule tooling_helper(m, basis) do
    tooling_reached(m, basis)
    not tooling_module(mod: m)
    not product_entered(m)
  end

  @doc "A module a module the structure names calls, directly or through other modules."
  relation tooling_reached(mod: module_name, basis: tooling_basis), private: true

  rule tooling_reached(m, basis) do
    tooling_module(from, basis)
    module_calls(from, m)
  end

  rule tooling_reached(m, basis) do
    tooling_reached(from, basis)
    module_calls(from, m)
    not tooling_module(mod: m)
  end

  @doc """
  A module the product runs: one the structure does not name with an export the
  program never calls, or a module such a module calls in turn.
  """
  relation product_entered(mod: module_name), private: true

  rule product_entered(m) do
    api_export(f)
    not call_edge(callee: f)
    function_def(func: f, mod: m)
    not tooling_module(mod: m)
  end

  rule product_entered(m) do
    product_entered(from)
    module_calls(from, m)
  end

  @doc "Some function of `from` calls one of `to`, another module."
  relation module_calls(from: module_name, to: module_name), private: true

  rule module_calls(from, to) do
    call_edge(c, g)
    function_def(func: c, mod: from)
    function_def(func: g, mod: to)
    from != to
  end

  @doc """
  A named module a module of the product calls, or one such a module
  calls in turn.
  """
  relation product_reached(mod: module_name), private: true

  rule product_reached(m) do
    named_tooling(m)
    function_def(func: g, mod: m)
    call_edge(c, g)
    function_def(func: c, mod: cm)
    cm != m
    not named_tooling(cm)
  end

  rule product_reached(m) do
    product_reached(from)
    function_def(func: c, mod: from)
    call_edge(c, g)
    function_def(func: g, mod: m)
    m != from
    named_tooling(m)
  end
end
