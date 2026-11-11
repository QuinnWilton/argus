defmodule Argus.Relations.Cfg do
  @moduledoc """
  What the control-flow kernel (`Argus.Kernels.Cfg`) writes of a
  function: its basic blocks, the edges between them, and its dominator
  and post-dominator trees.

  A block is named by its first instruction. The kernel writes the
  trees, not every pair: a rule that asks whether one block dominates
  another walks `idom` up from the block it asks about.
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Types

  @doc "A basic block of `func`, from its first instruction `id` to its `last`."
  relation block(id: instr_id, func: func_id, last: instr_id), mode: :mutable
  input block

  @doc "The block an instruction is in."
  relation block_of(id: instr_id, block: instr_id), mode: :mutable
  input block_of

  @doc """
  Control passes from the end of one block to the start of another.
  `kind` is how: `fallthrough`, `jump`, `branch_pass`, `branch_fail`,
  `select_arm`, `select_fail` or `exception`.
  """
  relation block_edge(from: instr_id, to: instr_id, kind: symbol), mode: :mutable
  input block_edge

  @doc """
  A block's immediate dominator. The entry block has none, and neither
  has a block the entry does not reach.
  """
  relation idom(block: instr_id, dominator: instr_id), mode: :mutable
  input idom

  @doc """
  A block's immediate post-dominator, when it is a block: one whose
  every path out of the function passes straight to the exit has none,
  and neither has a block no path leaves the function from.
  """
  relation ipdom(block: instr_id, postdominator: instr_id), mode: :mutable
  input ipdom

  @doc "An edge whose target dominates its source: the way back to a loop's header."
  relation back_edge(from: instr_id, to: instr_id), mode: :mutable
  input back_edge
end
