defmodule Argus.Rules.Clientlib.ToolingTables do
  @moduledoc """
  What the host's walks know of build tools and generated code by
  name, as facts: the behaviours of a build tool, the hooks a compiler
  calls, the modules of test helpers, where a derived `Inspect` hands
  its fields over, the keys of an Ecto schema's reflection
  (`Argus.Extractors.Tooling`, `Argus.Extractors.DerivedInspect`,
  `Argus.Extractors.EctoSchema`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both.
  """

  use Herbrand.Rules, library: true

  @doc "A behaviour a module of a build tool implements: it runs in the build, not in the product."
  relation build_behaviour(behaviour: symbol)

  facts build_behaviour: [{"Mix.SCM"}, {"Mix.Task"}, {"Mix.Task.Compiler"}]

  @doc "A function, by name and arity, that the compiler calls on a module that defines it."
  relation compiler_hook(name: symbol, arity: number)

  facts compiler_hook: [{"on_definition", 6}, {"__after_compile__", 2}, {"__after_verify__", 1}]

  @doc "A function, by name and arity, that the compiler adds to every module."
  relation reflection_function(name: symbol, arity: number)

  facts reflection_function: [{"__info__", 1}, {"module_info", 0}, {"module_info", 1}]

  @doc "A module of ExUnit's that a test helper calls into."
  relation test_helper_module(mod: symbol)

  facts test_helper_module: [{"ExUnit.Callbacks"}, {"ExUnit.Assertions"}, {"ExUnit.Case"}]

  @doc """
  A directory name that starts a source tree of its own: a `support`
  directory with one of these below it is not a test's.
  """
  relation nested_source_dir(name: symbol)

  facts nested_source_dir: [{"lib"}, {"src"}, {"apps"}, {"deps"}, {"_build"}]

  @doc """
  Where a derived `Inspect` implementation hands the fields it keeps
  over: `Inspect.Map` when nothing is filtered and `Inspect.Any`
  otherwise, through `inspect/4` up to Elixir 1.18 and
  `inspect_as_struct/4` from 1.19.
  """
  relation inspect_renderer_api(mod: symbol, name: symbol, arity: number)

  facts inspect_renderer_api: [
          {"Inspect.Any", "inspect", 4},
          {"Inspect.Any", "inspect_as_struct", 4},
          {"Inspect.Map", "inspect", 4},
          {"Inspect.Map", "inspect_as_struct", 4}
        ]

  @doc """
  A key of an Ecto schema's `__schema__/1` whose answer the host
  reads, and the relation its fields become.
  """
  relation ecto_schema_key(key: symbol, relation: symbol)

  facts ecto_schema_key: [{"fields", "schema_field"}, {"redact_fields", "redacted_field"}]
end
