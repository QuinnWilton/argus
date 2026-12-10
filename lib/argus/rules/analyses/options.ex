defmodule Argus.Rules.Analyses.Options do
  @moduledoc """
  Keyword options a call writes and the function it calls never reads: a
  misspelt key, or a setting handed to a function that does not take it,
  which the call's author meant to change something and does not.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  @doc """
  A keyword list a function's parameter holds whose keys may all be
  read: the function, or one it hands the list on to, uses it in a way
  that may read any key, or hands it to a function outside the program.
  """
  relation option_escapes(func: func_id, pos: number), private: true

  rule option_escapes(f, p), do: option_open(f, p)

  rule option_escapes(f, p) do
    option_handed(func: f, pos: p, callee: g)
    not function_def(func: g)
  end

  rule option_escapes(f, p) do
    option_handed(func: f, pos: p, callee: g, callee_pos: q)
    option_escapes(g, q)
  end

  @doc "A key of the list a parameter holds that the function, or one it hands the list to, reads."
  relation option_reads(func: func_id, pos: number, key: symbol), private: true

  rule option_reads(f, p, k), do: option_read(f, p, k)

  rule option_reads(f, p, k) do
    option_handed(func: f, pos: p, callee: g, callee_pos: q)
    option_reads(g, q, k)
  end

  @doc "A parameter holding keyword options: some key of it is read."
  relation option_list(func: func_id, pos: number), private: true

  rule option_list(f, p), do: option_reads(f, p, _k)

  @doc """
  A call that writes `key` in the keyword options it hands `callee`,
  whose every read of them is known, and none reads `key`: the option
  does nothing.
  """
  relation unread_option(caller: func_id, site: instr_id, callee: func_id, key: symbol)
  output unread_option

  rule unread_option(caller: c, site: id, callee: g, key: k) do
    option_given(id: id, caller: c, callee: g, pos: p, key: k)
    not option_shared(id, p)
    option_list(g, p)
    not option_escapes(g, p)
    not option_reads(g, p, k)
  end
end
