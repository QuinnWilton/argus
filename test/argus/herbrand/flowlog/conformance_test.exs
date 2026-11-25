defmodule Herbrand.FlowLog.ConformanceTest do
  @moduledoc """
  FlowLog's generic engine held to the conformance suite: every case its
  features cover, and, where a case pins it, exactly the answer the pin
  records.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance

  @moduletag :flowlog

  # What the generic engine holds. A feature a new case needs is run
  # here once it is named here.
  @features ~w[
    aggregate arithmetic bind binding bitwise boolean component contains conversions count
    demand disjunction derives_input extrema facts floats hash head_expression inline inputs
    integer_types lattice lattice_read limit lists match max min multiple_heads negation
    nominal_type overflow partial prefer range recursion strings sum tuple values witness
  ]a

  use Herbrand.Conformance,
    engine: :flowlog_generic,
    features: @features,
    solve: &__MODULE__.solve/3,
    pins: Herbrand.Test.FlowLogPins.generic()

  @doc false
  def solve(program, inputs, %{case: kase}) do
    # A solve pinned as one that does not end is given long enough to
    # have ended many times over.
    opts =
      case kase.pins do
        %{flowlog_generic: %{answer: :diverges}} -> [timeout: 500]
        _other -> []
      end

    # A case the checker refuses pins what the engine does with it all
    # the same, so the engine is given such a program unchecked.
    elaborated =
      case Herbrand.Check.elaborate(program, interface: false) do
        {:ok, elaborated} -> elaborated
        {:error, _diagnostics} -> Herbrand.Elaborated.unchecked(program)
      end

    with {:ok, prepared} <- Herbrand.FlowLog.prepare(elaborated) do
      Argus.FlowLog.solve(prepared, inputs, [engine: :generic, progress: false] ++ opts)
    end
    |> case do
      {:error, :flowlog_timeout} -> :diverges
      answer -> Conformance.answer(answer)
    end
  end

  test "every feature the suite has is one the generic engine is run on" do
    assert Conformance.features() -- @features == []
    assert @features -- Conformance.features() == []
  end
end
