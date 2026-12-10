defmodule Argus.Analyses.Performance do
  @moduledoc false

  # Code whose cost grows with its data or with its process's life (the
  # Erlang efficiency guide's lists and processes chapters).
  #
  # - `append_in_loop(func, site, how)` — a list a loop carries and appends
  #   to (`acc ++ [x]`, `f(t) ++ [h]`), copied on every step: quadratic in
  #   its length.
  # - `list_indexed_in_loop(func, site, how)` — a list a loop keeps
  #   unchanged and reads at a position it computes (`Enum.at/2`), walked
  #   from its head on every step.
  # - `receive_loop_grows(func, site)` — a function that receives and calls
  #   itself other than last, growing the stack each time it loops.
  #
  # An append's row is a lead to read with the list's size in mind: a list
  # of three appended to costs nothing worth a change.

  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :performance

  @impl true
  def description,
    do: "lists appended to or read by position in loops, and receive loops that grow the stack"

  @impl true
  def rules, do: Argus.Rules.Analyses.Performance

  @impl true
  def extractors,
    do: [
      Argus.Extractors.Performance,
      # The folds running a fun of the program's (element_fun).
      Argus.Extractors.TermFlow,
      Argus.Extractors.Tooling
    ]

  @impl true
  def output_relations do
    [
      %{
        name: :append_in_loop,
        fields: [
          {:func, :symbol, "the looping function"},
          {:site, :symbol, "the append"},
          {:how, :symbol, "recursion | reduce | body"}
        ],
        key: [:func],
        doc: "A list a loop carries and appends to, copied on each step."
      },
      %{
        name: :list_indexed_in_loop,
        fields: [
          {:func, :symbol, "the looping function"},
          {:site, :symbol, "the read by position"},
          {:how, :symbol, "recursion | fold"}
        ],
        key: [:func],
        doc: "A list a loop keeps unchanged and reads by position, walked on each step."
      },
      %{
        name: :receive_loop_grows,
        fields: [
          {:func, :symbol, "the receiving function"},
          {:site, :symbol, "its call of itself"}
        ],
        key: [:func, :site],
        doc: "A receive loop that calls itself other than last."
      },
      Argus.Findings.Tooling.relation()
    ]
  end

  @impl true
  def finding(:append_in_loop, [func, site, "body"]) do
    Findings.new(
      :warning,
      "List appended to in a loop",
      "#{func} appends to what its own call answered with `++`, which " <>
        "copies its left operand: each level of the recursion copies the " <>
        "list every deeper level built, quadratic in the list's length " <>
        "(for a tree, in its depth on the left).",
      at: Findings.at_instr(site),
      at_label: "copies what the recursion built",
      help: ["build the list with an accumulator, prepending, and reverse it once"]
    )
  end

  def finding(:append_in_loop, [func, site, how]) do
    loop = if how == "reduce", do: "a fold's accumulator", else: "the list it hands itself"

    Findings.new(
      :warning,
      "List appended to in a loop",
      "#{func} appends to #{loop} with `++`, which copies its left " <>
        "operand: the loop copies the list once for every element it " <>
        "adds, quadratic in the list's length.",
      at: Findings.at_instr(site),
      at_label: "copies the accumulated list",
      help: ["prepend (`[x | acc]`) and reverse once when the loop ends"]
    )
  end

  def finding(:list_indexed_in_loop, [func, site, how]) do
    loop = if how == "fold", do: "a fun a library runs on each element", else: "its own recursion"

    Findings.new(
      :warning,
      "List read by position in a loop",
      "#{func} reads a list at a position it computes, in #{loop}, " <>
        "which keeps the list unchanged: each read walks the list " <>
        "from its head, so the loop's time is quadratic in its length.",
      at: Findings.at_instr(site),
      at_label: "walks the list on every step",
      help: [
        "walk the list with the loop (`[head | tail]`, `Enum.with_index/1`)",
        "or turn it into a tuple (`elem/2`) or a map once, before the loop"
      ]
    )
  end

  def finding(:receive_loop_grows, [func, site]) do
    Findings.new(
      :warning,
      "Receive loop that grows the stack",
      "#{func} receives and calls itself, but not as the last thing it " <>
        "does: each time it loops (on a message, or a timeout that finds " <>
        "none) leaves a frame on the stack, which grows for as long as " <>
        "the loop runs.",
      at: Findings.at_instr(site),
      at_label: "not a tail call",
      help: [
        "make the call the last expression of the clause (out of `try`, with nothing after it)"
      ]
    )
  end
end
