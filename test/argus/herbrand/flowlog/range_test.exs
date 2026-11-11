defmodule Herbrand.FlowLog.RangeTest do
  @moduledoc """
  FlowLog on programs whose rules ask for ranges
  (`Herbrand.Test.RangeCases`), lowered by `Herbrand.Pass.Range`: its
  rows are the reference engine's, for the program as written and for
  every relation the pass makes. What the pass writes for them, and the
  rows themselves, are held in `Herbrand.Pass.RangeTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Test.RangeCases

  @moduletag :flowlog

  for {name, title} <- [
        trims: "asks for no range of a row another atom of the rule excludes",
        kept: "asks by a negation of what a joined atom binds",
        recursive: "a recursive rule's ranges have the same rows on both engines"
      ] do
    test title do
      program = Answers.parse(RangeCases.text(unquote(name)))
      inputs = RangeCases.inputs(unquote(name))
      {:ok, lowered, nil} = Answers.lowered(program)
      probed = Answers.probed(lowered)

      assert {:ok, _rows} = reference = Answers.reference(program, inputs)
      assert Engines.flowlog(program, inputs) == reference

      # Every relation the pass makes: what asked for a range and the
      # numbers it was given.
      assert {:ok, _rows} = made = Answers.reference(probed, inputs)
      assert Engines.flowlog(probed, inputs) == made
    end
  end
end
