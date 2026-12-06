defmodule Argus.Rules.Clientlib.Exceptions do
  @moduledoc """
  Exception handlers at function, try, and covered-call scope. `catch_total` accepts
  every reason of a class (`*` for all classes); `catch_tag` records reason tags,
  under each class its clause takes.
  Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  @doc """
  The classes a handler's word names: each class names itself, and `*`
  (no class test) names all three. The one place `catch_class`'s `*` is
  read: every relation below that says something of one class is of
  `exception_class`, which has no `*` to ask for.
  """
  relation names_class(named: catch_class, class: exception_class), private: true

  facts names_class: [
          {"error", "error"},
          {"exit", "exit"},
          {"throw", "throw"},
          {"*", "error"},
          {"*", "exit"},
          {"*", "throw"}
        ]

  relation catches_class(func: func_id, class: exception_class)

  rule catches_class(func, class), do: site_catches_class(func: func, class: class)

  relation site_catches_class(id: instr_id, func: func_id, class: exception_class)

  rule site_catches_class(id, func, class) do
    catch_total(id, func, named)
    names_class(named, class)
  end

  @doc """
  A call in this try's protected region whose handler accepts every reason of `class`.
  `try_covers` excludes code after try_end. Erlang catch expressions accept every
  class.
  """
  relation covered_by_catch(
             call: instr_id,
             func: func_id,
             try_site: instr_id,
             class: exception_class
           )

  rule covered_by_catch(call: call, func: f, try_site: t, class: class) do
    try_covers(id: t, func: f, call: call, kind: "try")
    site_catches_class(t, f, class)
  end

  rule covered_by_catch(call: call, func: f, try_site: t, class: class) do
    try_covers(id: t, func: f, call: call, kind: "catch")
    names_class("*", class)
  end

  @doc """
  A try handler has a path accepting class `class` without re-raising; reason
  restrictions are allowed. An untested class accepts all classes. After-only and
  re-raise-only handlers do not qualify.
  """
  relation try_takes(id: instr_id, class: exception_class)

  rule try_takes(id, class) do
    catch_class(id: id, class: named)
    names_class(named, class)
  end

  @doc """
  The handler takes what a call raising `way` raises: the class itself, and for a
  call that may raise either (`*`), anything at all. The one place a call's
  `raise_way` meets a handler's class.
  """
  relation takes_raised(id: instr_id, way: raise_way)

  rule takes_raised(id, way) do
    raised_as(way, class)
    try_takes(id, class)
  end

  rule takes_raised(id, "*"), do: catch_class(id: id)

  @doc "The class a call raising `way` raises, where it is one class."
  relation raised_as(way: raise_way, class: exception_class), private: true

  facts raised_as: [{"exit", "exit"}, {"error", "error"}]

  @doc """
  Handlers accepting badarg/ArgumentError: general error handlers, matching reason
  tags, or Erlang catch expressions. A rescue for another error type does not qualify.
  """
  relation rescues_argument_error(func: func_id), inline: true

  rule rescues_argument_error(f), do: catches_class(f, "error")
  rule rescues_argument_error(f), do: catch_tag(func: f, class: "error", tag: "ArgumentError")
  rule rescues_argument_error(f), do: catch_tag(func: f, class: "error", tag: ":badarg")
  rule rescues_argument_error(f), do: try_start(caller: f, kind: "catch")

  @doc """
  Supported raise categories: badarg (ArgumentError), erpc transport errors, or any
  reason of error, exit, or throw. Map each to its exception class for handler checks.
  """
  relation raise_class(raise: symbol, class: exception_class), private: true

  facts raise_class: [
          {"badarg", "error"},
          {"erpc", "error"},
          {"error", "error"},
          {"exit", "exit"},
          {"throw", "throw"}
        ]

  @doc "A reason tag a handler clause names that takes the raise."
  relation raise_tag(raise: symbol, tag: symbol), private: true

  facts raise_tag: [{"badarg", "ArgumentError"}, {"badarg", ":badarg"}, {"erpc", ":erpc"}]

  @doc """
  A handler accepts the raise's class or tag and has a non-re-raising path for that
  class. Erlang catch expressions cover every raise. `catch_tag` over-approximates
  tags, so unrelated comparisons may suppress escape findings.
  """
  relation handler_takes(id: instr_id, func: func_id, raise: symbol), private: true

  rule handler_takes(t, f, r) do
    raise_class(r, c)
    try_takes(t, c)
    site_catches_class(t, f, c)
  end

  rule handler_takes(t, f, r) do
    raise_class(r, c)
    try_takes(t, c)
    raise_tag(r, tag)
    catch_tag(id: t, func: f, class: c, tag: tag)
  end

  rule handler_takes(t, f, r) do
    try_start(id: t, caller: f, kind: "catch")
    raise_class(raise: r)
  end

  @doc """
  The call is covered by a try that catches raise. Require try_covers for this site; an
  unrelated try in the same function does not count.
  """
  relation site_takes(call: instr_id, func: func_id, raise: symbol)

  rule site_takes(c, f, r) do
    try_covers(id: t, func: f, call: c)
    handler_takes(t, f, r)
  end

  @doc """
  Some handler in `func` takes `raise`, whatever it covers: the
  function-wide answer, for an edge that has no call to hold a try
  against.
  """
  relation takes_somewhere(func: func_id, raise: symbol)

  rule takes_somewhere(f, r), do: handler_takes(func: f, raise: r)
end
