defmodule Argus.Test.Fixtures.CheckThenAct do
  @moduledoc """
  Fixtures for the lookup-then-start race (`races.registry_race`),
  the read-then-write race (`races.ets_check_then_act`) and its Mnesia twin
  (`races.mnesia_check_then_act`). The paper's own examples are Erlang, in
  `test/fixtures/erl/`.

  Behaviours are bare `@behaviour` attributes, as in `RequestSurface`.
  The positives are plain modules or many-instance callbacks; the quiet
  neighbours take the loser's outcome, or run in one process only.
  """

  # ── Lookup, then start ───────────────────────────────────────────

  defmodule WhereisThenStart do
    @moduledoc "A plain API: whereis, then a named start, in every caller's process."
    def ensure(name) do
      case Process.whereis(name) do
        nil ->
          {:ok, pid} = GenServer.start_link(__MODULE__, [], name: name)
          pid

        pid ->
          pid
      end
    end

    def init(state), do: {:ok, state}
  end

  defmodule NestedDecision do
    @moduledoc "A start decided by a test that the lookup's test decides in turn."
    def ensure(name) do
      case Process.whereis(name) do
        nil ->
          case :persistent_term.get(:enabled, false) do
            true -> GenServer.start_link(__MODULE__, [], name: name)
            false -> :disabled
          end

        pid ->
          {:ok, pid}
      end
    end

    def init(state), do: {:ok, state}
  end

  defmodule LookupThenStartChild do
    @moduledoc "Registry.lookup, then DynamicSupervisor.start_child, the result returned untaken."
    def get_or_start(key) do
      case Registry.lookup(MyRegistry, key) do
        [{pid, _}] -> {:ok, pid}
        [] -> DynamicSupervisor.start_child(MySup, {Worker, key})
      end
    end
  end

  defmodule WhereisThenRegister do
    @moduledoc "whereis of a literal name, then register of the same literal."
    def claim do
      if Process.whereis(:leader) == nil do
        Process.register(self(), :leader)
      end
    end
  end

  defmodule ManyInstances do
    @moduledoc "A LiveView doing it: one process per socket."
    @behaviour Phoenix.LiveView

    def handle_event(_event, %{"room" => room}, socket) do
      case Registry.lookup(RoomRegistry, room) do
        [] -> DynamicSupervisor.start_child(RoomSup, {Room, room})
        [{pid, _}] -> {:ok, pid}
      end

      {:noreply, socket}
    end
  end

  defmodule LaterClauseName do
    @moduledoc "The racing clause is not the first: its parameters must survive the first clause's return."
    def ensure(:skip, _name), do: :skipped

    def ensure(_mode, name) do
      case Process.whereis(name) do
        nil ->
          {:ok, pid} = GenServer.start_link(__MODULE__, [], name: name)
          pid

        pid ->
          pid
      end
    end

    def init(state), do: {:ok, state}
  end

  defmodule AgentWhereisThenStart do
    @moduledoc "tesla#768's shape spelled with an Agent: whereis, then a named Agent start."
    def set(fun) do
      case Process.whereis(__MODULE__) do
        nil -> Agent.start_link(fn -> fun end, name: __MODULE__)
        pid -> Agent.update(pid, fn _ -> fun end)
      end
    end
  end

  # ── Across functions ─────────────────────────────────────────────

  defmodule LookupHelper do
    @moduledoc """
    The lookup sits in a helper that returns it; the decision is in the
    caller. The helper takes only an atom, which keeps it a function of its
    own: one that only forwarded to the lookup would be read at its caller.
    """
    def ensure(name) do
      case lookup(name) do
        nil -> GenServer.start_link(__MODULE__, [], name: name)
        pid -> {:ok, pid}
      end
    end

    defp lookup(name) when is_atom(name), do: Process.whereis(name)

    def init(state), do: {:ok, state}
  end

  defmodule PredicateHelper do
    @moduledoc """
    Primer's retry: the lookup sits in a predicate that answers whether
    the name is taken (`!= []`), and the caller starts on false.
    """
    def retry(key) do
      if running?(key) do
        {:error, :busy}
      else
        {:ok, _} = DynamicSupervisor.start_child(MySup, {Worker, key})
        :ok
      end
    end

    def running?(key), do: Registry.lookup(MyRegistry, key) != []
  end

  defmodule PredicateThenStartHelper do
    @moduledoc "PredicateHelper with the start behind the worker's own start/1, as Primer has it."
    def retry(key) do
      if running?(key), do: {:error, :busy}, else: start(key)
    end

    def running?(key), do: Registry.lookup(MyRegistry, key) != []

    def start(key) do
      {:ok, _} = DynamicSupervisor.start_child(MySup, {Worker, key})
      :ok
    end
  end

  defmodule ViaWhereisThenStartChild do
    @moduledoc "GenServer.whereis of a {:via, Registry, ...} name, then a start_child."
    def ensure(key) do
      case GenServer.whereis({:via, Registry, {MyRegistry, key}}) do
        nil -> DynamicSupervisor.start_child(MySup, {Worker, key})
        pid -> {:ok, pid}
      end
    end
  end

  defmodule LocalWhereisThenStart do
    @moduledoc "GenServer.whereis of a local name, then a named start of it."
    def ensure(name) do
      case GenServer.whereis(name) do
        nil -> GenServer.start_link(__MODULE__, [], name: name)
        pid -> {:ok, pid}
      end
    end

    def init(state), do: {:ok, state}
  end

  defmodule StartHelper do
    @moduledoc "The decision calls a helper that starts the named process."
    def ensure(name) do
      case Process.whereis(name) do
        nil -> start(name)
        pid -> {:ok, pid}
      end
    end

    defp start(name) do
      {:ok, pid} = GenServer.start_link(__MODULE__, [], name: name)
      {:ok, pid}
    end

    def init(state), do: {:ok, state}
  end

  defmodule DispatchHelper do
    @moduledoc "The lookup's result is an argument, and a multi-clause helper dispatches on it."
    def ensure(name), do: do_ensure(Process.whereis(name), name)

    defp do_ensure(nil, name), do: GenServer.start_link(__MODULE__, [], name: name)
    defp do_ensure(pid, _name), do: {:ok, pid}

    def init(state), do: {:ok, state}
  end

  defmodule NameDirectory do
    @moduledoc "A lookup helper in its own module."
    def whereis(name), do: Process.whereis(name)
  end

  defmodule NameStarter do
    @moduledoc "A start helper in its own module."
    def start(name), do: GenServer.start_link(__MODULE__, [], name: name)

    def init(state), do: {:ok, state}
  end

  defmodule AcrossModules do
    @moduledoc "The lookup and the start live in two other modules; they meet here."
    def ensure(name) do
      if NameDirectory.whereis(name) == nil do
        NameStarter.start(name)
      end
    end
  end

  defmodule UnregisterIfPresent do
    @moduledoc "whereis, then unregister: the name can go between the two."
    def release(name) do
      if Process.whereis(name) != nil do
        Process.unregister(name)
      end
    end
  end

  defmodule RegisterIfUnlisted do
    @moduledoc "Process.registered/0 decides a register: every name at once."
    def claim(name) do
      unless name in Process.registered() do
        Process.register(self(), name)
      end
    end
  end

  defmodule HelperTakesLoser do
    @moduledoc "The start helper takes {:error, {:already_started, pid}}."
    def ensure(name) do
      case Process.whereis(name) do
        nil -> start(name)
        pid -> {:ok, pid}
      end
    end

    defp start(name) do
      case GenServer.start_link(__MODULE__, [], name: name) do
        {:ok, pid} -> {:ok, pid}
        {:error, {:already_started, pid}} -> {:ok, pid}
      end
    end

    def init(state), do: {:ok, state}
  end

  defmodule HelperOtherName do
    @moduledoc "The helper starts a different name than the one looked up."
    def ensure(name) do
      case Process.whereis(name) do
        nil -> start(:somebody_else)
        pid -> {:ok, pid}
      end
    end

    defp start(name), do: GenServer.start_link(__MODULE__, [], name: name)

    def init(state), do: {:ok, state}
  end

  defmodule UnregisterRescued do
    @moduledoc "unregister's ArgumentError is the loser's outcome, and it is rescued."
    def release(name) do
      if Process.whereis(name) != nil do
        Process.unregister(name)
      end
    rescue
      ArgumentError -> :already_gone
    end
  end

  # ── Quiet neighbours ─────────────────────────────────────────────

  defmodule HandlesAlreadyStarted do
    @moduledoc "The loser's outcome is taken: {:error, {:already_started, pid}} becomes {:ok, pid}."
    def get_or_start(key) do
      case Registry.lookup(MyRegistry, key) do
        [{pid, _}] ->
          {:ok, pid}

        [] ->
          case DynamicSupervisor.start_child(MySup, {Worker, key}) do
            {:ok, pid} -> {:ok, pid}
            {:error, {:already_started, pid}} -> {:ok, pid}
          end
      end
    end
  end

  defmodule AgentHandlesAlreadyStarted do
    @moduledoc "The named Agent start's loser takes the winner's pid."
    def set(fun) do
      case Process.whereis(__MODULE__) do
        nil ->
          case Agent.start_link(fn -> fun end, name: __MODULE__) do
            {:ok, pid} -> pid
            {:error, {:already_started, pid}} -> pid
          end

        pid ->
          pid
      end
    end
  end

  defmodule HandlesAlreadyRegistered do
    @moduledoc "Registry.register's own answer is taken."
    def claim(key) do
      case Registry.lookup(MyRegistry, key) do
        [] ->
          case Registry.register(MyRegistry, key, nil) do
            {:ok, _} -> :mine
            {:error, {:already_registered, _}} -> :theirs
          end

        _ ->
          :theirs
      end
    end
  end

  defmodule CallerHandlesAlreadyStarted do
    @moduledoc "The helper returns the start; its caller takes the outcome."
    def get_or_start(key) do
      case start(key) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end
    end

    def start(key) do
      case Registry.lookup(MyRegistry, key) do
        [{pid, _}] -> {:ok, pid}
        [] -> DynamicSupervisor.start_child(MySup, {Worker, key})
      end
    end
  end

  defmodule OwnerSpawnsClaims do
    @moduledoc """
    The owner's handler hands each claim to a task: one task per call,
    and two can claim at once.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_cast({:claim, name}, state) do
      Task.start(fn -> claim(name) end)
      {:noreply, state}
    end

    defp claim(name) do
      case Process.whereis(name) do
        nil -> Process.register(self(), name)
        _pid -> :taken
      end
    end
  end

  defmodule OwnerSpawnsClaimer do
    @moduledoc "init/1 spawns one worker that makes the claim: one process."
    use GenServer

    def start_link(name), do: GenServer.start_link(__MODULE__, name, name: __MODULE__)

    @impl true
    def init(name) do
      pid = spawn_link(fn -> claim(name) end)
      {:ok, pid}
    end

    defp claim(name) do
      case Process.whereis(name) do
        nil -> Process.register(self(), name)
        _pid -> :taken
      end
    end
  end

  defmodule OwnerRegisters do
    @moduledoc "Only the owner's own callbacks reach the decision: one process."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call({:claim, name}, _from, state) do
      case Process.whereis(name) do
        nil -> Process.register(self(), name)
        _pid -> :taken
      end

      {:reply, :ok, state}
    end
  end

  defmodule LeaderOwner do
    @moduledoc """
    Only the owner's own callbacks decide on `:leader`: one process,
    unless another process claims the name too (`LeaderRival`).
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:lead, _from, state) do
      case Process.whereis(:leader) do
        nil -> Process.register(self(), :leader)
        _pid -> :taken
      end

      {:reply, :ok, state}
    end
  end

  defmodule LeaderRival do
    @moduledoc """
    A process of its own claiming `:leader` through two wrappers: the
    name reaches the register through the parameters of both. Two names
    pass through them, so the compiler cannot fold either into a literal.
    """
    def start, do: spawn(fn -> boot() end)

    defp boot, do: {take(:leader), take(:deputy)}
    defp take(name), do: claim_name(name)
    defp claim_name(name), do: Process.register(self(), name)
  end

  defmodule RescuesArgumentError do
    @moduledoc "register/2's ArgumentError is the loser's outcome, and it is rescued."
    def claim(name) do
      if Process.whereis(name) == nil do
        Process.register(self(), name)
      end
    rescue
      ArgumentError -> :theirs
    end
  end

  defmodule UncheckedWhereisThenStart do
    @moduledoc "No branch on the lookup: nothing decides the start."
    def start(name) do
      _ = Process.whereis(name)
      GenServer.start_link(__MODULE__, [], name: name)
    end

    def init(state), do: {:ok, state}
  end

  defmodule DifferentNames do
    @moduledoc "The lookup and the start name different processes."
    def start do
      if Process.whereis(:one) == nil do
        GenServer.start_link(__MODULE__, [], name: :two)
      end
    end

    def init(state), do: {:ok, state}
  end

  # ── Read, then write ─────────────────────────────────────────────

  defmodule PublicCache do
    @moduledoc "A public table, and an API that reads a key and inserts when it is absent."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:public_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def put_if_absent(key, value) do
      case :ets.lookup(:public_cache, key) do
        [] -> :ets.insert(:public_cache, {key, value})
        _ -> false
      end
    end
  end

  defmodule LaterBranchKey do
    @moduledoc "The write is in the last case branch, laid out after two returns."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:branch_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def bump(key, limit) do
      case :ets.lookup(:branch_cache, key) do
        [] -> :first
        [{_key, count}] when count >= limit -> :limited
        [{_key, count}] -> :ets.insert(:branch_cache, {key, count + 1})
      end
    end
  end

  defmodule InsertNewCache do
    @moduledoc "The atomic form: insert_new decides and writes at once."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:atomic_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def put_if_absent(key, value) do
      case :ets.lookup(:atomic_cache, key) do
        [] -> :ets.insert_new(:atomic_cache, {key, value})
        _ -> false
      end
    end
  end

  defmodule ProtectedOwnerOnly do
    @moduledoc "A protected table written only by its owner's callbacks: one writer."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:protected_cache, [:named_table, :protected, :set])
      {:ok, state}
    end

    @impl true
    def handle_call({:put_if_absent, key, value}, _from, state) do
      case :ets.lookup(:protected_cache, key) do
        [] -> :ets.insert(:protected_cache, {key, value})
        _ -> false
      end

      {:reply, :ok, state}
    end
  end

  defmodule SerializedSessionCache do
    @moduledoc """
    nerves_hub_web's CLISessionCache: a public table whose read-then-write
    runs in the owner's handle_call/3, so callers never interleave it. The
    other writers are the owner's own callbacks, and an exported clear/0
    nothing in the program calls (nerves_hub_web's tests do).
    """
    use GenServer

    @table :serialized_sessions

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]) do
      _ = :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
      Process.send_after(self(), :sweep, 60_000)
      {:ok, %{}}
    end

    def get_and_update(key, fun), do: GenServer.call(__MODULE__, {:get_and_update, key, fun})

    @impl true
    def handle_call({:get_and_update, key, fun}, _from, state) do
      case fun.(get(key)) do
        {return, {:put, session}} ->
          :ok = put(key, session)
          {:reply, return, state}

        {return, :noop} ->
          {:reply, return, state}
      end
    end

    @impl true
    def handle_info({:put, key, session}, state) do
      :ets.insert(@table, {key, session, session.expires_at})
      {:noreply, state}
    end

    def handle_info(:sweep, state) do
      now = System.system_time(:second)
      :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])
      Process.send_after(self(), :sweep, 60_000)
      {:noreply, state}
    end

    def put(key, session) do
      :ets.insert(@table, {key, session, session.expires_at})
      :ok
    end

    def get(key) do
      case :ets.lookup(@table, key) do
        [{^key, session, _expires_at}] -> {:ok, session}
        [] -> :error
      end
    end

    def clear do
      :ets.delete_all_objects(@table)
      :ok
    end
  end

  defmodule SessionAccounts do
    @moduledoc """
    SerializedSessionCache's client in the program, as nerves_hub_web's
    Accounts is CLISessionCache's: with it in view, clear/0 is a function
    no caller in the program calls, not API.
    """
    alias Argus.Test.Fixtures.CheckThenAct.SerializedSessionCache

    def confirm(token) do
      SerializedSessionCache.get_and_update(token, fn
        {:ok, session} -> {:ok, {:put, %{session | confirmed: true}}}
        :error -> {{:error, :not_found}, :noop}
      end)
    end

    def fetch(token), do: SerializedSessionCache.get(token)
  end

  defmodule SessionReaper do
    @moduledoc """
    A second process that deletes SerializedSessionCache's rows: a session
    it revokes between the owner's read and write is written back.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:revoke, key}, state) do
      :ets.delete(:serialized_sessions, key)
      {:noreply, state}
    end
  end

  defmodule SessionImporter do
    @moduledoc "A second process that inserts into SerializedSessionCache's table."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:import, key, session}, state) do
      :ets.insert(:serialized_sessions, {key, session, session.expires_at})
      {:noreply, state}
    end
  end

  defmodule SessionAdmin do
    @moduledoc """
    A module nothing in the program calls into, whose exported function
    clears SerializedSessionCache: API for callers outside the program.
    """
    alias Argus.Test.Fixtures.CheckThenAct.SerializedSessionCache

    def reset_all, do: SerializedSessionCache.clear()
  end

  defmodule SerializedTouch do
    @moduledoc """
    A session table whose owner stamps a session's last use in its own
    handle_call/3, reading the row and updating it with update_element:
    the one writer of an open session, bar a removal.
    """
    use GenServer

    @table :touched_sessions

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    def open(key), do: GenServer.call(__MODULE__, {:open, key})
    def touch(key, at), do: GenServer.call(__MODULE__, {:touch, key, at})

    @impl true
    def init([]) do
      _ = :ets.new(@table, [:named_table, :set, :public])
      {:ok, %{}}
    end

    @impl true
    def handle_call({:open, key}, _from, state),
      do: {:reply, :ets.insert_new(@table, {key, 0}), state}

    def handle_call({:touch, key, at}, _from, state) do
      case :ets.lookup(@table, key) do
        [{^key, last}] -> {:reply, :ets.update_element(@table, key, {2, max(last, at)}), state}
        [] -> {:reply, false, state}
      end
    end
  end

  defmodule TouchClient do
    @moduledoc "SerializedTouch's client in the program."
    alias Argus.Test.Fixtures.CheckThenAct.SerializedTouch

    def login(key), do: SerializedTouch.open(key)
    def seen(key), do: SerializedTouch.touch(key, System.system_time(:second))
  end

  defmodule TouchReaper do
    @moduledoc """
    A second process that deletes SerializedTouch's rows: whichever lands
    first, the session ends deleted.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:revoke, key}, state) do
      :ets.delete(:touched_sessions, key)
      {:noreply, state}
    end
  end

  defmodule TouchImporter do
    @moduledoc """
    A second process that writes SerializedTouch's rows whole: a stamp it
    writes between the owner's read and update is overwritten.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:import, key, at}, state) do
      :ets.insert(:touched_sessions, {key, at})
      {:noreply, state}
    end
  end

  defmodule SeedingOwner do
    @moduledoc """
    Creates the counters' table and seeds a row in its own init/1, before
    its supervisor starts SerializedCounter.
    """
    use GenServer

    def start_link(first), do: GenServer.start_link(__MODULE__, first, name: __MODULE__)

    @impl true
    def init(first) do
      :ets.new(:serialized_counts, [:named_table, :public])
      :ets.insert(:serialized_counts, {first, 0})
      {:ok, %{}}
    end
  end

  defmodule SerializedCounter do
    @moduledoc "Every bump serialized in its own handle_call/3: the only writer once it runs."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_call({:bump, k}, _from, state) do
      case :ets.lookup(:serialized_counts, k) do
        [{^k, n}] -> :ets.insert(:serialized_counts, {k, n + 1})
        [] -> :ets.insert(:serialized_counts, {k, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule VersionStamper do
    @moduledoc "Another process that writes a literal row of its own beside the counts."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:stamp, version}, state) do
      :ets.insert(:serialized_counts, {:__version__, version})
      {:noreply, state}
    end
  end

  defmodule CountsHandover do
    @moduledoc """
    Another process that sets the counts table's heir and hands the table
    on: it changes who owns the table, and no row (roux's
    `Database.give_away_table/3`).
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:hand_over, heir, owner}, state) do
      :ets.setopts(:serialized_counts, {:heir, heir, :counts})
      :ets.give_away(:serialized_counts, owner, :counts)
      {:noreply, state}
    end
  end

  defmodule CountImporter do
    @moduledoc "Another process that writes counts by key while the counter runs."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

    @impl true
    def init([]), do: {:ok, %{}}

    @impl true
    def handle_cast({:import, k, n}, state) do
      :ets.insert(:serialized_counts, {k, n})
      {:noreply, state}
    end
  end

  defmodule RecordTable do
    @moduledoc """
    A read-modify-write on a table of Elixir records, keyed by the
    record's second element (`keypos: 2`): the insert's key is the id,
    not the record's tag.
    """
    require Record
    Record.defrecord(:acct, id: nil, balance: 0)

    def start, do: :ets.new(:accts, [:named_table, :public, keypos: 2])

    def deposit(id, amount) do
      case :ets.lookup(:accts, id) do
        [acct(balance: balance)] -> :ets.insert(:accts, acct(id: id, balance: balance + amount))
        [] -> :ets.insert(:accts, acct(id: id, balance: amount))
      end
    end
  end

  defmodule MatchThenWrite do
    @moduledoc "A match on the key decides the write, as a lookup would."
    def start, do: :ets.new(:matched_counts, [:named_table, :public])

    def bump(k) do
      case :ets.match_object(:matched_counts, {k, :_}) do
        [{^k, n}] -> :ets.insert(:matched_counts, {k, n + 1})
        [] -> :ets.insert(:matched_counts, {k, 1})
      end
    end

    def owned_by(owner) do
      case :ets.match_object(:matched_counts, {:_, owner}) do
        [] -> :ets.insert(:matched_counts, {owner, 0})
        _ -> true
      end
    end
  end

  defmodule BroadwayCount do
    @moduledoc """
    A Broadway pipeline's processors run handle_message/3 many at a time:
    its read-then-write count loses updates to itself, as a request
    handler's would.
    """
    @behaviour Broadway

    def start_link(_opts) do
      :ets.new(:broadway_counts, [:named_table, :public, :set])
      {:ok, self()}
    end

    @impl true
    def handle_message(_processor, message, _context) do
      case :ets.lookup(:broadway_counts, :seen) do
        [{:seen, n}] -> :ets.insert(:broadway_counts, {:seen, n + 1})
        [] -> :ets.insert(:broadway_counts, {:seen, 1})
      end

      message
    end
  end

  defmodule HelperCache do
    @moduledoc "A read helper and a write helper; the read's result is handed to the write."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:helper_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def bump(key), do: store(key, fetch(key))

    defp fetch(key), do: :ets.lookup(:helper_cache, key)

    defp store(key, []), do: :ets.insert(:helper_cache, {key, 1})
    defp store(key, [{_key, n}]), do: :ets.insert(:helper_cache, {key, n + 1})
  end

  defmodule CachedTwice do
    @moduledoc """
    A marker that meets its own read and fill, and a caller that decides
    the fill again on it: cached/1 claims the key and answers :missing or
    :cached, a verdict warm/1 acts on. Both racers are told :missing.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:cached_twice, [:named_table, :public, :set])
      {:ok, state}
    end

    def warm(key) do
      if cached(key) == :missing, do: fill(key)
    end

    defp cached(key) do
      case :ets.lookup(:cached_twice, key) do
        [] -> fill(key)
        [{_key, _value}] -> :cached
      end
    end

    defp fill(key) do
      :ets.insert(:cached_twice, {key, :filled})
      :missing
    end
  end

  defmodule UnnamedTable do
    @moduledoc "An unnamed public table handed to a helper by its reference."
    def start(key) do
      tab = :ets.new(:unnamed_counts, [:public])
      count(tab, key)
    end

    defp count(tab, key) do
      case :ets.lookup(tab, key) do
        [] -> :ets.insert(tab, {key, 1})
        [{^key, n}] -> :ets.insert(tab, {key, n + 1})
      end
    end
  end

  defmodule TwoTablesOneName do
    @moduledoc """
    Two unnamed public tables made under one atom: the read of one decides
    a write of the other. An unnamed table is its :ets.new/2 site, not the
    atom it was given, so the two are not one row's table.
    """
    def copy(key) do
      seen = :ets.new(:twice_named, [:public])
      totals = :ets.new(:twice_named, [:public])

      case :ets.lookup(seen, key) do
        [] -> :ets.insert(totals, {key, 1})
        [{^key, n}] -> :ets.insert(totals, {key, n + 1})
      end
    end
  end

  defmodule NamedThroughHelper do
    @moduledoc """
    hackney_ssl's key memo: the named table is made by a helper handed its
    name, so its options are the helper's :ets.new/2 site's, under the name
    the caller passes. The table is public, and the API reads a key and
    inserts it when absent.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      ensure_table(:helper_named)
      {:ok, state}
    end

    defp ensure_table(name), do: :ets.new(name, [:named_table, :public, :set])

    def put_if_absent(key, value) do
      case :ets.lookup(:helper_named, key) do
        [] -> :ets.insert(:helper_named, {key, value})
        _ -> false
      end
    end
  end

  defmodule ProtectedThroughHelper do
    @moduledoc "NamedThroughHelper's table made :protected: one writer, its owner."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      ensure_table(:helper_protected)
      {:ok, state}
    end

    defp ensure_table(name), do: :ets.new(name, [:named_table, :protected, :set])

    def put_if_absent(key, value) do
      case :ets.lookup(:helper_protected, key) do
        [] -> :ets.insert(:helper_protected, {key, value})
        _ -> false
      end
    end
  end

  defmodule EnsuredCache do
    @moduledoc """
    blockster's PromoQA rate limit: the table is what a helper returns, the
    named public table it makes when `:ets.whereis/1` finds none. Points-to
    follows the helper's return to the :ets.new/2, so the read and the write
    touch that one table.
    """
    def put_if_absent(key, value) do
      table = table()

      case :ets.lookup(table, key) do
        [] -> :ets.insert(table, {key, value})
        _ -> false
      end
    end

    defp table do
      case :ets.whereis(:ensured_cache) do
        :undefined -> :ets.new(:ensured_cache, [:named_table, :public, :set])
        ref -> ref
      end
    end
  end

  defmodule EnsuredTwoCaches do
    @moduledoc """
    EnsuredCache's shape with two tables, each returned by a helper of its
    own: the read of one decides a write of the other, two tables.
    """
    def copy_if_absent(key, value) do
      case :ets.lookup(seen(), key) do
        [] -> :ets.insert(totals(), {key, value})
        _ -> false
      end
    end

    defp seen do
      case :ets.whereis(:ensured_seen) do
        :undefined -> :ets.new(:ensured_seen, [:named_table, :public, :set])
        ref -> ref
      end
    end

    defp totals do
      case :ets.whereis(:ensured_totals) do
        :undefined -> :ets.new(:ensured_totals, [:named_table, :public, :set])
        ref -> ref
      end
    end
  end

  defmodule DifferentKeys do
    @moduledoc "The read and the write name different keys."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:keys_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def bump(key, other) do
      case :ets.lookup(:keys_cache, key) do
        [] -> :ets.insert(:keys_cache, {other, 1})
        _ -> false
      end
    end
  end

  # ── Dirty read, then dirty write ─────────────────────────────────

  # ── Races both racers win ──────────────────────────────────────────

  defmodule CacheRefill do
    @moduledoc """
    Cache-aside: a miss loads the value (from a function, or from Mnesia
    through a helper) and inserts it, an invalidation looks the row up and
    deletes it. get/1's load is a function of the key: both racers load
    the same value, whenever they run, and deleting twice is deleting
    once. setting/1 copies a Mnesia record: a copy read before the record
    changes and invalidate/1 runs can land after the invalidation, and the
    stale copy stays.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:refill_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def get(key) do
      case :ets.lookup(:refill_cache, key) do
        [{^key, value}] ->
          value

        [] ->
          value = load(key)
          :ets.insert(:refill_cache, {key, value})
          value
      end
    end

    def setting(key) do
      case :ets.lookup(:refill_cache, key) do
        [{^key, value}] ->
          value

        [] ->
          case :mnesia.dirty_read({:settings, key}) do
            [{:settings, ^key, value}] -> put(key, value)
            [] -> nil
          end
      end
    end

    defp put(key, value) do
      :ets.insert(:refill_cache, {key, value})
      value
    end

    def invalidate(key) do
      case :ets.lookup(:refill_cache, key) do
        [{^key, _value}] -> :ets.delete(:refill_cache, key)
        [] -> true
      end
    end

    defp load(key), do: {:loaded, key}
  end

  defmodule TokenMint do
    @moduledoc """
    A refill that mints a token and hands it out: each racer returns its
    own token, and only one of them is stored.
    """
    def start, do: :ets.new(:tokens, [:named_table, :public])

    def token(user) do
      case :ets.lookup(:tokens, user) do
        [{^user, token}] ->
          token

        [] ->
          token = Base.encode64(:crypto.strong_rand_bytes(16))
          :ets.insert(:tokens, {user, token})
          token
      end
    end
  end

  defmodule IdMint do
    @moduledoc "The same refill, the value minted in a helper: a unique id."
    def start, do: :ets.new(:ids, [:named_table, :public])

    def id(name) do
      case :ets.lookup(:ids, name) do
        [{^name, id}] ->
          id

        [] ->
          id = new_id()
          :ets.insert(:ids, {name, id})
          id
      end
    end

    defp new_id, do: {:id, System.unique_integer([:positive])}
  end

  defmodule RefillWrittenBack do
    @moduledoc """
    The same refill on a table another function counts into, reading a
    row and writing it back one higher through a helper: the refill's
    insert can land on that count.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:counted_cache, [:named_table, :public, :set])
      {:ok, state}
    end

    def get(key) do
      case :ets.lookup(:counted_cache, key) do
        [{^key, value}] ->
          value

        [] ->
          value = load(key)
          :ets.insert(:counted_cache, {key, value})
          value
      end
    end

    def bump(key) do
      case :ets.lookup(:counted_cache, key) do
        [{^key, n}] -> :ets.insert(:counted_cache, {key, next(n)})
        [] -> :ets.insert(:counted_cache, {key, 1})
      end
    end

    defp next(n), do: n + 1

    defp load(_key), do: 0
  end

  defmodule CacheWithHits do
    @moduledoc """
    A cache-aside refill on a table that also counts hits, in a literal row
    of its own: the count can never land on a cached key's row.
    """
    def start, do: :ets.new(:hit_cache, [:named_table, :public])

    def get(key) do
      :ets.update_counter(:hit_cache, :__hits__, {2, 1}, {:__hits__, 0})

      case :ets.lookup(:hit_cache, key) do
        [{^key, value}] ->
          value

        [] ->
          value = load(key)
          :ets.insert(:hit_cache, {key, value})
          value
      end
    end

    defp load(key), do: {:loaded, key}
  end

  defmodule Trip do
    @moduledoc """
    A circuit breaker (supavisor's): not tripped, so trip it. Both racers
    write the same block, and the decision stays inside: the one
    exported function says it returns :ok.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:blocks, [:named_table, :public, :set])
      {:ok, state}
    end

    @spec record(term()) :: :ok
    def record(key) do
      trip(key)
      :ok
    end

    defp trip(key) do
      case :ets.lookup(:blocks, key) do
        [] -> :ets.insert(:blocks, {key, :blocked})
        _ -> true
      end
    end
  end

  defmodule Claim do
    @moduledoc """
    blockster's sync slot: not claimed, so claim it, and tell the caller
    it may go on. Both racers are told they won.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:claims, [:named_table, :public, :set])
      {:ok, state}
    end

    def sync(key) do
      case claim(key) do
        :ok -> work(key)
        :skip -> :skipped
      end
    end

    defp claim(key) do
      case :ets.lookup(:claims, key) do
        [] ->
          :ets.insert(:claims, {key, :in_flight})
          :ok

        _ ->
          :skip
      end
    end

    defp work(key), do: {:worked, key}
  end

  defmodule CounterClobber do
    @moduledoc """
    Hammer's count_hit: member, then update_counter or a first insert.
    Two first hits both insert, and one's count is lost.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:hits, [:named_table, :public, :set])
      {:ok, state}
    end

    def hit(key) do
      if :ets.member(:hits, key) do
        :ets.update_counter(:hits, key, {2, 1})
      else
        :ets.insert(:hits, {key, 1})
      end

      :ok
    end
  end

  defmodule WindowCounters do
    @moduledoc """
    Hammer's fixed window: the row's key is made by a call (the window the
    clock is in) and its value is a counter array, so the insert is no
    refill both racers agree on: each counts into an array of its own.
    """
    def start, do: :ets.new(:window_counters, [:named_table, :public])

    def hit(key, scale) do
      full_key = {key, window(scale)}

      case :ets.lookup(:window_counters, full_key) do
        [{_, counter}] ->
          :atomics.add_get(counter, 1, 1)

        [] ->
          :ets.insert(:window_counters, {full_key, :atomics.new(1, signed: false)})
          hit(key, scale)
      end
    end

    def window(scale), do: div(System.system_time(:millisecond), scale)
  end

  defmodule SerialsOk do
    @moduledoc """
    The talk's Serials with both branches returning :ok: the guard on the
    stored serial still lets the older serial land last, whatever the
    racers are told.
    """
    def start, do: :ets.new(:serials_ok, [:named_table, :public])

    @spec put(term(), integer()) :: :ok
    def put(k, serial) do
      case :ets.lookup(:serials_ok, k) do
        [{^k, cur}] when cur >= serial ->
          :ok

        _ ->
          :ets.insert(:serials_ok, {k, serial})
          :ok
      end
    end
  end

  defmodule NotifyOnce do
    @moduledoc """
    An idempotency marker whose decision also sends: both racers mark the
    id, and both send the charge.
    """
    def start, do: :ets.new(:notified, [:named_table, :public])

    @spec handle(term(), term()) :: :ok
    def handle(id, payload) do
      case :ets.lookup(:notified, id) do
        [] ->
          :ets.insert(:notified, {id, true})
          send(:mailer, {:charge, payload})
          :ok

        _ ->
          :ok
      end
    end
  end

  defmodule BreakerTrip do
    @moduledoc """
    supavisor's CircuitBreaker.record_failures/3: not blocked (the stored
    block has expired, against the clock), so record the failure and trip
    the block, and have a helper tell the other nodes. Both racers write
    the same block and send the same news.
    """
    require Logger

    def start, do: :ets.new(:breaker_blocks, [:named_table, :public])

    @spec record_failure(term()) :: :ok
    def record_failure(key) do
      now = System.system_time(:second)

      case :ets.lookup(:breaker_blocks, key) do
        [{^key, blocked}] when blocked > now ->
          :ok

        _ ->
          if count(key) >= 5 do
            :ets.insert(:breaker_blocks, {key, now + 30})
            Logger.warning("breaker opened for #{inspect(key)}")
            tell_nodes(key, now + 30)
          end

          :ok
      end
    end

    defp count(key), do: :erlang.phash2(key, 10)

    defp tell_nodes(key, until) do
      for node <- Node.list(), do: send({__MODULE__, node}, {:open, key, until})
      :ok
    end
  end

  defmodule ExpiringCache do
    @moduledoc """
    A cache whose rows expire: a read that finds an expired row deletes it.
    Every row the table holds is a refill, so a row deleted in the window
    is a cached copy, and losing one is a miss.
    """
    def start, do: :ets.new(:expiring_cache, [:named_table, :public])

    def get(key, now) do
      case :ets.lookup(:expiring_cache, key) do
        [{^key, value, expires}] when expires > now ->
          value

        [{^key, _value, _expires}] ->
          :ets.delete(:expiring_cache, key)
          nil

        [] ->
          value = load(key)
          :ets.insert(:expiring_cache, {key, value, now + 60})
          value
      end
    end

    defp load(key), do: {:loaded, :erlang.phash2(key)}
  end

  defmodule CaptchaCheck do
    @moduledoc """
    ejabberd's check_captcha/2: finds the challenge, deletes it and tells
    its owner it passed, in a helper. Two racers both find it, and both
    tell the owner: deleting twice is deleting once, telling twice is not.
    """
    def start, do: :ets.new(:captchas, [:named_table, :public])

    def put(id, owner), do: :ets.insert(:captchas, {id, owner})

    def check(id) do
      case :ets.lookup(:captchas, id) do
        [{_id, owner}] ->
          :ets.delete(:captchas, id)
          notify(owner, id)
          :ok

        [] ->
          :not_found
      end
    end

    defp notify(owner, id), do: send(owner, {:passed, id})
  end

  defmodule CaptchaCheckInline do
    @moduledoc "The same check that tells the owner itself."
    def start, do: :ets.new(:inline_captchas, [:named_table, :public])

    def put(id, owner), do: :ets.insert(:inline_captchas, {id, owner})

    def check(id) do
      case :ets.lookup(:inline_captchas, id) do
        [{_id, owner}] ->
          :ets.delete(:inline_captchas, id)
          send(owner, {:passed, id})
          :ok

        [] ->
          :not_found
      end
    end
  end

  defmodule LockRelease do
    @moduledoc """
    A release that checks the owner, then deletes by key: another process
    that took the lock in between loses it to the delete.
    """
    def start, do: :ets.new(:locks, [:named_table, :public])

    def acquire(lock, owner), do: :ets.insert_new(:locks, {lock, owner})

    def release(lock, owner) do
      case :ets.lookup(:locks, lock) do
        [{^lock, ^owner}] -> :ets.delete(:locks, lock)
        _ -> false
      end
    end
  end

  defmodule LockReleaseObject do
    @moduledoc "The same release with delete_object: it deletes only the owner's own row."
    def start, do: :ets.new(:object_locks, [:named_table, :public])

    def acquire(lock, owner), do: :ets.insert_new(:object_locks, {lock, owner})

    def release(lock, owner) do
      case :ets.lookup(:object_locks, lock) do
        [{^lock, ^owner}] -> :ets.delete_object(:object_locks, {lock, owner})
        _ -> false
      end
    end
  end

  # ── Rows only their holder writes ────────────────────────────────

  defmodule HeldParameters do
    @moduledoc """
    Postgrex.Parameters: the owner makes each caller's row at a monitor of
    the caller and replies the reference, the caller updates its own row
    with update_element, and the owner deletes the row when the caller
    goes down. Many callers run put/3, each at the row made for it.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    def insert(params), do: GenServer.call(__MODULE__, {:insert, params})

    def put(ref, name, value) do
      case :ets.lookup(__MODULE__, ref) do
        [{^ref, params}] ->
          :ets.update_element(__MODULE__, ref, {2, Map.put(params, name, value)})

        [] ->
          false
      end
    end

    @impl true
    def init(nil), do: {:ok, :ets.new(__MODULE__, [:public, :named_table])}

    @impl true
    def handle_call({:insert, params}, {pid, _}, table) do
      ref = Process.monitor(pid)
      true = :ets.insert_new(table, {ref, params})
      {:reply, ref, table}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _, _}, table) do
      :ets.delete(table, ref)
      {:noreply, table}
    end
  end

  defmodule HeldParametersNamed do
    @moduledoc """
    HeldParameters with a second way in: seed/2 makes a row at a key its
    caller names, which any number of processes can know.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    def insert(params), do: GenServer.call(__MODULE__, {:insert, params})

    def seed(key, params), do: :ets.insert(__MODULE__, {key, params})

    def put(ref, name, value) do
      case :ets.lookup(__MODULE__, ref) do
        [{^ref, params}] ->
          :ets.update_element(__MODULE__, ref, {2, Map.put(params, name, value)})

        [] ->
          false
      end
    end

    @impl true
    def init(nil), do: {:ok, :ets.new(__MODULE__, [:public, :named_table])}

    @impl true
    def handle_call({:insert, params}, {pid, _}, table) do
      ref = Process.monitor(pid)
      true = :ets.insert_new(table, {ref, params})
      {:reply, ref, table}
    end
  end

  defmodule HeldParametersInsert do
    @moduledoc """
    HeldParameters writing the row back with insert: a put that loses to
    the owner's delete puts the gone caller's row back.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    def insert(params), do: GenServer.call(__MODULE__, {:insert, params})

    def put(ref, name, value) do
      case :ets.lookup(__MODULE__, ref) do
        [{^ref, params}] -> :ets.insert(__MODULE__, {ref, Map.put(params, name, value)})
        [] -> false
      end
    end

    @impl true
    def init(nil), do: {:ok, :ets.new(__MODULE__, [:public, :named_table])}

    @impl true
    def handle_call({:insert, params}, {pid, _}, table) do
      ref = Process.monitor(pid)
      true = :ets.insert_new(table, {ref, params})
      {:reply, ref, table}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _, _}, table) do
      :ets.delete(table, ref)
      {:noreply, table}
    end
  end

  defmodule HeldSessions do
    @moduledoc """
    Rows made at a fresh reference the opener returns, counted up with
    update_element by whoever holds it, and deleted on close.
    """
    def start, do: :ets.new(:held_sessions, [:named_table, :public])

    def open(user) do
      ref = make_ref()
      :ets.insert(:held_sessions, {ref, user, 0})
      ref
    end

    def touch(ref) do
      case :ets.lookup(:held_sessions, ref) do
        [{^ref, _user, uses}] -> :ets.update_element(:held_sessions, ref, {3, uses + 1})
        [] -> false
      end
    end

    def close(ref), do: :ets.delete(:held_sessions, ref)
  end

  # ── A table the program's users hand in ──────────────────────────

  defmodule HandedCounters do
    @moduledoc """
    Hammer's atomic backend before hammer#130: the table is whatever the
    caller hands in, an absent key gets a counter array with insert, and a
    hit counts into the array the lookup finds. Two first hits each insert
    one, and what the first counts into its array is lost when the
    second's replaces it.
    """
    def hit(table, key, limit) do
      case :ets.lookup(table, key) do
        [{_, counter}] ->
          count = :atomics.add_get(counter, 1, 1)
          if count <= limit, do: {:allow, count}, else: {:deny, limit}

        [] ->
          :ets.insert(table, {key, :atomics.new(1, signed: false)})
          hit(table, key, limit)
      end
    end
  end

  defmodule HandedCountersFixed do
    @moduledoc "hammer#130's fix: the first array is made with insert_new, and a loser's is dropped."
    def hit(table, key, limit) do
      case :ets.lookup(table, key) do
        [{_, counter}] ->
          count = :atomics.add_get(counter, 1, 1)
          if count <= limit, do: {:allow, count}, else: {:deny, limit}

        [] ->
          :ets.insert_new(table, {key, :atomics.new(1, signed: false)})
          hit(table, key, limit)
      end
    end
  end

  defmodule FetchedTable do
    @moduledoc """
    A counts table the program keeps under a persistent_term and hands to
    add/2 itself: an argument the program fills is its own table, not one
    its users hand in, and with nothing naming it the pair is left alone.
    """
    def bump(key), do: add(:persistent_term.get({__MODULE__, :table}), key)

    def add(table, key) do
      case :ets.lookup(table, key) do
        [{^key, n}] -> :ets.insert(table, {key, n + 1})
        [] -> :ets.insert(table, {key, 1})
      end
    end
  end

  defmodule MnesiaCaptchaCheck do
    @moduledoc """
    The captcha check over Mnesia: a dirty read finds the challenge, a
    dirty delete removes it, and a helper tells the owner it passed: two
    racers both tell it.
    """
    def check(id) do
      case :mnesia.dirty_read({:captchas, id}) do
        [{:captchas, ^id, owner}] ->
          :mnesia.dirty_delete({:captchas, id})
          notify(owner, id)
          :ok

        [] ->
          :not_found
      end
    end

    def put(id, owner), do: :mnesia.dirty_write({:captchas, id, owner})

    defp notify(owner, id), do: send(owner, {:passed, id})
  end

  defmodule MnesiaExpire do
    @moduledoc """
    blockster's OAuth state: read it, and delete it when expired. The
    table is otherwise only written fresh, under a state store/1 mints:
    no write can make the expired record's key again, and deleting twice
    is deleting once.
    """
    def fetch(state, now) do
      case :mnesia.dirty_read({:oauth_states, state}) do
        [{:oauth_states, ^state, expires}] when expires > now ->
          :ok

        [_expired] ->
          :mnesia.dirty_delete({:oauth_states, state})
          :expired

        [] ->
          :none
      end
    end

    def store(expires) do
      state = :crypto.strong_rand_bytes(16)
      :mnesia.dirty_write({:oauth_states, state, expires})
      state
    end
  end

  defmodule MnesiaExpireCounted do
    @moduledoc """
    The same expiry on a table another function counts into, reading and
    writing back: the delete can remove a count made in between.
    """
    def fetch(key, now) do
      case :mnesia.dirty_read({:uses, key}) do
        [{:uses, ^key, _n, expires}] when expires > now -> :ok
        [_expired] -> :mnesia.dirty_delete({:uses, key})
        [] -> :none
      end
    end

    def use(key, expires) do
      case :mnesia.dirty_read({:uses, key}) do
        [{:uses, ^key, n, exp}] -> :mnesia.dirty_write({:uses, key, n + 1, exp})
        [] -> :mnesia.dirty_write({:uses, key, 1, expires})
      end
    end
  end

  defmodule MnesiaCounter do
    @moduledoc "A dirty read, one added, a dirty write: the paper's snmp counter in Elixir."
    def bump(key) do
      n =
        case :mnesia.dirty_read(:counters, key) do
          [] -> 0
          [{:counters, ^key, n}] -> n
        end

      :mnesia.dirty_write({:counters, key, n + 1})
    end
  end

  defmodule MnesiaSharedRead do
    @moduledoc """
    MnesiaExpireCounted with its read in one helper both functions call:
    use/2 writes back a count (a lost update) and fetch/2 deletes an
    expired record, which can remove a count use/2 made in between. Two
    races of one read, one per function where it meets its write.
    """
    def use(key, expires) do
      case get(key) do
        [{:shared_uses, ^key, n, exp}] -> :mnesia.dirty_write({:shared_uses, key, n + 1, exp})
        [] -> :mnesia.dirty_write({:shared_uses, key, 1, expires})
      end
    end

    def fetch(key, now) do
      case get(key) do
        [{:shared_uses, ^key, _n, expires}] when expires > now -> :ok
        [_expired] -> :mnesia.dirty_delete({:shared_uses, key})
        [] -> :none
      end
    end

    defp get(key), do: :mnesia.dirty_read({:shared_uses, key})
  end

  defmodule MnesiaChargeOnce do
    @moduledoc """
    An idempotency marker whose decision also records a charge in another
    table: two racers both find no marker, both mark, and both charge. The
    two writes are on one path, not an upsert's two branches.
    """
    def handle(id, payload) do
      charge_once(id, payload)
      :ok
    end

    defp charge_once(id, payload) do
      case :mnesia.dirty_read({:charged, id}) do
        [] ->
          :mnesia.dirty_write({:charged, id, true})
          :mnesia.dirty_write({:charges, make_ref(), id, payload})

        _ ->
          :skip
      end
    end
  end

  defmodule MnesiaPutElem do
    @moduledoc "The counter updated in place: put_elem on the record the read found."
    def bump(key) do
      [rec] = :mnesia.dirty_read(:counters, key)
      :mnesia.dirty_write(put_elem(rec, 2, elem(rec, 2) + 1))
    end
  end

  defmodule MnesiaRecordUpdate do
    @moduledoc "The same with an Elixir record's update."
    require Record
    Record.defrecord(:counter, key: nil, n: 0)

    def bump(key) do
      [c] = :mnesia.dirty_read({:counters, key})
      :mnesia.dirty_write(counter(c, n: counter(c, :n) + 1))
    end
  end

  defmodule MnesiaHelperUpdate do
    @moduledoc """
    blockster's update_user_betting_stats: the record the read found is
    updated by a helper's put_elem pipeline and written back.
    """
    def record_bet(user, amount) do
      case :mnesia.dirty_read(:betting_stats, user) do
        [record] -> :mnesia.dirty_write(add_bet(record, amount))
        [] -> :ok
      end
    end

    defp add_bet(record, amount) do
      record
      |> put_elem(2, elem(record, 2) + 1)
      |> put_elem(3, elem(record, 3) + amount)
    end
  end

  defmodule MnesiaPutElemKey do
    @moduledoc "An update that sets the key: another record's, not the one read."
    def copy(from, to) do
      [rec] = :mnesia.dirty_read(:counters, from)
      :mnesia.dirty_write(put_elem(rec, 1, to))
    end
  end

  defmodule MnesiaHelpers do
    @moduledoc "The read and the write sit in helpers; the read's result is handed to the write."
    def bump(key), do: put(key, get(key))

    # The yield keeps the reading helper a function of its own: one that
    # only reads is read in its caller.
    defp get(key) do
      rows = :mnesia.dirty_read({:counters, key})
      :erlang.yield()
      rows
    end

    defp put(key, []), do: :mnesia.dirty_write(:counters, {:counters, key, 1})

    defp put(key, [{:counters, _key, n}]),
      do: :mnesia.dirty_write(:counters, {:counters, key, n + 1})
  end

  defmodule MnesiaComputedKey do
    @moduledoc "The key is built at runtime and handed to the read and the write alike."
    def put(name, type, record) do
      key = {String.downcase(name), type}

      case :mnesia.dirty_read(:records, key) do
        [{:records, _key, existing}] when existing.serial >= record.serial -> {:error, :stale}
        _ -> :mnesia.dirty_write({:records, key, record})
      end
    end
  end

  defmodule MnesiaJoinedKey do
    @moduledoc "The write's key is one of two values chosen after the read: not the read's key."
    def put(name, record, fresh?) do
      key = {name, :a}

      case :mnesia.dirty_read(:records, key) do
        [] ->
          other = if fresh?, do: {name, :b}, else: {name, :c}
          :mnesia.dirty_write({:records, other, record})

        _ ->
          :ok
      end
    end
  end

  defmodule MnesiaTransaction do
    @moduledoc "The same counter in a transaction: nothing dirty."
    def bump(key) do
      :mnesia.transaction(fn ->
        n =
          case :mnesia.read(:counters, key) do
            [] -> 0
            [{:counters, ^key, n}] -> n
          end

        :mnesia.write({:counters, key, n + 1})
      end)
    end
  end

  defmodule MnesiaAsyncDirty do
    @moduledoc "The counter in a dirty activity: its plain read and write take no lock."
    def bump(key) do
      :mnesia.async_dirty(fn ->
        n =
          case :mnesia.read(:counters, key) do
            [] -> 0
            [{:counters, ^key, n}] -> n
          end

        :mnesia.write({:counters, key, n + 1})
      end)
    end

    def bump_in_activity(key) do
      :mnesia.activity(:sync_dirty, fn ->
        case :mnesia.read({:counters, key}) do
          [] -> :mnesia.write({:counters, key, 1})
          [{:counters, ^key, n}] -> :mnesia.write({:counters, key, n + 1})
        end
      end)
    end
  end

  defmodule MnesiaGlobalLock do
    @moduledoc "The counter serialized by a cluster lock every writer of the table takes."
    def bump(key) do
      :global.trans({{:locked_counter, key}, self()}, fn ->
        n =
          case :mnesia.dirty_read(:locked_counters, key) do
            [] -> 0
            [{:locked_counters, ^key, n}] -> n
          end

        :mnesia.dirty_write({:locked_counters, key, n + 1})
      end)
    end
  end

  defmodule MnesiaLockBypass do
    @moduledoc "A writer of MnesiaGlobalLock's table that takes no lock."
    def reset(key), do: :mnesia.dirty_write({:locked_counters, key, 0})
  end

  defmodule MnesiaEnsureDefault do
    @moduledoc """
    An idempotent default: absent, so write the same constant record.
    Both racers write it, and the decision stays inside.
    """
    @spec ensure_default(term()) :: :ok
    def ensure_default(user) do
      case :mnesia.dirty_read(:prefs, user) do
        [] -> :mnesia.dirty_write({:prefs, user, %{theme: :light}})
        _ -> :ok
      end

      :ok
    end
  end

  defmodule MnesiaClaim do
    @moduledoc "The same absent check handing its decision back: both racers are told they won."
    def claim(user) do
      case :mnesia.dirty_read(:prefs_claims, user) do
        [] ->
          :mnesia.dirty_write({:prefs_claims, user, :mine})
          :ok

        _ ->
          {:error, :taken}
      end
    end
  end

  defmodule MnesiaUpdateCounter do
    @moduledoc "The atomic form."
    def bump(key), do: :mnesia.dirty_update_counter(:counters, key, 1)
  end

  defmodule MnesiaOtherKey do
    @moduledoc "The read and the write name different records."
    def copy(from, to) do
      case :mnesia.dirty_read(:counters, from) do
        [{:counters, _, n}] -> :mnesia.dirty_write({:counters, to, n})
        [] -> :ok
      end
    end
  end

  defmodule MnesiaOwner do
    @moduledoc "Only the owner's callbacks touch the table: one writer."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call({:bump, key}, _from, state) do
      n =
        case :mnesia.dirty_read(:owned_counters, key) do
          [] -> 0
          [{:owned_counters, ^key, n}] -> n
        end

      :mnesia.dirty_write({:owned_counters, key, n + 1})
      {:reply, :ok, state}
    end
  end

  defmodule MnesiaOwnerResetter do
    @moduledoc "Resets MnesiaOwner's counters from any caller, through a helper handed the record."
    def reset(key), do: save({:owned_counters, key, 0})

    defp save(record), do: :mnesia.dirty_write(record)
  end

  defmodule MnesiaOwnerTxnResetter do
    @moduledoc "Resets MnesiaOwner's counters in a transaction, which a dirty write does not wait for."
    def reset(key), do: :mnesia.transaction(fn -> :mnesia.write({:owned_counters, key, 0}) end)
  end

  defmodule MnesiaOwnerCounter do
    @moduledoc "Counts into MnesiaOwner's table with the atomic counter, from any caller."
    def bump(key), do: :mnesia.dirty_update_counter(:owned_counters, key, 1)
  end

  defmodule MnesiaExpireSaved do
    @moduledoc """
    MnesiaExpireCounted with the write-back through a helper handed the
    whole record: the delete can still remove a use counted in between.
    """
    def fetch(key, now) do
      case :mnesia.dirty_read({:saved_uses, key}) do
        [{:saved_uses, ^key, _n, expires}] when expires > now -> :ok
        [_expired] -> :mnesia.dirty_delete({:saved_uses, key})
        [] -> :none
      end
    end

    def use(key, expires) do
      case :mnesia.dirty_read({:saved_uses, key}) do
        [{:saved_uses, ^key, n, exp}] -> save({:saved_uses, key, n + 1, exp})
        [] -> save({:saved_uses, key, 1, expires})
      end
    end

    defp save(record), do: :mnesia.dirty_write(record)
  end

  defmodule MnesiaExpireHits do
    @moduledoc "An expiry on a table another function counts into with dirty_update_counter."
    def fetch(key, now) do
      case :mnesia.dirty_read({:hits, key}) do
        [{:hits, ^key, _n, expires}] when expires > now -> :ok
        [_expired] -> :mnesia.dirty_delete({:hits, key})
        [] -> :none
      end
    end

    def hit(key), do: :mnesia.dirty_update_counter(:hits, key, 1)
  end

  defmodule MnesiaRecordHelper do
    @moduledoc """
    elvengard_ecs's insert_new before its fix: the helper reads by the
    record's table and key, handed in as elements, and writes the record
    itself. Only the caller, which builds the record, says they are one.
    """
    def create(id, value) do
      case insert_new({:entities, id, value}) do
        :ok -> {:ok, id}
        error -> error
      end
    end

    # The yield keeps the helper a function of its own: one that only takes
    # the elements and hands on is read in the caller that builds the record.
    defp insert_new(record) do
      answer = do_insert_new(elem(record, 0), elem(record, 1), record)
      :erlang.yield()
      answer
    end

    defp do_insert_new(type, key, record) do
      case :mnesia.dirty_read({type, key}) do
        [] -> :mnesia.dirty_write(record)
        _ -> {:error, :already_exists}
      end
    end
  end

  defmodule MnesiaRecordOther do
    @moduledoc "The helper reads one record's key and writes another record: never the same."
    def copy(id, other_id, value) do
      put_if_absent({:entities, id, value}, {:entities, other_id, value})
    end

    defp put_if_absent(probe, record) do
      case :mnesia.dirty_read({elem(probe, 0), elem(probe, 1)}) do
        [] -> :mnesia.dirty_write(record)
        _ -> :exists
      end
    end
  end

  defmodule MnesiaMatchThenWrite do
    @moduledoc "A match on the key decides the write: dirty_match_object is a read too."
    def claim(id, owner) do
      case :mnesia.dirty_match_object({:claims, id, :_}) do
        [] -> :mnesia.dirty_write({:claims, id, owner})
        _ -> {:error, :taken}
      end
    end
  end

  defmodule MnesiaIndexThenWrite do
    @moduledoc "A lookup by a secondary index decides the write of a new record: every key is read."
    def register(email, id) do
      case :mnesia.dirty_index_read(:users, email, :email) do
        [] -> :mnesia.dirty_write({:users, id, email})
        _ -> {:error, :taken}
      end
    end
  end

  defmodule MnesiaCachedTotals do
    @moduledoc """
    blockster's UnifiedMultiplier: two getters fill an empty record with a
    total computed afresh through one save/2 helper, and three updaters
    read the record, change one field and write it back. The fills fan in
    to one write site, which is one finding — the weakest kind, a fill —
    and each updater's write-back is its own lost update.
    """
    def get_total(user) do
      case :mnesia.dirty_read({:totals, user}) do
        [] ->
          fresh = compute(user)
          save(user, fresh)
          fresh.total

        [record] ->
          elem(record, 4)
      end
    end

    def get_parts(user) do
      case :mnesia.dirty_read({:totals, user}) do
        [] ->
          fresh = compute(user)
          save(user, fresh)
          fresh

        [record] ->
          %{a: elem(record, 2), b: elem(record, 3), total: elem(record, 4)}
      end
    end

    def update_a(user, a) do
      case :mnesia.dirty_read({:totals, user}) do
        [] -> refresh(user)
        [record] -> :mnesia.dirty_write(put_elem(record, 2, a))
      end
    end

    def update_b(user, b) do
      case :mnesia.dirty_read({:totals, user}) do
        [] -> refresh(user)
        [record] -> :mnesia.dirty_write(put_elem(record, 3, b))
      end
    end

    defp refresh(user), do: save(user, compute(user))

    defp compute(user), do: %{a: user, b: user, total: user * 2}

    defp save(user, parts),
      do: :mnesia.dirty_write({:totals, user, parts.a, parts.b, parts.total})
  end

  defmodule MnesiaShadowedRead do
    @moduledoc """
    blockster's deduct_user_token_balance/4: the caller reads a balance and
    hands a new one to set_balance/2, which reads the record again and
    writes it — the `[]` branch a fresh record, the `[r]` branch the record
    it just read with the balance put in. The write is judged by the read
    beside it; the caller's read is a frame, not the finding's read.
    """
    def deduct(user, amount) do
      case :mnesia.dirty_read({:balances, user}) do
        [{:balances, ^user, _wallet, balance}] when balance >= amount ->
          set_balance(user, balance - amount)

        _ ->
          {:error, :insufficient}
      end
    end

    def set_balance(user, balance) do
      case :mnesia.dirty_read({:balances, user}) do
        [] -> :mnesia.dirty_write({:balances, user, nil, balance})
        [record] -> :mnesia.dirty_write(put_elem(record, 3, balance))
      end

      {:ok, balance}
    end
  end

  defmodule MnesiaUniqueQuiet do
    @moduledoc """
    blockster's referral earnings: an index read of the value that must be
    unique finds nothing, and a record goes in under a fresh key. The
    decision stays inside — both branches answer `:ok` — which would make
    a key-read's fill harmless, but not a search's: each racer inserts a
    record of its own, and the table keeps both.
    """
    @spec record(term(), term()) :: :ok
    def record(hash, amount) do
      case :mnesia.dirty_index_read(:earnings, hash, :hash) do
        [] -> :mnesia.dirty_write({:earnings, make_ref(), hash, amount})
        _ -> :ok
      end

      :ok
    end
  end

  defmodule MnesiaGetOrDefault do
    @moduledoc """
    blockster's get_user_x_multiplier/1: an absent record is created with
    defaults and the default returned, a present one answered from. A
    get-or-create hands its caller a value, not a won claim; on a table
    another function writes back, the default can overwrite a newer write:
    a fill.
    """
    def get(user) do
      case :mnesia.dirty_read({:prefs_x, user}) do
        [] ->
          :mnesia.dirty_write({:prefs_x, user, 1})
          1

        [record] ->
          elem(record, 2)
      end
    end

    def bump(user) do
      [record] = :mnesia.dirty_read({:prefs_x, user})
      :mnesia.dirty_write(put_elem(record, 2, elem(record, 2) + 1))
    end
  end

  defmodule MnesiaTwoBranches do
    @moduledoc """
    The pool deduction: one read, and a write-back in each of two branches
    (the full amount, what remains). One race, reported at the first write
    with the second as a frame.
    """
    def deduct(post, amount) do
      case :mnesia.dirty_read({:pools, post}) do
        [] ->
          {:ok, 0}

        [record] ->
          balance = elem(record, 2)

          if balance >= amount do
            :mnesia.dirty_write(put_elem(record, 2, balance - amount))
            {:ok, amount}
          else
            :mnesia.dirty_write(put_elem(record, 2, 0))
            {:ok, balance}
          end
      end
    end
  end

  defmodule GvarAccessors do
    @moduledoc """
    mnesia_lib's global variables: a public table read and written through
    one-line accessors, val/1 and set/2. add/2 reads a variable and writes
    it back through them, over the key it holds: a lost update, reported
    at its set/2 call. Its callers (GvarUsers) name the variable by a
    tuple they build, as mnesia's name `{Tab, where_to_write}`: no such
    key is an atom row. maybe_work/0 decides on running?/0, which reads
    `:status` through val/1, and a helper far down another path sets
    `:status` to a constant; the decision stays inside (maybe_work/0
    answers :ok), and no other writer of `:status` is in view: both racers
    write the same constant, and nothing is lost. level/0 (mnesia_loader's
    compression_level/0) fills a default for a literal it reads itself and
    answers with the row: both racers write the same default.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:gvar, [:named_table, :public, :set])
      {:ok, state}
    end

    def val(var), do: :ets.lookup_element(:gvar, var, 2)
    def set(var, value), do: :ets.insert(:gvar, {var, value})

    def add(var, value), do: set(var, [value | val(var)])

    def running?, do: val(:status) == :running

    def maybe_work do
      if running?(), do: work()
      :ok
    end

    defp work, do: finish(:done)

    defp finish(result) do
      set(:status, :stopping)
      result
    end

    def level do
      case :ets.lookup(:gvar, :level) do
        [] ->
          set(:level, 0)
          0

        [{:level, level}] ->
          level
      end
    end
  end

  defmodule GvarUsers do
    @moduledoc "The callers of GvarAccessors.add/2, each naming a variable by a tuple it builds."
    def add_copy(tab, node), do: GvarAccessors.add({tab, :where_to_write}, node)
    def add_reader(tab, node), do: GvarAccessors.add({tab, :where_to_read}, node)
  end

  defmodule CounterAccessors do
    @moduledoc """
    A counter behind a getter and a setter that take the key: incr/0
    hands both the literal `:count`, and the setter stores the read plus
    one. Two callers read the same count and one increment is lost.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:counter_accessors, [:named_table, :public, :set])
      {:ok, state}
    end

    def incr, do: put(:count, get(:count) + 1)
    def get(key), do: :ets.lookup_element(:counter_accessors, key, 2)
    def put(key, value), do: :ets.insert(:counter_accessors, {key, value})
  end

  defmodule CounterAccessorChain do
    @moduledoc """
    Accessors whose bodies name the row, the read one call further down:
    incr/0 stores what next/0 returns, `count() + 1`. The meeting function
    does not call count/0 itself, so the read is reported where it is.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:counter_chain, [:named_table, :public, :set])
      {:ok, state}
    end

    def incr, do: set_count(next())
    def next, do: count() + 1
    def count, do: :ets.lookup_element(:counter_chain, :count, 2)
    def set_count(value), do: :ets.insert(:counter_chain, {:count, value})
  end

  defmodule AccessorThroughHelper do
    @moduledoc """
    A lookup, then the write through a helper that calls the one-line
    accessor put/2: the meeting function reaches the accessor only
    through store/2, so the write is reported at the insert itself.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:accessor_helper, [:named_table, :public, :set])
      {:ok, state}
    end

    def incr(key) do
      [{^key, n}] = :ets.lookup(:accessor_helper, key)
      store(key, n + 1)
    end

    defp store(key, value) do
      send(self(), {:stored, key})
      put(key, value)
    end

    def put(key, value), do: :ets.insert(:accessor_helper, {key, value})
  end

  defmodule SerialAccessors do
    @moduledoc """
    mnesia_recover's transaction serial: accessors whose own bodies name
    the row, and a guarded maximum over them. Two syncs both pass the
    check, and the smaller can land last: met where both are called.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:decisions, [:named_table, :public, :set])
      {:ok, state}
    end

    def serial, do: :ets.lookup_element(:decisions, :serial, 2)
    def set_serial(value), do: :ets.insert(:decisions, {:serial, value})

    def sync(counter) do
      if counter > serial(), do: set_serial(counter + 1), else: :ignore
    end
  end

  defmodule CheckedTwice do
    @moduledoc """
    One insert that two lookups of its key decide, at one rank: the write
    has two reads to be reported at. The second lookup's index in the
    function has a digit more than the first's (claim/1 takes one
    argument to keep the first under ten), so the two IDs order one way
    as text and the other way as instructions.
    """
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(:checked_twice, [:named_table, :public, :set])
      {:ok, state}
    end

    def claim(key) do
      case :ets.lookup(:checked_twice, key) do
        [] ->
          log(key)

          case :ets.lookup(:checked_twice, key) do
            [] -> :ets.insert(:checked_twice, {key, :held})
            _ -> false
          end

        _ ->
          false
      end
    end

    defp log(key), do: send(self(), {:absent, key})
  end
end
