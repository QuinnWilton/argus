defmodule Herbrand.FlowLog.ConformanceTest do
  @moduledoc """
  FlowLog's generic engine held to the conformance suite: every case its
  features cover, and, where a case pins it, exactly the answer the pin
  records.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Test.Engines

  @moduletag :flowlog
  @moduletag :tmp_dir

  # What the generic engine holds. A feature a new case needs is run
  # here once it is named here.
  @features ~w[
    aggregate arithmetic binding bitwise boolean component contains conversions count
    disjunction extends_input extrema facts floats hash head_expression inline inputs
    integer_types lattice lattice_read limit lists match max min multiple_heads negation
    nominal_type overflow partial prefer range recursion strings sum tuple values witness
  ]a

  use Herbrand.Conformance,
    engine: :flowlog_generic,
    features: @features,
    solve: &__MODULE__.solve/3

  @doc false
  def solve(program, inputs, %{tmp_dir: dir, case: kase}) do
    # A solve pinned as one that does not end is given long enough to
    # have ended many times over.
    opts =
      case kase.pins do
        %{flowlog_generic: %{answer: :diverges}} -> [timeout: 500]
        _other -> []
      end

    case Engines.flowlog(program, inputs, dir, opts) do
      {:error, :flowlog_timeout} -> :diverges
      {:error, reason} -> {:refused, reason}
      answer -> answer
    end
  end

  test "every feature the suite has is one the generic engine is run on" do
    assert Conformance.features() -- @features == []
    assert @features -- Conformance.features() == []
  end
end
