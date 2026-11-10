defmodule Herbrand.ReferenceConformanceTest do
  @moduledoc """
  The reference engine held to every case of the conformance suite, in
  its semi-naive mode.
  """

  use ExUnit.Case, async: true
  use Herbrand.Conformance, engine: :reference, solve: &__MODULE__.solve/3

  @doc false
  def solve(program, inputs, _context), do: Herbrand.Conformance.reference(program, inputs)
end

defmodule Herbrand.ReferenceNaiveConformanceTest do
  @moduledoc """
  The reference engine held to every case of the conformance suite, in
  its naive mode, which is the semantics as written.
  """

  use ExUnit.Case, async: true
  use Herbrand.Conformance, engine: :reference_naive, solve: &__MODULE__.solve/3

  @doc false
  def solve(program, inputs, _context),
    do: Herbrand.Conformance.reference(program, inputs, mode: :naive)
end
