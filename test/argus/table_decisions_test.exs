defmodule Argus.TableDecisionsTest do
  @moduledoc """
  The decisions about the tables of calls, each held on code that it
  changes the reading of (`Argus.Test.Fixtures.TableDecisions`), beside
  code it leaves alone.
  """

  use ExUnit.Case, async: true

  alias Argus.Extractors.ErrorHandling
  alias Argus.Test.Fixtures.TableDecisions, as: Fixture

  defp data(mod) do
    {:ok, data} = BeamSpy.BeamFile.disassemble(to_string(:code.which(mod)))
    data
  end

  # The functions of `mod` that have a row in `relation`, by name.
  defp functions(facts, relation) do
    for [_id, func | _] <- Map.get(facts, relation, []), uniq: true do
      func |> String.split(":") |> List.last()
    end
  end

  describe "a handler that raises again with error/3" do
    test "is no catch, as one that raises again with error/1 is none" do
      facts = ErrorHandling.extract(data(Fixture.Reraises))

      assert functions(facts, :catch_class) == ["swallowed/1"]
      assert functions(facts, :catch_total) == ["swallowed/1"]
    end
  end
end
