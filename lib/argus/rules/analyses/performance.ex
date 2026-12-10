defmodule Argus.Rules.Analyses.Performance do
  @moduledoc """
  Code whose cost grows with its data or with its process's life: a list a
  loop appends to, which it copies on every step, a list a loop reads by
  position, which it walks on every step, and a receive loop that grows
  the stack for every message it loops on.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # ── Appending in a loop ──────────────────────────────────────────

  @doc "The folds whose fun takes the accumulator second."
  relation accumulator_fold_api(mod: module_name, name: symbol, arity: number)

  facts accumulator_fold_api: [
          {"Enum", "reduce", 2},
          {"Enum", "reduce", 3},
          {"List", "foldl", 3},
          {"List", "foldr", 3},
          {":lists", "foldl", 3},
          {":lists", "foldr", 3}
        ]

  @doc """
  A list a loop carries and appends to (`acc ++ [x]`): each append copies the
  whole list, so the loop's time is quadratic in its length. `how` is
  `recursion` for a function that hands the append back to itself, `body`
  for one appending to what it answers itself, `reduce` for a fold's fun
  answering it (loop_append).
  """
  relation append_in_loop(func: func_id, site: instr_id, how: symbol)
  output append_in_loop

  rule append_in_loop(f, id, "recursion"),
    do: loop_append(id: id, func: f, how: "recursion")

  rule append_in_loop(f, id, "body"), do: loop_append(id: id, func: f, how: "body")

  rule append_in_loop(f, id, "reduce") do
    loop_append(id: id, func: l, pos: 1, how: "answer")
    element_fun(id: call, caller: f, fun: l)
    remote_call(id: call, caller: f, mod: m, func: name, arity: a)
    accumulator_fold_api(m, name, a)
    not fixed_fold(call, f)
  end

  @doc """
  A fold over a list whose length the code fixes: a literal, a struct's
  fields, or a function's answer that is one (fixed_list, list_from,
  fixed_answer). Its appends copy a list no longer than the code wrote.
  """
  relation fixed_fold(id: instr_id, func: func_id), private: true

  rule fixed_fold(id, f), do: fixed_list(id, f)

  rule fixed_fold(id, f) do
    list_from(id, f, g)
    fixed_answer(g)
  end

  # ── Reading a list by position in a loop ────────────────────────

  @doc """
  A loop that reads a list it keeps unchanged at a position it computes
  (`Enum.at/2`, `:lists.nth/2`): each read walks the list from its head, so the loop's time is quadratic in its
  length. `how` is `recursion` for a function handing the list back to
  itself, `fold` for a closure a library runs on each element (loop_index,
  element_fun).
  """
  relation list_indexed_in_loop(func: func_id, site: instr_id, how: symbol)
  output list_indexed_in_loop

  rule list_indexed_in_loop(f, id, "recursion"),
    do: loop_index(id: id, func: f, how: "recursion")

  rule list_indexed_in_loop(f, id, "fold") do
    loop_index(id: id, func: l, how: "captured")
    element_fun(caller: f, fun: l)
  end

  # ── A receive loop's stack ───────────────────────────────────────

  @doc """
  A function that receives and calls itself other than last: each message
  it loops on leaves a frame on the stack, which grows for as long as the
  process runs.
  """
  relation receive_loop_grows(func: func_id, site: instr_id)
  output receive_loop_grows

  rule receive_loop_grows(f, id) do
    receive_start(caller: f)
    local_call(id: id, caller: f, target: f)
    not tail_call(id)
  end
end
