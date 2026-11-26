defmodule Argus.Test.Fixtures.RpcCaller do
  @moduledoc false

  def call_no_timeout(node, mod, func, args) do
    :rpc.call(node, mod, func, args)
  end

  def call_with_timeout(node, mod, func, args) do
    :rpc.call(node, mod, func, args, 5000)
  end

  def multicall(nodes, mod, func, args) do
    :rpc.multicall(nodes, mod, func, args)
  end
end

defmodule Argus.Test.Fixtures.GlobalRegisterModule do
  @moduledoc false

  def register(name, pid) do
    :global.register_name(name, pid)
  end

  def register_with_resolve(name, pid) do
    :global.register_name(name, pid, &:global.random_exit_name/3)
  end
end

defmodule Argus.Test.Fixtures.GlobalLockModule do
  @moduledoc false

  # :global.set_lock/2 — defaults to :infinity retries → blocking.
  def lock_default(key, nodes), do: :global.set_lock({key, self()}, nodes)

  # :global.set_lock/3 with explicit 0 retries → non-blocking.
  def try_lock_once(key, nodes), do: :global.set_lock({key, self()}, nodes, 0)

  # :global.set_lock/3 with explicit infinity retries → blocking.
  def lock_infinity(key, nodes), do: :global.set_lock({key, self()}, nodes, :infinity)

  # :global.set_lock/3 with positive integer retries → blocking with backoff.
  def lock_with_retries(key, nodes), do: :global.set_lock({key, self()}, nodes, 5)

  def trans_default(key, fun), do: :global.trans({key, self()}, fun)

  def trans_zero_retries(key, fun, nodes),
    do: :global.trans({key, self()}, fun, nodes, 0)

  def del(key, nodes), do: :global.del_lock({key, self()}, nodes)
  def whereis(name), do: :global.whereis_name(name)
end

defmodule Argus.Test.Fixtures.NodeOperationsModule do
  @moduledoc false

  def connect(node), do: Node.connect(node)
  def disconnect(node), do: Node.disconnect(node)
  def ping(node), do: Node.ping(node)
  def list_nodes, do: Node.list()
  def spawn_there(node), do: Node.spawn(node, fn -> :ok end)
  def spawn_mfa_there(node), do: Node.spawn_link(node, __MODULE__, :ping, [node])
  def spawn_opt_there(node), do: Node.spawn(node, __MODULE__, :ping, [node], [:monitor])
  def spawn_here, do: spawn(fn -> :ok end)
end

defmodule Argus.Test.Fixtures.MnesiaModule do
  @moduledoc false

  def read_in_transaction(table, key) do
    :mnesia.transaction(fn -> :mnesia.read(table, key) end)
  end

  def read_outside_transaction(table, key) do
    :mnesia.read(table, key)
  end

  def dirty_read(table, key) do
    :mnesia.dirty_read(table, key)
  end

  def write(table, record) do
    :mnesia.write(table, record, :write)
  end
end

defmodule Argus.Test.Fixtures.RpcInInit do
  @moduledoc false
  use GenServer

  def start_link(node), do: GenServer.start_link(__MODULE__, node)

  # RPC during init/1 blocks supervisor startup — flagged.
  @impl true
  def init(node) do
    peers = :rpc.call(node, Node, :list, [])
    {:ok, peers}
  end

  @impl true
  def handle_call(:get, _from, state), do: {:reply, state, state}
end

defmodule Argus.Test.Fixtures.RpcViaHelperInInit do
  @moduledoc false
  use GenServer

  def start_link(node), do: GenServer.start_link(__MODULE__, node)

  # The rpc is in a helper init/1 calls on its own stack: it holds the
  # supervisor's start as one in init/1 does, and is startup's finding.
  @impl true
  def init(node), do: {:ok, fetch(node)}

  # The rpc in a process init/1 starts runs in that process, not init's.
  @impl true
  def handle_call(:refresh, _from, node) do
    spawn(fn -> fetch_later(node) end)
    {:reply, :ok, node}
  end

  # Each helper answers for an unreachable peer, so it is a function of its
  # own: one that only forwarded to the rpc would be read at its caller.
  defp fetch(node) do
    case :rpc.call(node, :peer_directory, :peers, []) do
      {:badrpc, _reason} -> []
      peers -> peers
    end
  end

  defp fetch_later(node) do
    case :rpc.call(node, :peer_directory, :refresh, []) do
      {:badrpc, _reason} -> :ok
      refreshed -> refreshed
    end
  end
end

defmodule Argus.Test.Fixtures.RpcSpawnedFromInit do
  @moduledoc false
  use GenServer

  def start_link(node), do: GenServer.start_link(__MODULE__, node)

  # The rpc runs in a process init/1 starts: the start does not wait on it.
  @impl true
  def init(node) do
    spawn(fn -> announce(node) end)
    {:ok, node}
  end

  @impl true
  def handle_call(:get, _from, state), do: {:reply, state, state}

  defp announce(node), do: :rpc.call(node, :peer_directory, :announce, [node()])
end

defmodule Argus.Test.Fixtures.PlainInit do
  @moduledoc false

  # Not a behaviour module: this init/1 is an ordinary function that
  # nothing calls at supervisor start time — must NOT be flagged.
  def init(node) do
    :rpc.call(node, Node, :list, [])
  end
end

defmodule Argus.Test.Fixtures.NodeMonitorServer do
  @moduledoc false
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  # monitor_nodes is a subscription flag, not a connection attempt —
  # non-blocking, must NOT be flagged in init.
  @impl true
  def init(_opts) do
    :net_kernel.monitor_nodes(true)
    {:ok, %{}}
  end

  @impl true
  def handle_info({:nodeup, _node}, state), do: {:noreply, state}
  def handle_info({:nodedown, _node}, state), do: {:noreply, state}
end

defmodule Argus.Test.Fixtures.SpawnThereInInit do
  @moduledoc false
  use GenServer

  def start_link(node), do: GenServer.start_link(__MODULE__, node)

  # A spawn on another node waits for that node's reply.
  @impl true
  def init(node) do
    pid = Node.spawn(node, fn -> :ok end)
    {:ok, pid}
  end
end

defmodule Argus.Test.Fixtures.SpawnHereInInit do
  @moduledoc false
  use GenServer

  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

  @impl true
  def init(arg) do
    pid = spawn(fn -> arg end)
    {:ok, pid}
  end
end

defmodule Argus.Test.Fixtures.ConnectInInit do
  @moduledoc false
  use GenServer

  def start_link(node), do: GenServer.start_link(__MODULE__, node)

  # Node.connect attempts a connection — blocking, flagged in init.
  @impl true
  def init(node) do
    true = Node.connect(node)
    {:ok, node}
  end

  @impl true
  def handle_call(:get, _from, state), do: {:reply, state, state}
end

defmodule Argus.Test.Fixtures.RpcInCallback do
  @moduledoc false
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl true
  def init(opts), do: {:ok, opts}

  # RPC inside handle_call stacks the RPC timeout inside the caller's
  # GenServer.call timeout — flagged.
  @impl true
  def handle_call({:fetch, node}, _from, state) do
    {:reply, :rpc.call(node, Node, :list, []), state}
  end
end

defmodule Argus.Test.Fixtures.RpcViaHelperCallback do
  @moduledoc false
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl true
  def init(opts), do: {:ok, opts}

  # The RPC is one hop away, in a private helper. rpc_in_genserver_callback
  # deliberately reports only RPCs *directly* in a callback — the transitive
  # form was removed because call_reachable through a guarded dispatcher
  # produced only false positives on the corpus. The RPC site is still
  # surfaced by rpc_without_timeout. The helper answers for an unreachable
  # peer, so it is a function of its own, a hop from the callback: one that
  # only forwarded to the rpc would be read in the callback.
  @impl true
  def handle_call({:fetch, node}, _from, state) do
    {:reply, do_fetch(node), state}
  end

  defp do_fetch(node) do
    case :rpc.call(node, :peer_directory, :peers, []) do
      {:badrpc, _reason} -> []
      peers -> peers
    end
  end
end

defmodule Argus.Test.Fixtures.GlobalLockInInit do
  @moduledoc false
  use GenServer

  def start_link(key), do: GenServer.start_link(__MODULE__, key)

  # init/1 reaches a blocking :global lock through a helper: startup's
  # finding, not also blocking's.
  @impl true
  def init(key) do
    lock(key)
    {:ok, key}
  end

  defp lock(key), do: :global.set_lock({key, self()}, [node()])
end

defmodule Argus.Test.Fixtures.RpcQuickTargets do
  @moduledoc false

  # Each remote function answers without waiting on anything: on a
  # connected peer the call returns, and a peer that goes away is noticed
  # within net_ticktime. None needs a deadline.
  def alive?(node, pid), do: :rpc.call(node, Process, :alive?, [pid])
  def sessions(node), do: :rpc.call(node, :ets, :tab2list, [:sessions])
  def loaded?(node), do: :rpc.call(node, :code, :is_loaded, [__MODULE__])
  def alive_everywhere(nodes, pid), do: :erpc.multicall(nodes, Process, :alive?, [pid])

  # Livebook's ZTA.LivebookTeams shape: an ETS write on a key, an exit
  # signal. Neither waits on another process.
  def forget(node, table, key), do: :erpc.call(node, :ets, :delete, [table, key])
  def bump(node, table, key), do: :rpc.call(node, :ets, :update_counter, [table, key, 1])
  def stop(node, pid), do: :erpc.call(node, :erlang, :exit, [pid, :kill])

  # The same call to a function that can wait: flagged. So is a match
  # spec over a table, which can run long on a large one.
  def lookup(node, key), do: :rpc.call(node, :peer_directory, :lookup, [key])
  def scan(node, table), do: :rpc.call(node, :ets, :select, [table, [{:_, [], [:"$_"]}]])
end

defmodule Argus.Test.Fixtures.RpcSelfBounded do
  @moduledoc false

  # Swarm's Tracker shape: which_applications/0 waits at most
  # gen_server's default five seconds on the application controller, so
  # the rpc answers within them. Quiet.
  def apps(node), do: :rpc.call(node, :application, :which_applications, [])
  def started(node), do: :erpc.call(node, Application, :started_applications, [])

  # With a timeout of the caller's, which may be :infinity: flagged.
  def apps_within(node, timeout),
    do: :rpc.call(node, :application, :which_applications, [timeout])
end

defmodule Argus.Test.Fixtures.RpcClosures do
  @moduledoc false

  # A closure runs on the peer only where this version of the module is
  # loaded, so its body is the code that runs: judged by what it calls.

  # Req's Utils.encode_form_part/2 shape: a file's size, read on the
  # node that holds it. Quiet.
  def size(node, path), do: :erpc.call(node, fn -> File.stat!(path).size end)

  # An ETS read and arithmetic; a helper of this module; calls with a
  # timeout of their own (GenServer.call/2's is five seconds). Quiet.
  def count(node, table), do: :erpc.call(node, fn -> :ets.info(table, :size) + 1 end)
  def local(node, key), do: :erpc.call(node, fn -> pick(key) end)
  def ping(node, server), do: :erpc.call(node, fn -> GenServer.call(server, :ping, 1_000) end)
  def ping_default(node, server), do: :erpc.call(node, fn -> GenServer.call(server, :ping) end)

  # Each can wait forever: flagged.
  def ping_forever(node, server),
    do: :erpc.call(node, fn -> GenServer.call(server, :ping, :infinity) end)

  def await(node), do: :erpc.call(node, fn -> receive(do: (msg -> msg)) end)
  def other_module(node, key), do: :erpc.call(node, fn -> __MODULE__.Directory.get(key) end)
  def handed(node, fun), do: :erpc.call(node, fun)

  # A function of this module named by M and F: the peer runs whatever it
  # has loaded under that name, pure here or not. Flagged.
  def named(node, key), do: :rpc.call(node, __MODULE__, :pick, [key])

  def pick(key), do: Map.get(%{a: 1}, key)

  defmodule Directory do
    @moduledoc false

    # Pure here; run by name on the peer.
    def get(key), do: Map.get(%{a: 1}, key)
  end
end

defmodule Argus.Test.Fixtures.RpcCollectors do
  @moduledoc false

  # Each waits for an answer with no timeout: flagged.
  def block(node), do: :rpc.block_call(node, :peer_directory, :peers, [])
  def collect(key), do: :rpc.yield(key)
  def await(req), do: :erpc.receive_response(req)

  # Each has a timeout, or does not wait: quiet.
  def block_bounded(node), do: :rpc.block_call(node, :peer_directory, :peers, [], 5000)
  def collect_bounded(key), do: :rpc.nb_yield(key, 5000)
  def poll(key), do: :rpc.nb_yield(key)
  def await_bounded(req), do: :erpc.receive_response(req, 5000)
end

defmodule Argus.Test.Fixtures.RpcTimeoutParam do
  @moduledoc false

  # remote/4 calls remote/5 with :infinity: every call through it waits
  # forever. Flagged, with remote/4 as the caller.
  def remote(node, mod, fun, args, timeout \\ :infinity),
    do: :rpc.call(node, mod, fun, args, timeout)

  # Every caller passes a bound: quiet.
  def bounded(node, mod, fun, args, timeout \\ 5000),
    do: :rpc.call(node, mod, fun, args, timeout)

  def lookup(node, key), do: bounded(node, :peer_directory, :lookup, [key], 1000)
end
