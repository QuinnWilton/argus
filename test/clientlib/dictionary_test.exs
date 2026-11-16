defmodule Argus.Clientlib.DictionaryTest.Rules do
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Tables
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Dictionary

  relation op_table(func: func_id, op: symbol, table: table_ident)
  output op_table

  rule op_table(func: f, op: o, table: t) do
    ets_operation(id: id, func: f, operation: o)
    ets_table(id, t)
  end

  relation op_any(func: func_id, op: symbol)
  output op_any

  rule op_any(f, o) do
    ets_operation(id: id, func: f, operation: o)
    may_touch_any_table(id)
  end

  relation kept(func: func_id)
  output kept

  rule kept(f) do
    kept_by_its_process({:new, n})
    ets_new(id: n, func: f)
  end

  relation public(func: func_id)
  output public

  rule public(f) do
    table_public({:new, n})
    ets_new(id: n, func: f)
  end

  relation skipped(func: func_id, op_func: func_id, name: symbol)
  output skipped

  rule skipped(f, g, name) do
    skips_default(f, op, {:named, name})
    ets_operation(id: op, func: g)
  end
end

defmodule Argus.Clientlib.DictionaryTest do
  @moduledoc """
  The process dictionary: a value put under a literal key and read back
  in the same process is the same value (processes.dl's `dict` source,
  read here through tables.dl's table identity), a table only its maker
  keeps is private to it (kept_in_dictionary), and a table an operation
  names only while a key is unset is set aside where the key was set
  first (clientlib/dictionary.dl's skips_default).
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline
  alias Argus.Test.Fixtures.Dictionary

  @modules [
    Dictionary.TmpOptions,
    Dictionary.CallerTable,
    Dictionary.SharedCallerTable,
    Dictionary.OwnTable,
    Dictionary.OtherProcess,
    Dictionary.ComputedKey,
    Dictionary.TmpEach
  ]

  setup_all do
    tmp_dir =
      Path.join(System.tmp_dir!(), "dictionary_test_#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm_rf!(tmp_dir) end)

    facts_dir = Path.join(tmp_dir, "facts")
    {:ok, _} = Pipeline.run(@modules, facts_dir, extractors: Argus.Analyses.Races.extractors())
    Argus.Test.Stages.derive!(facts_dir)

    {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
    %{r: results}
  end

  defp tables(r, func_part, op) do
    for [f, o, t] <- r["op_table"], f =~ func_part, o == op, uniq: true, do: t
  end

  defp any?(r, func_part, op),
    do: Enum.any?(r["op_any"], fn [f, o] -> f =~ func_part and o == op end)

  defp made_in?(r, relation, func_part), do: Enum.any?(r[relation], fn [f] -> f =~ func_part end)

  describe "a value read back from the dictionary" do
    test "is what the same process put: the operand names the table made", %{r: r} do
      # set_option/2 reads the key through a helper; the default arm names
      # the options table beside it.
      assert [{:named, ":dict_options"}, {:new, site}] =
               Enum.sort(tables(r, "TmpOptions:set_option", "insert"))

      assert site =~ "TmpOptions:create_tmp"
    end

    test "a server's callback reads back what its init/1 put", %{r: r} do
      assert [{:new, site}] = tables(r, "OwnTable:handle_call", "update_counter")
      assert site =~ "OwnTable:init"
      refute any?(r, "OwnTable:handle_call", "update_counter")
    end

    test "a key another process put names nothing", %{r: r} do
      assert tables(r, "OtherProcess:count", "update_counter") == []
      assert any?(r, "OtherProcess:count", "update_counter")
    end

    test "a key computed at run time is not followed, a literal one is", %{r: r} do
      assert tables(r, "ComputedKey:run/2", "insert") == []
      assert any?(r, "ComputedKey:run/2", "insert")
      assert [{:new, site}] = tables(r, "ComputedKey:run_literal", "insert")
      assert site =~ "ComputedKey:run_literal"
    end
  end

  describe "a table its maker keeps in its dictionary" do
    test "is private to it when its reference goes nowhere else", %{r: r} do
      assert made_in?(r, "kept", "CallerTable:table")
      refute made_in?(r, "public", "Dictionary.CallerTable:table")
      assert made_in?(r, "kept", "OwnTable:init")
    end

    test "is not, once the reference is sent to another process", %{r: r} do
      refute made_in?(r, "kept", "SharedCallerTable:table")
      assert made_in?(r, "public", "SharedCallerTable:table")
    end

    test "is its maker's alone when no read of its process takes it back", %{r: r} do
      assert made_in?(r, "kept", "OtherProcess:init")
    end
  end

  describe "a table named only while a key is unset" do
    test "is set aside where the key was set first", %{r: r} do
      ops =
        for [f, g, ":dict_options"] <- r["skipped"], f =~ "TmpOptions:validate", uniq: true, do: g

      assert Enum.any?(ops, &(&1 =~ "TmpOptions:set_option"))
      assert Enum.any?(ops, &(&1 =~ "TmpOptions:get_option"))
    end

    test "is set aside after a call that follows the put, and kept through a closure",
         %{r: r} do
      # The closure `Enum.each/2` runs has no place in validate_each/1 for
      # the put to come before.
      skips = for [f, _op, ":dict_each_options"] <- r["skipped"], uniq: true, do: f

      assert Enum.any?(skips, &(&1 =~ "TmpEach:validate_one/1"))
      refute Enum.any?(skips, &(&1 =~ "TmpEach:validate_each/1"))
    end

    test "is kept where nothing set the key, or an erase undid it", %{r: r} do
      refute Enum.any?(r["skipped"], fn [f, _, _] -> f =~ "TmpOptions:reload" end)
      refute Enum.any?(r["skipped"], fn [f, _, _] -> f =~ "TmpOptions:abort" end)
    end
  end
end
