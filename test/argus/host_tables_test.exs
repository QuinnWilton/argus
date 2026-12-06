defmodule Argus.HostTablesTest do
  @moduledoc """
  The tables of calls a single walk of the host reads as an attribute,
  computed from a rule module's facts when argus is compiled: each
  table states its rows once, and a row that names a call names one
  `Argus.Tables.call/1` reads.
  """

  use ExUnit.Case, async: true

  alias Argus.Extractor.Commands
  alias Argus.Extractors.SharedStore
  alias Argus.Instr
  alias Argus.Relations.Semantics
  alias Argus.Rules.Clientlib
  alias Argus.Schema
  alias Argus.Tables

  @modules [
    Clientlib.HandleTables,
    Clientlib.TlsTables,
    Clientlib.FileTables,
    Clientlib.ConfigTables,
    Clientlib.LogTables,
    Clientlib.SqlTables,
    Clientlib.CryptoTables,
    Clientlib.SupervisorOptions,
    Clientlib.StatemTables,
    Clientlib.StoreTables,
    Clientlib.ToolingTables,
    Clientlib.CommandTables
  ]

  test "every relation states facts, and no fact twice" do
    for module <- @modules, {relation, rows} <- Tables.rows(module) do
      assert rows != [], "#{inspect(module)} #{relation}"
      assert rows == Enum.uniq(rows), "#{inspect(module)} #{relation}"
    end
  end

  test "a relation named for a call names a module, a function and an arity" do
    for module <- @modules,
        {relation, rows} <- Tables.rows(module),
        String.ends_with?(relation, "_api"),
        row <- rows do
      assert {mod, name, arity} = Tables.call(row)
      assert is_atom(mod) and is_atom(name) and arity in 0..255
    end
  end

  describe "handles" do
    test "an open answers the handle bare or in an ok tuple, and no use or release opens one" do
      opens = Tables.by_call(Clientlib.HandleTables, "handle_open_api")
      assert Enum.all?(opens, fn {_call, [answer]} -> answer in ["ok", "bare"] end)
      assert {{File, :open!, 2}, ["bare"]} in opens

      calls = Enum.map(opens, &elem(&1, 0))
      assert calls -- Tables.calls(Clientlib.HandleTables, "handle_use_api") == calls
      assert calls -- Tables.calls(Clientlib.HandleTables, "release_api") == calls
    end
  end

  describe "TLS" do
    test "a put names a key and a merge none, and one merge is not followed" do
      merges = Tables.by_call(Clientlib.TlsTables, "option_merge_api")

      assert {{Keyword, :put, 3}, [{:put, 0, 1, 2}]} in merges
      assert {{:maps, :merge, 2}, [{:merge, 0, 1}]} in merges

      unfollowed = Tables.calls(Clientlib.TlsTables, "option_merge_unfollowed")
      assert unfollowed == [{Map, :put_new, 3}]
      assert unfollowed -- Enum.map(merges, &elem(&1, 0)) == []
    end

    test "a handshake and a listen take options for both sides" do
      sides =
        Enum.group_by(Tables.by_call(Clientlib.TlsTables, "tls_api"), &elem(&1, 0), fn {_,
                                                                                        [_, side]} ->
          side
        end)

      assert sides[{:ssl, :handshake, 3}] == ["connect", "server"]
      assert sides[{:ssl, :connect, 3}] == ["connect"]
      assert sides[{Bandit, :start_link, 1}] == ["server"]
    end
  end

  describe "files" do
    test "a copy keeps both of its paths, and a recursive call reaches a tree" do
      paths =
        Enum.group_by(
          Tables.by_call(Clientlib.FileTables, "path_argument_api"),
          &elem(&1, 0),
          &elem(&1, 1)
        )

      assert paths[{File, :cp, 2}] == [[0, "leaf"], [1, "leaf"]]
      assert paths[{File, :rm_rf!, 1}] == [[0, "tree"]]
      assert paths[{File, :write, 3}] == [[0, "leaf"]]
      # The options a read takes after its path are no path.
      assert paths[{File, :read, 2}] == [[0, "leaf"]]
    end
  end

  describe "configuration" do
    test "a call taken out of a reader is a lookup of a store the reader reads" do
      config = Tables.rows(Clientlib.ConfigTables)

      for [reader, mod, name, arity] <- config["config_read_uncounted"] do
        assert [[_m, _n, _a, store, _default]] =
                 Enum.filter(config["config_read_api"], &match?([^mod, ^name, ^arity | _], &1))

        assert [reader, store] in config["config_read_reader"]
      end

      assert ["dependence", ":application", "get_all_env", 0] in config["config_read_uncounted"]
    end

    test "a default is one of the call's arguments" do
      for {{_m, _n, arity}, [_store, default]} <-
            Tables.by_call(Clientlib.ConfigTables, "config_read_api") do
        assert default == {:absent} or match?({:arg, pos} when pos in 0..(arity - 1)//1, default)
      end
    end
  end

  describe "logging" do
    test ":logger emits through log, macro_log and a function for each level" do
      logs = Tables.rows(Clientlib.LogTables)
      levels = for [level] <- logs["log_level"], do: level
      emitters = for [":logger", name] <- logs["log_emit_function"], do: name

      # `:warn` is Elixir's older word for `:warning`: a level a log call
      # may be handed, and no function of `:logger`.
      assert Enum.sort(emitters) == Enum.sort(["log", "macro_log" | levels -- ["warn"]])
      assert ["Logger"] in logs["reporter_module"]
    end
  end

  describe "SQL" do
    test "a named prepare takes its statement after the name, but in Exqlite" do
      queries = Tables.rows(Clientlib.SqlTables)["sql_query_function"]
      assert ["Postgrex", "prepare", 2] in queries
      assert ["Postgrex", "query", 1] in queries
      assert ["Exqlite.Sqlite3", "prepare", 1] in queries
      drivers = queries |> Enum.map(&hd/1) |> Enum.uniq()
      dialects = for [mod, _dialect] <- Tables.rows(Clientlib.SqlTables)["sql_dialect"], do: mod
      assert drivers -- dialects == ["Ecto.Adapters.SQL"]
    end
  end

  describe "verification" do
    test "the comparisons and the MACs are calls of the crypto modules" do
      assert {:crypto, :hash_equals, 2} in Tables.calls(
               Clientlib.CryptoTables,
               "secure_compare_api"
             )

      assert {:crypto, :mac, 4} in Tables.calls(Clientlib.CryptoTables, "mac_api")
    end
  end

  describe "supervision" do
    test "a child spec's type and a supervisor's strategy are OTP's" do
      options = Tables.rows(Clientlib.SupervisorOptions)
      assert Enum.sort(options["child_type_option"]) == [["supervisor"], ["worker"]]
      assert ["simple_one_for_one"] in options["strategy_option"]
    end
  end

  describe "gen_statem" do
    test "a bare return carries no data, and the flow heads differ from the returns as the doc says" do
      statem = Tables.rows(Clientlib.StatemTables)
      for [_tag, "bare", data] <- statem["statem_return"], do: assert(data == -1)
      returns = for [tag, _form, _data] <- statem["statem_return"], do: [tag]
      assert statem["statem_flow_head"] -- returns == [["ok"]]

      assert Enum.sort(returns -- statem["statem_flow_head"]) == [
               ["repeat_state_and_data"],
               ["stop_and_reply"]
             ]
    end
  end

  describe "stores" do
    test "the dictionary's gets are the configuration lookups of the process dictionary" do
      gets =
        for {call, ["get"]} <- Tables.by_call(Clientlib.StoreTables, "dictionary_api"), do: call

      lookups =
        for {call, ["process_dictionary", _default]} <-
              Tables.by_call(Clientlib.ConfigTables, "config_read_api"),
            do: call

      assert Enum.sort(gets) == Enum.sort(lookups)
    end

    test "a modeled cache's operations are shared-store sites" do
      for call <- Tables.calls(Clientlib.StoreTables, "shared_store_api") do
        assert SharedStore.site?(call)
      end

      refute SharedStore.site?({ConCache, :get, 3})
      refute SharedStore.site?({:ets, :lookup, 2})
    end
  end

  describe "tooling" do
    test "the calls that evaluate a template are EEx's string evaluations" do
      templates =
        for {call, ["literal_source"]} <-
              Tables.by_call(Clientlib.ApiTables, "code_execution_api"),
            do: call

      assert Enum.sort(templates) == [
               {EEx, :compile_string, 1},
               {EEx, :compile_string, 2},
               {EEx, :eval_string, 1},
               {EEx, :eval_string, 2},
               {EEx, :eval_string, 3}
             ]
    end

    test "an Ecto schema key names a relation of the schema" do
      for [_key, relation] <- Tables.rows(Clientlib.ToolingTables)["ecto_schema_key"] do
        assert {:ok, _columns} = Schema.columns(String.to_atom(relation))
      end
    end
  end

  describe "commands" do
    test "a POSIX shell is an interpreter, and mix is one" do
      commands = Tables.rows(Clientlib.CommandTables)
      assert commands["posix_shell"] -- commands["interpreter"] == []
      assert ["mix"] in commands["interpreter"]
      assert Commands.runs_arguments?("bash")
      refute Commands.runs_arguments?("git")
    end
  end

  describe "instructions" do
    test "the equality tests and guard BIFs are the semantics table's" do
      rows = Tables.rows(Semantics)["sem_equality"]
      assert Instr.equality_tests() == for(["test", name] <- rows, do: String.to_atom(name))
      assert Instr.equality_bifs() == for(["bif", name] <- rows, do: String.to_atom(name))
      assert :is_eq_exact in Instr.equality_tests()
      assert :"=/=" in Instr.equality_bifs()
      refute :is_lt in Instr.equality_tests()
    end
  end
end
