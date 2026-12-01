defmodule Argus.Rules.Clientlib.WaysIn do
  @moduledoc """
  External entry points.
  `api_export` includes exports except macros and compiler/library reflection
  functions. Internal use does not remove API status. Consumers decide whether runtime
  callbacks count as outside input.
  `library_face` restricts APIs to modules with no clients elsewhere in the analyzed
  program. Unused exports of internally used modules are treated as inactive.
  Known limit: a library may both use a module internally and expose otherwise unused
  functions to its users. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  relation api_export(func: func_id)

  rule api_export(f) do
    function_def(func: f, name: n, arity: a, exported: 1)
    not function_kind(func: f, kind: "macro")
    not reflection(n, a)
    n != "module_info"
  end

  @doc """
  Exclude zero-argument __name__ reflection functions and compiler/Ecto lookups using
  internal keys. Other __name__ exports with arguments remain entry points, such as
  Phoenix's __match_route__/3.
  """
  relation reflection(name: symbol, arity: number), private: true

  rule reflection(n, 0) do
    function_def(func: f, name: n, arity: 0, exported: 1)
    function_kind(func: f, kind: "dunder")
  end

  facts reflection: [
          {"__info__", 1},
          {"__struct__", 1},
          {"__impl__", 1},
          {"__protocol__", 1},
          {"__schema__", 1},
          {"__schema__", 2},
          {"__deriving__", 3}
        ]

  @doc "A module some other module of the program calls into."
  relation called_by_other_module(mod: module_name)

  rule called_by_other_module(m) do
    call_edge(c, g)
    function_def(func: g, mod: m)
    function_def(func: c, mod: cm)
    cm != m
  end

  relation library_face(func: func_id)

  rule library_face(f) do
    api_export(f)
    function_def(func: f, mod: m)
    not called_by_other_module(m)
  end
end
