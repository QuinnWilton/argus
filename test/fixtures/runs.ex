defmodule Argus.Test.Runs do
  @moduledoc """
  How many cases a property checks: `ARGUS_PROPERTY_RUNS` when it is
  set, for every property of the suite, and otherwise the property's own
  default, chosen for an ordinary run. A nightly run, the run before a
  release and the run after changing what a property covers set the
  variable. A property with no count of its own takes the variable
  through StreamData's default (`test_helper.exs`), so no property is
  left out of it.
  """

  @doc "`ARGUS_PROPERTY_RUNS`, or `default`."
  @spec runs(pos_integer()) :: pos_integer()
  def runs(default) when is_integer(default) and default > 0 do
    case asked() do
      nil -> default
      runs -> runs
    end
  end

  @doc "The runs `ARGUS_PROPERTY_RUNS` asks every property for, or nil."
  @spec asked() :: pos_integer() | nil
  def asked do
    case System.get_env("ARGUS_PROPERTY_RUNS", "") do
      "" -> nil
      runs -> String.to_integer(runs)
    end
  end

  @doc """
  How many runs a property over solved programs is given: a handful,
  unless the variable says. Each run solves a program of its own, most
  of a second whatever its size.
  """
  @spec property_runs() :: pos_integer()
  def property_runs, do: runs(10)

  @doc """
  How many steps such a property shrinks a failure by. Every step
  solves again, so a failure is reported after this many, small enough
  to read if not the smallest there is.
  """
  @spec shrinking_steps() :: pos_integer()
  def shrinking_steps, do: 20
end
