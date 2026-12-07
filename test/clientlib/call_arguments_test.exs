defmodule Argus.Clientlib.CallArgumentsTest do
  use ExUnit.Case, async: true

  # What a call hands its callee, as stage 0 derives it from the
  # argument facts (`Argus.Rules.Clientlib.CallArguments`).
  defp extract(module), do: Argus.Test.Calls.facts(module)

  # A module whose calls hand on what only a name describes.
  setup_all do
    [{_mod, bin}] =
      Code.compile_string("""
      defmodule Argus.CallArgsTest.Named do
        def field(%{ref: ref}), do: helper(ref, 1)
        def element(record), do: helper(elem(record, 1), 2)
        def tuple(a, %{table: table}), do: helper({:users, a}, {table, 7, a})

        def row_key(table) do
          case :ets.lookup(table, :config) do
            [{key, _value}] -> helper(key, 3)
            _none -> nil
          end
        end

        def made(scale) do
          at = stamp(scale)
          :ets.lookup(:stamps, {scale, at})
          helper(at, {scale, at})
        end

        def stamp(scale), do: div(System.system_time(:millisecond), scale)

        def far(a, b, c, d, %{ref: ref}), do: wide(a, b, c, d, ref)
        def helper(x, y), do: {x, y}
        def wide(a, b, c, d, e), do: {a, b, c, d, e}
      end
      """)

    %{facts: extract(bin)}
  end

  defp call_args_for(facts, callee_pattern) do
    (facts[:call_arg] || [])
    |> Enum.filter(fn [_caller, callee, _pos, _val] ->
      String.contains?(callee, callee_pattern)
    end)
  end

  defp call_args_from(facts, caller_pattern) do
    (facts[:call_arg] || [])
    |> Enum.filter(fn [caller, _callee, _pos, _val] ->
      String.contains?(caller, caller_pattern)
    end)
  end

  defp forwards_for(facts, callee_pattern) do
    (facts[:call_arg_forward] || [])
    |> Enum.filter(fn [_caller, callee, _pos, _fwd] ->
      String.contains?(callee, callee_pattern)
    end)
  end

  # Rows from both relations — together they are what call_arg alone used
  # to be, so coverage questions ("was this position recorded at all?")
  # have to ask both.
  defp all_args_for(facts, callee_pattern) do
    ((facts[:call_arg] || []) ++ (facts[:call_arg_forward] || []))
    |> Enum.filter(fn [_caller, callee, _pos, _] ->
      String.contains?(callee, callee_pattern)
    end)
  end

  defp all_arg_positions(facts) do
    ((facts[:call_arg] || []) ++ (facts[:call_arg_forward] || []))
    |> Enum.map(fn [_, _, pos, _] -> String.to_integer(pos) end)
  end

  describe "literal arguments" do
    test "emits literal atom value for GenServer.call with __MODULE__" do
      facts = extract(Argus.Test.Fixtures.CallArgsLiteral)
      gs_args = call_args_for(facts, "GenServer:call/2")

      arg0 =
        Enum.find(gs_args, fn [_, _, pos, _] -> pos == "0" end)

      assert arg0
      [caller, _, _, value] = arg0
      assert caller =~ "CallArgsLiteral:ping/0"
      assert value == "Argus.Test.Fixtures.CallArgsLiteral"
    end

    test "a literal binary or integer is spelled as its key identity is" do
      [{_mod, bin}] =
        Code.compile_string("""
        defmodule Argus.CallArgsTest.Literals do
          def read(t), do: :ets.lookup(t, "users")
          def nth(t), do: :ets.lookup(t, 42)
        end
        """)

      facts = extract(bin)

      values = for [_caller, ":ets:lookup/2", "1", value] <- facts[:call_arg], do: value
      assert Enum.sort(values) == [~s("users"), "42"]

      {"literal", spelled} =
        Argus.Extractor.Identity.key_identity([{:move, {:literal, "users"}, {:x, 1}}], 1, {:x, 1})

      assert spelled in values
    end

    test "emits literal atom value for :ets.lookup table name" do
      facts = extract(Argus.Test.Fixtures.CallArgsLiteral)
      ets_args = call_args_for(facts, ":ets:lookup/2")

      arg0 =
        Enum.find(ets_args, fn [_, _, pos, _] -> pos == "0" end)

      assert arg0
      [_, _, _, value] = arg0
      assert value == ":my_test_table"
    end
  end

  describe "parameter forwarding" do
    # Forwardings go to call_arg_forward with the forwarded position as a
    # real number column, not into call_arg's value as the string "arg:N".
    # The string form made Datalog decode it with the PARTIAL functor
    # to_number, which a planner is free to schedule ahead of its guard.

    test "records parameter 0 forwarded to GenServer.call" do
      facts = extract(Argus.Test.Fixtures.CallArgsForwarder)

      fwd =
        forwards_for(facts, "GenServer:call/2")
        |> Enum.filter(fn [caller, _, _, _] -> caller =~ "call_server/1" end)
        |> Enum.find(fn [_, _, pos, _] -> pos == "0" end)

      assert fwd
      [_, _, _, fwd_pos] = fwd
      assert fwd_pos == "0"
    end

    test "records parameter 1 forwarded to :ets.lookup arg 0" do
      facts = extract(Argus.Test.Fixtures.CallArgsForwarder)

      fwd =
        forwards_for(facts, ":ets:lookup/2")
        |> Enum.filter(fn [caller, _, _, _] -> caller =~ "read_table/2" end)
        |> Enum.find(fn [_, _, pos, _] -> pos == "0" end)

      assert fwd
      [_, _, _, fwd_pos] = fwd
      assert fwd_pos == "1"
    end

    test "records both forwarded arguments, each with its own source position" do
      facts = extract(Argus.Test.Fixtures.CallArgsForwarder)

      pairs =
        forwards_for(facts, "GenServer:call/2")
        |> Enum.filter(fn [caller, _, _, _] -> caller =~ "forward_both/2" end)
        |> Enum.map(fn [_, _, pos, fwd] -> {pos, fwd} end)

      assert {"0", "0"} in pairs
      assert {"1", "1"} in pairs
    end

    test "a forwarded argument produces no call_arg row" do
      # The split has to be exclusive: if a forwarding also landed in
      # call_arg, the values stage would treat the marker as a literal
      # value and propagate garbage.
      facts = extract(Argus.Test.Fixtures.CallArgsForwarder)

      literals =
        call_args_for(facts, "GenServer:call/2")
        |> Enum.filter(fn [caller, _, pos, _] -> caller =~ "call_server/1" and pos == "0" end)

      assert literals == []
    end

    test "no fact anywhere still carries the old arg:N encoding" do
      facts = extract(Argus.Test.Fixtures.CallArgsForwarder)

      values = Enum.map(facts[:call_arg] || [], fn [_, _, _, val] -> val end)

      refute Enum.any?(values, &String.starts_with?(&1, "arg:")),
             "call_arg still encodes forwarding in a string"
    end
  end

  describe "arity cap" do
    test "only emits first 4 arguments for high-arity calls" do
      facts = extract(Argus.Test.Fixtures.CallArgsMultiArity)

      # Coverage question, so it spans both relations: one of these two
      # arguments is a forwarded parameter and lives in call_arg_forward.
      positions =
        facts
        |> all_args_for(":erlang:send/2")
        |> Enum.map(fn [_, _, pos, _] -> pos end)
        |> Enum.sort()

      # :erlang.send/2 has arity 2, so both args should be emitted.
      assert positions == ["0", "1"]
    end

    test "caps at 4 arguments for the caller's own calls" do
      facts = extract(Argus.Test.Fixtures.CallArgsMultiArity)

      # many_args/6 body calls :erlang.send/2 — only 2 args.
      # But let's verify no arg_pos > 3 appears anywhere in the facts.
      assert Enum.all?(all_arg_positions(facts), &(&1 < 4))
    end
  end

  describe "local calls" do
    test "captures local call arguments alongside remote calls" do
      facts = extract(Argus.Test.Fixtures.CallArgsLocalCall)

      local_args =
        call_args_from(facts, "public_api/0")
        |> Enum.filter(fn [_, callee, _, _] -> callee =~ "do_work/1" end)

      assert local_args != []

      arg0 =
        Enum.find(local_args, fn [_, _, pos, _] -> pos == "0" end)

      assert arg0
      [_, _, _, value] = arg0
      assert value == ":literal_arg"
    end
  end

  describe "dynamic arguments" do
    test "a parameter passed straight through is a forwarding, not a value" do
      facts = extract(Argus.Test.Fixtures.CallArgsLiteral)

      # lookup/1 passes `key` (parameter 0) as arg 1 to :ets.lookup. Before
      # the split this test hedged — `value in ["arg:0", "dynamic"]` — because
      # call_arg could not say which it was without string-matching. Now the
      # relation the row lands in answers it.
      fwd =
        facts
        |> forwards_for(":ets:lookup/2")
        |> Enum.find(fn [_, _, pos, _] -> pos == "1" end)

      assert fwd, "arg 1 of :ets.lookup/2 was not recorded as a forwarding"
      assert [_, _, "1", "0"] = fwd
    end

    test "emits 'dynamic' when resolution genuinely fails" do
      facts = extract(Argus.Test.Fixtures.CallArgsMultiArity)

      values = Enum.map(facts[:call_arg] || [], fn [_, _, _, val] -> val end)

      assert "dynamic" in values,
             "no unresolvable argument in the fixture; this test proves nothing"
    end
  end

  describe "fact shape" do
    test "all call_arg rows have exactly 4 fields" do
      facts = extract(Argus.Test.Fixtures.CallArgsForwarder)

      for row <- facts[:call_arg] || [] do
        assert length(row) == 4,
               "expected 4 fields, got #{length(row)}: #{inspect(row)}"
      end
    end

    test "caller and callee use func_id format (Mod:func/arity)" do
      facts = extract(Argus.Test.Fixtures.CallArgsLiteral)

      for [caller, callee, _pos, _val] <- facts[:call_arg] || [] do
        assert caller =~ ~r/.+:.+\/\d+/,
               "caller not in func_id format: #{caller}"

        assert callee =~ ~r/.+:.+\/\d+/,
               "callee not in func_id format: #{callee}"
      end
    end
  end

  describe "what names a dynamic argument" do
    defp from(facts, relation, function) do
      for [caller, _callee | rest] <- facts[relation],
          String.ends_with?(caller, ":" <> function),
          do: rest
    end

    test "a map key, beside the row that says dynamic", %{facts: facts} do
      assert from(facts, :call_arg_field, "field/1") == [["0", ":ref"]]
      assert ["0", "dynamic"] in from(facts, :call_arg, "field/1")
    end

    test "an element of the caller's parameter", %{facts: facts} do
      assert from(facts, :call_arg_element, "element/1") == [["0", "0", "1"]]
      assert ["0", "dynamic"] in from(facts, :call_arg, "element/1")
    end

    test "the first two elements of a tuple the caller builds", %{facts: facts} do
      assert Enum.sort(from(facts, :call_arg_tuple, "tuple/2")) == [
               ["0", "0", {:literal, ":users"}],
               ["0", "1", {:param, 0}],
               ["1", "0", {:field, ":table"}],
               ["1", "1", {:literal, "7"}]
             ]
    end

    test "the key matched out of a row a read found is the literal the read was asked for",
         %{facts: facts} do
      # The table is a forwarded parameter; `:config` is handed to the
      # read at 1 and, as the found row's key, to the helper at 0.
      assert Enum.sort(from(facts, :call_arg, "row_key/1")) ==
               [["0", ":config"], ["1", "3"], ["1", ":config"]]

      assert from(facts, :call_arg_tuple, "row_key/1") == []
    end

    test "a value the caller made, by the name the caller's own operations give it",
         %{facts: facts} do
      # A tuple of named values is named by their spelling, whole.
      assert Enum.sort(from(facts, :call_arg_made, "tuple/2")) == [
               ["0", {:tuple, "{literal :users, param 0}"}],
               ["1", {:tuple, "{field :table, literal 7, param 0}"}]
             ]

      # One call's result is the instruction that made it, and a tuple
      # built around it names it so. Only at the call into the program:
      # the lookup is the runtime's.
      assert [["0", {:local, site}], ["1", {:tuple, spelled}]] =
               Enum.sort(from(facts, :call_arg_made, "made/1"))

      assert site =~ "Argus.CallArgsTest.Named:made/1#"
      assert spelled == "{param 0, local #{site}}"

      # A parameter, a field and an element are the other relations'.
      assert from(facts, :call_arg_made, "field/1") == []
      assert from(facts, :call_arg_made, "element/1") == []
    end

    test "nothing past the fourth position", %{facts: facts} do
      assert from(facts, :call_arg_field, "far/5") == []

      assert Enum.sort(from(facts, :call_arg_forward, "far/5")) ==
               [["0", "0"], ["1", "1"], ["2", "2"], ["3", "3"]]
    end
  end

  describe "mfa_arg" do
    test "a module, a function and a list in a row, handed to a function of the program" do
      [{_mod, bin}] =
        Code.compile_string("""
        defmodule Argus.CallArgsTest.Mfa do
          def wrapped(node, x), do: remote(node, Argus.Tsv, :encode, [x], 5000)
          def runtime(node, x), do: :erpc.call(node, Argus.Tsv, :encode, [x])
          def remote(node, m, f, a, timeout), do: :erpc.call(node, m, f, a, timeout)
        end
        """)

      assert [[id, caller, callee, "1", "Argus.Tsv", "Argus.Tsv:encode/1"]] =
               extract(bin)[:mfa_arg]

      assert String.starts_with?(id, caller <> "#")
      assert caller == "Argus.CallArgsTest.Mfa:wrapped/2"
      assert callee == "Argus.CallArgsTest.Mfa:remote/5"
    end
  end

  describe "infinity_arg" do
    # A wrapper's `timeout \\ :infinity` compiles to a clause of the
    # lower arity that calls the full one with :infinity — here the fifth
    # argument, past where call_arg stops.
    test "records :infinity at any position, and nothing else" do
      [{_mod, bin}] =
        Code.compile_string("""
        defmodule Argus.CallArgsTest.Infinity do
          def remote(n, m, f, a, timeout \\\\ :infinity), do: {n, m, f, a, timeout}
          def early(t), do: sleep(:infinity, t)
          def bounded(n), do: remote(n, M, :f, [], 5000)
          defp sleep(t, u), do: {t, :erlang.phash2(u)}
        end
        """)

      rows = Enum.sort(extract(bin)[:infinity_arg] || [])

      assert rows == [
               [
                 "Argus.CallArgsTest.Infinity:early/1",
                 "Argus.CallArgsTest.Infinity:sleep/2",
                 "0"
               ],
               [
                 "Argus.CallArgsTest.Infinity:remote/4",
                 "Argus.CallArgsTest.Infinity:remote/5",
                 "4"
               ]
             ]
    end
  end
end
