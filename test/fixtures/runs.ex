defmodule Argus.Test.Runs do
  @moduledoc """
  How many cases a slow property checks: `quick` in an ordinary run, the
  `full` count under `ARGUS_PROPERTIES=full` — the run before a release,
  and after changing what the property covers. A property whose cases
  each compile modules or extract beams sets the suite's wall time on
  its own at the full count.
  """

  @doc "`quick`, or `full` under `ARGUS_PROPERTIES=full`."
  @spec max_runs(pos_integer(), pos_integer()) :: pos_integer()
  def max_runs(quick, full) when quick <= full do
    if System.get_env("ARGUS_PROPERTIES") == "full", do: full, else: quick
  end

  @doc """
  How many runs a property over solved programs is given:
  `ARGUS_PROPERTY_RUNS`, or a handful. Each run solves a program of its
  own, most of a second whatever its size, so an ordinary run of the
  suite checks few and a nightly one sets the variable. No such
  property sets a count of its own.
  """
  @spec property_runs() :: pos_integer()
  def property_runs do
    case System.get_env("ARGUS_PROPERTY_RUNS", "") do
      "" -> 10
      runs -> String.to_integer(runs)
    end
  end

  @doc """
  How many steps such a property shrinks a failure by. Every step
  solves again, so a failure is reported after this many, small enough
  to read if not the smallest there is.
  """
  @spec shrinking_steps() :: pos_integer()
  def shrinking_steps, do: 20
end
