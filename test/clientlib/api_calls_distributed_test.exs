defmodule Argus.Clientlib.ApiCalls.DistributedTest do
  use ExUnit.Case, async: true

  alias Argus.Test.Calls

  defp disassemble(mod) do
    {:ok, data} = BeamSpy.BeamFile.disassemble(to_string(:code.which(mod)))
    data
  end

  # A relation's rows for a module, by function: the instruction id is
  # matched against its function rather than spelled, since its index
  # moves with the compiler.
  defp sites(mod, relation) do
    mod
    |> disassemble()
    |> Calls.facts()
    |> Map.get(relation, [])
    |> Enum.map(fn [id, func | rest] ->
      assert id =~ ~r/^#{Regex.escape(func)}#\d+$/
      [func |> String.split(":") |> List.last() | rest]
    end)
    |> Enum.sort()
  end

  # One module of every timeout shape, compiled once.
  setup_all do
    [{_mod, bin}] =
      Code.compile_string("""
      defmodule Argus.DistributedTest.Timeouts do
        def rpc4(n, a), do: :rpc.call(n, M, :f, a)
        def rpc5(n, a), do: :rpc.call(n, M, :f, a, 5000)
        def erpc4(n, a), do: :erpc.call(n, M, :f, a)
        def erpc5(n, a), do: :erpc.call(n, M, :f, a, 7000)
        def erpc2(n, f), do: :erpc.call(n, f)
        def erpc3(n, f), do: :erpc.call(n, f, 3000)
        def emulti4(ns, a), do: :erpc.multicall(ns, M, :f, a)
        def emulti3(ns, f), do: :erpc.multicall(ns, f, 2000)
        def rmulti_nodes(ns, a), do: :rpc.multicall(ns, M, :f, a)
        def rmulti_timeout(a), do: :rpc.multicall(M, :f, a, 4000)
        def rmulti_list(f, a), do: :rpc.multicall([:a@h], M, f, a)
        def rmulti_args(ns, m, f), do: :rpc.multicall(ns, m, f, [1])
        def rmulti_module(f, a, t), do: :rpc.multicall(M, f, a, t)
        def rmulti_unknown(w, x, y, z), do: :rpc.multicall(w, x, y, z)
        def multi3(ns), do: GenServer.multi_call(ns, Srv, :ping)
        def multi4(ns), do: GenServer.multi_call(ns, Srv, :ping, 900)
        def dirty(s), do: :gen_statem.call(s, :ping, {:dirty_timeout, 800})
        def block4(n), do: :rpc.block_call(n, Cache, :get, [])
        def block5(n), do: :rpc.block_call(n, Cache, :get, [], 900)
        def yield1(key), do: :rpc.yield(key)
        def nb_yield2(key), do: :rpc.nb_yield(key, :infinity)
        def recv1(req), do: :erpc.receive_response(req)
        def recv2(req), do: :erpc.receive_response(req, 600)
        def alive(n, pid), do: :rpc.call(n, Process, :alive?, [pid])
        def tab(n), do: :rpc.call(n, :ets, :tab2list, [:t])
        def mc3(), do: :rpc.multicall(:ets, :lookup, [:t, :k])
        def mc4t(), do: :rpc.multicall(:ets, :lookup, [:t, :k], 100)
        def mcnodes(ns), do: :rpc.multicall(ns, :ets, :lookup, [:t, :k])
        def remote(n, m, f, a, timeout \\\\ :infinity), do: :rpc.call(n, m, f, a, timeout)
        def apps(n), do: :rpc.call(n, :application, :which_applications, [])
        def apps_within(n, t), do: :rpc.call(n, :application, :which_applications, [t])
        def pair(n), do: :erpc.call(n, :ets, :lookup, [:t, :k])
        def mc3_none(), do: :rpc.multicall(:erlang, :node, [])
      end
      """)

    facts = Calls.facts(bin)
    short = fn func -> func |> String.split(":") |> List.last() end

    %{
      rpc: Map.new(facts[:rpc_call], fn [_id, func, v, t] -> {short.(func), {v, t}} end),
      target:
        Map.new(facts[:rpc_call], fn [id, func, _v, _t] ->
          [target] = for [^id, target] <- facts[:rpc_target], do: target
          {short.(func), target}
        end),
      arity:
        Map.new(facts[:rpc_arity], fn [id, n] ->
          [func] = for [^id, func, _, _] <- facts[:rpc_call], do: func
          {short.(func), n}
        end),
      sync:
        Map.new(facts[:sync_call_timeout], fn [func, callee, t] ->
          {short.(func), {callee, t}}
        end)
    }
  end

  describe "extract/1 — timeouts at the signatures' positions" do
    test "rpc and erpc wait forever unless they name a timeout", %{rpc: rpc} do
      assert rpc["rpc4/2"] == {"rpc", {:forever}}
      assert rpc["rpc5/2"] == {"rpc", {:ms, 5000}}
      assert rpc["erpc4/2"] == {"erpc", {:forever}}
      assert rpc["erpc5/2"] == {"erpc", {:ms, 7000}}
      assert rpc["erpc2/2"] == {"erpc", {:forever}}
      assert rpc["erpc3/2"] == {"erpc", {:ms, 3000}}
      assert rpc["emulti4/2"] == {"erpc_multicall", {:forever}}
      assert rpc["emulti3/2"] == {"erpc_multicall", {:ms, 2000}}
    end

    test "rpc:multicall/4 is told apart by any argument that tells", ctx do
      %{rpc: rpc, target: target} = ctx

      # multicall(Nodes, M, F, A) waits forever: a function name third, a
      # node list first, an argument list fourth.
      assert rpc["rmulti_nodes/2"] == {"multicall", {:forever}}
      assert rpc["rmulti_list/2"] == {"multicall", {:forever}}
      assert rpc["rmulti_args/3"] == {"multicall", {:forever}}

      # multicall(M, F, A, Timeout): a timeout fourth, or a module first.
      assert rpc["rmulti_timeout/1"] == {"multicall", {:ms, 4000}}
      assert rpc["rmulti_module/3"] == {"multicall", {:param, 2}}

      # Four parameters say neither: how long it waits, what it runs and
      # which parameter is a timeout are unknown, and its argument list is
      # never taken for one.
      assert rpc["rmulti_unknown/4"] == {"multicall", {:unread}}
      assert target["rmulti_unknown/4"] == {:dynamic}
    end

    test "block_call, yield and receive_response wait forever without a timeout", %{rpc: rpc} do
      assert rpc["block4/1"] == {"block_call", {:forever}}
      assert rpc["block5/1"] == {"block_call", {:ms, 900}}
      assert rpc["yield1/1"] == {"yield", {:forever}}
      assert rpc["nb_yield2/1"] == {"nb_yield", {:forever}}
      assert rpc["recv1/1"] == {"erpc_receive", {:forever}}
      assert rpc["recv2/1"] == {"erpc_receive", {:ms, 600}}
    end

    test "a timeout that is a parameter says which one", %{rpc: rpc} do
      assert rpc["remote/5"] == {"rpc", {:param, 4}}

      assert for({func, {_variant, {:param, _}}} <- rpc, do: func) |> Enum.sort() ==
               ["remote/5", "rmulti_module/3"]
    end
  end

  describe "extract/1 — the remote function an rpc runs" do
    test "is read from the M and F arguments", %{target: target} do
      assert target["alive/2"] == {:named, "Process", "alive?"}
      assert target["tab/1"] == {:named, ":ets", "tab2list"}
      assert target["block4/1"] == {:named, "Cache", "get"}
      assert target["erpc4/2"] == {:named, "M", "f"}
    end

    test "multicall's M and F move with its nodes argument", %{target: target} do
      assert target["mc3/0"] == {:named, ":ets", "lookup"}
      assert target["mc4t/0"] == {:named, ":ets", "lookup"}
      assert target["mcnodes/1"] == {:named, ":ets", "lookup"}
      assert target["rmulti_nodes/2"] == {:named, "M", "f"}
    end

    test "a fun, a parameter, or an answer asked for elsewhere", %{target: target} do
      assert target["erpc2/2"] == {:fun}
      assert target["emulti3/2"] == {:fun}
      assert target["remote/5"] == {:dynamic}
      assert target["yield1/1"] == {:dynamic}
      assert target["recv1/1"] == {:dynamic}
    end
  end

  describe "extract/1 — how many arguments the remote function gets" do
    test "is the length of a list known whole", %{arity: arity} do
      assert arity["apps/1"] == "0"
      assert arity["pair/1"] == "2"
      assert arity["tab/1"] == "1"
      assert arity["block4/1"] == "0"
      assert arity["mc3_none/0"] == "0"
      assert arity["mc4t/0"] == "2"
      assert arity["mcnodes/1"] == "2"
    end

    # [t] and [t | rest] both read as [:dynamic]: a list holding an
    # unknown has no length here.
    test "a list holding an unknown, a parameter, a fun, or no target has none",
         %{arity: arity} do
      for func <- ~w(apps_within/2 alive/2 erpc4/2 remote/5 erpc2/2 emulti3/2 yield1/1 recv1/1) do
        refute Map.has_key?(arity, func), func
      end
    end
  end

  describe "extract/1 — synchronous call timeouts" do
    test "multi_call names its server second and its timeout fourth", %{sync: sync} do
      assert sync["multi3/1"] == {"Srv", {:forever}}
      assert sync["multi4/1"] == {"Srv", {:ms, 900}}
    end

    test "a gen_statem dirty timeout is its timeout", %{sync: sync} do
      assert {_, {:ms, 800}} = sync["dirty/1"]
    end
  end

  describe "extract/1 — :global synchronization" do
    test "each lock, transaction and lookup with its retries and node list" do
      assert sites(Argus.Test.Fixtures.GlobalLockModule, :global_operation) == [
               # del_lock never waits.
               ["del/2", "del_lock", {:once}, {:unknown}],
               # set_lock/2 and trans/2 leave out their retries, which
               # default to infinity; trans/2 its node list too, which is
               # every known node.
               ["lock_default/2", "set_lock", {:until_granted}, {:unknown}],
               ["lock_infinity/2", "set_lock", {:until_granted}, {:unknown}],
               ["lock_with_retries/2", "set_lock", {:times, "5"}, {:unknown}],
               ["trans_default/2", "trans", {:until_granted}, {:cluster}],
               # Zero retries is one attempt that does not block.
               ["trans_zero_retries/3", "trans", {:once}, {:unknown}],
               ["try_lock_once/2", "set_lock", {:once}, {:unknown}],
               # A lookup takes no node list.
               ["whereis/1", "whereis_name", {:once}, {:none}]
             ]
    end
  end

  describe "extract/1 — :global node lists" do
    setup do
      facts = Calls.facts(disassemble(Argus.Test.Fixtures.GlobalNodes.Shapes))

      nodes =
        for [_id, func, op, _retries, nodes] <- facts[:global_operation],
            do: {func |> String.split(":") |> List.last(), op, nodes}

      %{nodes: nodes}
    end

    test "a list of only the local node is local", %{nodes: nodes} do
      assert {"local/1", "set_lock", {:local}} in nodes
      assert {"local_self/1", "set_lock", {:local}} in nodes
      assert {"this/1", "set_lock", {:local}} in nodes
      assert {"trans_local/2", "trans", {:local}} in nodes
    end

    test "a list holding the connected nodes is cluster", %{nodes: nodes} do
      assert {"cluster/1", "set_lock", {:cluster}} in nodes
      assert {"nodes_only/1", "set_lock", {:cluster}} in nodes
      assert {"erl_nodes/1", "set_lock", {:cluster}} in nodes
      assert {"appended/1", "set_lock", {:cluster}} in nodes
      assert {"trans_cluster/2", "trans", {:cluster}} in nodes
    end

    test "a list held in a variable is read where it was built", %{nodes: nodes} do
      assert {"held/1", "set_lock", {:cluster}} in nodes
      assert {"held/1", "del_lock", {:cluster}} in nodes
    end

    test "an omitted list means every known node", %{nodes: nodes} do
      assert {"default/1", "set_lock", {:cluster}} in nodes
      assert {"trans_default/2", "trans", {:cluster}} in nodes
    end

    test "a list the bytecode does not show is unknown", %{nodes: nodes} do
      assert {"arg/2", "set_lock", {:unknown}} in nodes
      assert {"cons_arg/2", "set_lock", {:unknown}} in nodes
      assert {"named/1", "set_lock", {:unknown}} in nodes
    end
  end

  describe "extract/1 — global registration" do
    test "each register_name with its name and arity" do
      assert sites(Argus.Test.Fixtures.GlobalRegisterModule, :global_register) == [
               ["register/2", "dynamic", "2"],
               ["register_with_resolve/2", "dynamic", "3"]
             ]
    end
  end

  describe "extract/1 — node operations" do
    test "connect, disconnect, ping and a spawn on another node, as Elixir compiles them" do
      # Node.spawn and Node.spawn_link compile to the :erlang spawns that
      # take a node; Node.list/0 to :erlang.nodes/0, which asks no node,
      # and a local spawn names none.
      assert sites(Argus.Test.Fixtures.NodeOperationsModule, :node_operation) == [
               ["connect/1", "connect"],
               ["disconnect/1", "disconnect"],
               ["ping/1", "ping"],
               ["spawn_mfa_there/1", "spawn_link"],
               ["spawn_opt_there/1", "spawn_opt"],
               ["spawn_there/1", "spawn"]
             ]
    end
  end

  describe "extract/1 — distributed stores" do
    test "each :mnesia operation, in a transaction's closure or not" do
      assert sites(Argus.Test.Fixtures.MnesiaModule, :distributed_store_operation) == [
               ["-read_in_transaction/2-fun-0-/2", "mnesia", "read"],
               ["dirty_read/2", "mnesia", "dirty_read"],
               ["read_in_transaction/2", "mnesia", "transaction"],
               ["read_outside_transaction/2", "mnesia", "read"],
               ["write/2", "mnesia", "write"]
             ]
    end
  end
end
