defmodule Argus.Clientlib.EffectCallsTest do
  @moduledoc """
  What stage 0 says each call does (`Argus.Rules.Clientlib.EffectCalls`):
  the effect model's verdict on a remote call, a BIF, an apply whose
  target the arguments name and a function handed to a higher-order
  call.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Facts, as: TestFacts

  alias Argus.Pipeline
  alias Argus.Test.Calls

  describe "resolved_apply" do
    setup do
      # The compiler turns an apply of a list it can see whole into a
      # direct call, so only the lists it cannot are left to resolve. It
      # warns about the improper one, which is the point.
      {[{_, beam}], _diagnostics} =
        Code.with_diagnostics(fn ->
          Code.compile_string("""
          defmodule Argus.Extractors.PurityTest.Applies do
            def open_tail(x, rest), do: apply(Enum, :zip, [x | rest])
            def improper, do: apply(Enum, :zip, [:a | :b])
            def closure(args), do: apply(fn y -> send(y, :hi) end, args)
            def external(args), do: apply(&File.read/1, args)
            def named(mod, x), do: {apply(mod, :run, [x]), apply(File, :rm, x)}
            def computed(m, x), do: m.write(x, x)
            def instruction(x), do: Kernel.apply(IO, :puts, [x | []])
          end
          """)
        end)

      {:ok, facts} = Pipeline.extract([beam], extractors: [])
      facts = TestFacts.decode(facts)
      staged = Calls.facts(beam)

      targets =
        Map.new(Map.get(facts, :resolved_apply, []), fn [_id, caller, target] ->
          {caller, target}
        end)

      impure = for [_id, caller, api, _cat, _mode] <- staged.impure_call, do: {caller, api}
      unknown = for [_id, caller, api, callee] <- staged.unknown_call, do: {caller, api, callee}

      %{targets: targets, impure: impure, unknown: unknown}
    end

    test "apply/2 of a closure or an external fun names what it runs", %{targets: targets} do
      mod = "Argus.Extractors.PurityTest.Applies"
      assert targets["#{mod}:closure/1"] == "#{mod}:-closure/1-fun-0-/1"
      assert targets["#{mod}:external/1"] == "File:read/1"
    end

    test "a resolved apply's effect is its target's", %{impure: impure} do
      assert {"Argus.Extractors.PurityTest.Applies:external/1", "File.read/1"} in impure
    end

    test "a closure it applies is a function of the module: an unknown call of it",
         %{unknown: unknown} do
      mod = "Argus.Extractors.PurityTest.Applies"

      assert {"#{mod}:closure/1", "#{mod}.-closure/1-fun-0-/1", "#{mod}:-closure/1-fun-0-/1"} in unknown
    end

    test "an apply of a module it cannot name is no effect of its own", %{impure: impure} do
      refute Enum.any?(impure, &match?({"Argus.Extractors.PurityTest.Applies:computed/2", _}, &1))
    end

    # `[x | rest]` used to resolve as the two-element list `[x, :dynamic]`,
    # naming Enum.zip/2 whatever `rest` held.
    test "an argument list with an unknown tail names no arity", %{targets: targets} do
      refute Map.has_key?(targets, "Argus.Extractors.PurityTest.Applies:open_tail/2")
    end

    test "an improper argument list names no arity", %{targets: targets} do
      refute Map.has_key?(targets, "Argus.Extractors.PurityTest.Applies:improper/0")
    end
  end

  describe "effects that compile to a bif instruction" do
    # `self/0`, `node/0` and `:erlang.get/1` compile to `bif`, not a call,
    # so the remote-call scan never sees them. The quiet half are guard
    # BIFs that compute from their arguments alone, `node/1` among them.
    setup do
      {[{_, beam}], _diagnostics} =
        Code.with_diagnostics(fn ->
          Code.compile_string("""
          defmodule Argus.Extractors.PurityTest.Bifs do
            def me, do: self()
            def here, do: node()
            def cached(key), do: :erlang.get(key)
            def owner_node(pid) when is_pid(pid), do: node(pid)
            def head_size(tuple, list), do: {tuple_size(tuple), elem(tuple, 0), hd(list), length(list)}
          end
          """)
        end)

      rows =
        for [_id, "Argus.Extractors.PurityTest.Bifs:" <> func, api, category, mode] <-
              Calls.facts(beam).impure_call,
            do: {func, api, category, mode}

      %{rows: rows}
    end

    test "are classified as the :erlang calls they are", %{rows: rows} do
      assert {"me/0", ":erlang.self/0", "process", "read"} in rows
      assert {"here/0", ":erlang.node/0", "node", "read"} in rows
      assert {"cached/1", ":erlang.get/1", "process_dict", "read"} in rows
    end

    test "a guard bif computing from its arguments is not one", %{rows: rows} do
      refute Enum.any?(rows, &match?({"owner_node/1", _, _, _}, &1)), inspect(rows)
      refute Enum.any?(rows, &match?({"head_size/2", _, _, _}, &1)), inspect(rows)
    end
  end

  describe "what a call is classified as" do
    setup do
      {[{_, beam}], _diagnostics} =
        Code.with_diagnostics(fn ->
          Code.compile_string("""
          defmodule Argus.Extractors.PurityTest.Kinds do
            def write(path, data), do: File.write(path, data)
            def read(key), do: Application.get_env(:argus, key)
            def pure(list), do: Enum.reverse(list)
            def protocol(x), do: to_string(x)
            def timed(f), do: :timer.tc(f)
            def unknown(x), do: Argus.Tsv.encode(x)
            def each(urls), do: Enum.each(urls, &:httpc.request/1)
            def each_unknown(rows), do: Enum.map(rows, &Argus.Tsv.encode/1)
          end
          """)
        end)

      facts = Calls.facts(beam)

      by = fn relation ->
        for [_id, "Argus.Extractors.PurityTest.Kinds:" <> func | rest] <- facts[relation],
            do: List.to_tuple([func | rest])
      end

      %{by: by, facts: facts}
    end

    test "an effect with its category and whether it changes anything", %{by: by} do
      assert {"write/2", "File.write/2", "io", "write"} in by.(:impure_call)
      assert {"read/1", "Application.get_env/2", "process", "read"} in by.(:impure_call)
    end

    test "a pure call has no row anywhere", %{by: by} do
      for relation <- [:impure_call, :unknown_call, :protocol_dispatch, :dispatch_call] do
        refute Enum.any?(by.(relation), &(elem(&1, 0) == "pure/1"))
      end
    end

    test "a protocol's dispatch, a call that runs what it is handed, and one the model has not met",
         %{by: by} do
      assert {"protocol/1", "String.Chars.to_string/1"} in by.(:protocol_dispatch)
      assert {"timed/1", ":timer.tc/1"} in by.(:dispatch_call)
      assert {"unknown/1", "Argus.Tsv.encode/1", "Argus.Tsv:encode/1"} in by.(:unknown_call)
    end

    test "a captured function's known effect is the higher-order call's; an unknown one is nothing new",
         %{by: by} do
      assert {"each/1", ":httpc.request/1", "network", "write"} in by.(:impure_call)

      refute Enum.any?(
               by.(:unknown_call),
               &match?({"each_unknown/1", "Argus.Tsv.encode/1", _}, &1)
             )
    end
  end

  describe "against the host's reading of the same tables" do
    # `Argus.EffectModel.classify/3` is generated from the facts the rules
    # join, and states the order of the tiers a second time: over the
    # calls of real modules the two give the same rows.
    test "every remote call and BIF is classified as Argus.EffectModel classifies it" do
      modules = [
        GenServer,
        :gen_server,
        :gen_statem,
        :timer,
        :logger_server,
        Logger.Formatter,
        Argus.Tsv
      ]

      # The staged facts are of the modules as the analyses read them.
      {:ok, facts} = Pipeline.extract(modules, extractors: [], inline_helpers: true)
      facts = TestFacts.decode(facts)
      staged = Calls.facts(modules)

      sites =
        for [id, caller, mod, name, arity] <- facts.remote_call ++ Map.get(facts, :bif_call, []),
            {mod, name, arity} not in [{":erlang", "apply", "2"}, {":erlang", "apply", "3"}],
            do: {id, caller, mod, name, String.to_integer(arity)}

      api = fn mod, name, arity -> "#{mod}.#{name}/#{arity}" end

      expected =
        Enum.group_by(
          sites,
          fn {_id, _caller, mod, name, arity} ->
            case Argus.EffectModel.classify(mod, name, arity) do
              {:impure, _category, _mode} -> :impure_call
              {:opaque, :protocol} -> :protocol_dispatch
              {:opaque, :dot_dispatch} -> :dispatch_call
              :unknown -> :unknown_call
              :pure -> :pure
            end
          end,
          fn {id, caller, mod, name, arity} ->
            case Argus.EffectModel.classify(mod, name, arity) do
              {:impure, category, mode} ->
                [id, caller, api.(mod, name, arity), to_string(category), to_string(mode)]

              :unknown ->
                [id, caller, api.(mod, name, arity), "#{mod}:#{name}/#{arity}"]

              _other ->
                [id, caller, api.(mod, name, arity)]
            end
          end
        )

      plain =
        MapSet.new(sites, fn {id, _caller, mod, name, arity} -> {id, api.(mod, name, arity)} end)

      for relation <- [:impure_call, :unknown_call, :protocol_dispatch, :dispatch_call] do
        want = expected |> Map.get(relation, []) |> Enum.sort()
        assert want != [], "no #{relation} among the modules' calls"

        # A row at a site for another callee is an apply's target or a
        # captured function's: not this comparison's.
        got = for [id, _caller, api | _] = row <- staged[relation], {id, api} in plain, do: row
        assert Enum.sort(got) == want
      end
    end
  end
end
