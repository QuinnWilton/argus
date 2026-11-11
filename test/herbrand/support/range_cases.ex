defmodule Herbrand.Test.RangeCases do
  @moduledoc """
  Programs whose rules ask for ranges in the ways that decide what
  `Herbrand.Pass.Range` joins to a range's ends, each with inputs that
  tell the ways apart. `Herbrand.Pass.RangeTest` holds the pass's text
  and the reference engine's rows for them, and where there is a
  FlowLog engine its rows are held to the same.
  """

  alias Herbrand.Reference

  @typedoc "A case: which rule it is about."
  @type name :: :trims | :kept | :recursive

  @declarations """
  .decl n(x: number, y: number) mutable
  .input n
  .decl s(t: symbol) mutable
  .input s
  """

  @operands """
  .decl instr(id: number, op: symbol) mutable
  .input instr
  .decl u(id: number, pos: number, n: number) mutable
  .input u
  .decl skip(op: symbol) mutable
  .input skip
  """

  @rules %{
    trims:
      @operands <>
        """
        .decl uses(id: number, k: number)
        .output uses
        uses(i, k + n) :- instr(i, "trim"), u(i, 0, n), u(i, 1, r), k = range(0, r).
        """,
    kept:
      @operands <>
        """
        .decl uses(id: number, k: number)
        .output uses
        uses(i, k) :- u(i, 1, r), k = range(0, r), instr(i, op), !skip(op), s(t), r < 2000.
        """,
    recursive: """
    .decl reach(x: number, k: number)
    .output reach
    .decl far(x: number, k: number)
    .output far
    reach(x, y) :- n(x, y).
    reach(x, k) :- reach(x, _), n(x, r), k = range(0, r).
    far(x, k) :- n(x, _), far(x, r), k = range(r, r + 2), k < 6.
    far(x, y) :- reach(x, y), y = 0.
    """
  }

  @inputs %{
    trims: %{
      "instr" => [[1, "trim"], [2, "move"], [3, "trim"]],
      "u" => [[1, 0, 5], [1, 1, 3], [2, 0, 7], [2, 1, 1000], [3, 0, 1], [4, 1, 900]]
    },
    kept: %{
      "instr" => [[1, "trim"], [2, "move"], [3, "call"]],
      "u" => [[1, 1, 2], [2, 1, 1500], [3, 1, 3000], [5, 1, 40]],
      "skip" => [["move"]],
      "s" => [["a"]]
    },
    recursive: %{"n" => [[1, 3], [2, 0], [4, -2]]}
  }

  @doc "The cases' names."
  @spec names() :: [name()]
  def names, do: [:trims, :kept, :recursive]

  @doc "The inputs every case's program declares, as FlowLog text."
  @spec declarations() :: String.t()
  def declarations, do: @declarations

  @doc "A case's own statements, as FlowLog text: what is added to `declarations/0`."
  @spec rules(name()) :: String.t()
  def rules(name), do: Map.fetch!(@rules, name)

  @doc "A case's whole program, as FlowLog text."
  @spec text(name()) :: String.t()
  def text(name), do: @declarations <> rules(name)

  @doc "A case's inputs."
  @spec inputs(name()) :: Reference.rows()
  def inputs(name), do: Map.fetch!(@inputs, name)
end
