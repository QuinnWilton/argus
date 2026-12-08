defmodule Herbrand.Test.FlowLogPins do
  @moduledoc """
  What FlowLog is known to answer today that is not what the semantics
  say, by conformance case: the pins its two engines' conformance tests
  hand `Herbrand.Conformance`. They are FlowLog's defects, so they are
  kept with the tests of FlowLog and not in the library's cases: an
  engine fixed answers as the semantics say, its test fails on the pin,
  and the pin is taken out here.
  """

  alias Herbrand.Conformance.Case

  @planner "FlowLog's constant folding reads a truth value's text as Rust's `bool` and stops " <>
             "with an internal error (\"invalid boolean constant: True\") on a comparison of two"

  @unsettled "FlowLog does not hold a program to monotone lattice reads, and no round of " <>
               "this one equals the one before it"

  @added "FlowLog adds a float sum's targets one at a time, each addition rounded, in the " <>
           "order it holds them (`docs/herbrand/semantics.md`, \"Where FlowLog differs\")"

  @doc "The generic engine's pins."
  @spec generic() :: %{String.t() => Case.pin()}
  def generic do
    Map.merge(planner(), %{
      "a test that a better lattice value fails is refused in its own recursion" => %{
        answer: :diverges,
        why: @unsettled
      },
      "a lattice value copied into a plain column is refused in its own recursion" => %{
        answer:
          {:ok,
           %{
             "dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]],
             "seen" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]]
           }},
        why:
          "FlowLog does not hold a program to monotone lattice reads, and its rounds " <>
            "settle on this one"
      },
      "a lattice relation matched on one exact value is refused in its own recursion" => %{
        answer: :diverges,
        why: @unsettled
      }
    })
  end

  @doc "The compiled engine's pins: what the two engines share."
  @spec compiled() :: %{String.t() => Case.pin()}
  def compiled, do: planner()

  # What both engines answer wrongly: the planner's faults, and the
  # runtime's, which is one code under both.
  defp planner do
    %{
      "two truth values that differ never compare equal" => %{answer: :refuses, why: @planner},
      "a sum of floats is exact and rounded once, whatever the order of its targets" => %{
        answer:
          {:ok, %{"total" => [["back", 1.0e308], ["lost", 0.0], ["tenths", 0.6000000000000001]]}},
        why: @added
      }
    }
  end
end
