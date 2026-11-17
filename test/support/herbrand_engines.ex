defmodule Herbrand.Test.Engines do
  @moduledoc """
  A program solved by FlowLog's generic engine (`Argus.FlowLog.solve/3`),
  its answer in the shape the reference engine's is compared in
  (`Herbrand.Test.Answers`), for tests that hold the two to each other.
  """

  alias Herbrand.IR
  alias Herbrand.Reference
  alias Herbrand.Test.Answers

  @defaults [engine: :generic, progress: false]

  @doc """
  FlowLog's answer for the program and its inputs' rows. Options are
  `Argus.FlowLog.solve/3`'s; the engine is the generic one unless they
  name another.
  """
  @spec flowlog(IR.Program.t(), Reference.rows(), keyword()) :: Answers.answer()
  def flowlog(%IR.Program{} = program, inputs, opts \\ []) when is_map(inputs),
    do: solve(program, inputs, opts)

  @doc """
  As `flowlog/3`, with the engine given `text` in place of the text
  Herbrand writes for the program: for a text FlowLog reads as another
  program than the one it spells.
  """
  @spec flowlog_text(String.t(), IR.Program.t(), Reference.rows(), keyword()) :: Answers.answer()
  def flowlog_text(text, %IR.Program{} = program, inputs, opts \\ []) when is_binary(text) do
    {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(program))
    solve(%{prepared | text: text}, inputs, opts)
  end

  @doc """
  FlowLog's answer over a directory of facts, as argus writes one
  (`mix argus.flowlog facts`).
  """
  @spec flowlog_facts(IR.Program.t(), Path.t(), keyword()) :: Answers.answer()
  def flowlog_facts(%IR.Program{} = program, facts, opts \\ []) when is_binary(facts),
    do: solve(program, {:facts, facts}, opts)

  defp solve(program, inputs, opts) do
    program
    |> Argus.FlowLog.solve(inputs, Keyword.merge(@defaults, opts))
    |> Answers.comparable()
  end

  @doc """
  The rows of every input the program reads, from a directory of facts
  (the files FlowLog would read), typed.
  """
  @spec inputs(IR.Program.t(), Path.t()) :: Reference.rows()
  def inputs(%IR.Program{} = program, facts) do
    manifest = Herbrand.Program.manifest!(program)

    Map.new(manifest.inputs, fn %{name: name, file: file, columns: columns} ->
      rows = facts |> Path.join(file) |> File.read!() |> Argus.Tsv.decode()
      {name, Enum.map(rows, &Herbrand.FlowLog.typed(&1, columns))}
    end)
  end
end
