defmodule Argus.RaisesTest do
  @moduledoc """
  The host's question of the table of calls that raise (`Argus.Raises`)
  is answered from the facts (`Argus.Rules.Clientlib.RaiseTables`):
  every reader counts what the table's relations say it counts, and
  nothing else.
  """

  use ExUnit.Case, async: true

  alias Argus.Raises
  alias Argus.Rules.Clientlib.RaiseTables

  defp rows(relation), do: Map.get(Argus.Tables.rows(RaiseTables), relation, [])

  defp readers do
    Enum.uniq(
      Enum.map(rows("raising_call_reader"), &hd/1) ++
        Enum.map(rows("raising_call_assumed"), &hd/1)
    )
  end

  # What the facts say `reader` counts `call` as, read here a second way.
  defp expected?(reader, {mod, name, arity}) do
    spelled = [inspect(mod), Atom.to_string(name)]
    classes = for [^reader, class] <- rows("raising_call_reader"), do: class

    [reader | spelled] in rows("raising_call_assumed") or
      (Enum.any?(rows("raising_call"), fn [m, n, a, class] ->
         [m, n] == spelled and a == arity and class in classes
       end) and [reader | spelled ++ [arity]] not in rows("raising_call_uncounted"))
  end

  test "every reader counts what the facts say of it, at every arity of every named call" do
    names = Enum.uniq(for [_mod, name | _] <- rows("raising_call"), do: String.to_atom(name))

    for reader <- readers(), mod <- [:erlang, :lists], name <- [:send | names], arity <- 0..4 do
      call = {mod, name, arity}

      assert Raises.counted?(String.to_atom(reader), call) == expected?(reader, call),
             "#{reader} #{inspect(call)}"

      assert Raises.spelled?(String.to_atom(reader), inspect(mod), Atom.to_string(name), arity) ==
               expected?(reader, call)
    end
  end

  test "a row a reader leaves out is a row of the table, of a class the reader counts" do
    for [reader, mod, name, arity] <- rows("raising_call_uncounted") do
      assert [class] = for([^mod, ^name, ^arity, class] <- rows("raising_call"), do: class)
      assert [reader, class] in rows("raising_call_reader")
    end
  end

  test "erlang:exit/2 returns, and only a reader that takes the name counts it" do
    assumed = for [reader, ":erlang", "exit"] <- rows("raising_call_assumed"), do: reader
    assert assumed != []

    for reader <- readers() do
      assert Raises.counted?(String.to_atom(reader), {:erlang, :exit, 2}) == reader in assumed
    end
  end

  test "a reader's calls are the ones it counts" do
    for reader <- readers(), reader not in Enum.map(rows("raising_call_assumed"), &hd/1) do
      reader = String.to_atom(reader)
      calls = Raises.calls(reader)
      assert calls != []
      assert Enum.all?(calls, &Raises.counted?(reader, &1))
    end

    assert Enum.sort(Raises.calls(:term_validation)) ==
             [{:erlang, :error, 1}, {:erlang, :exit, 1}, {:erlang, :throw, 1}]

    refute {:erlang, :throw, 1} in Raises.calls(:term_flow_library)
  end

  test "an arity as a fact row spells it is read as the number" do
    assert Raises.spelled?(:never_returns, ":erlang", "error", "3")
    refute Raises.spelled?(:argv, ":erlang", "error", "3")
    refute Raises.spelled?(:never_returns, ":erlang", "send", "2")
  end
end
