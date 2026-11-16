# Servers five modules wait on that hand a request's work to a process
# of its own and answer when it ends (blocking's sync_call_fan_in). One
# whose every return defers the reply keeps its mailbox moving. One
# with a clause that leaves its return to a tail call, or returns a
# term the clause did not build, may be answering there, slowly, and
# still queues every caller.

defmodule Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.Answers do
  @moduledoc "Answers a lookup on a server's behalf."
  def lookup(key, _from, state), do: {:reply, Map.get(state, key), state}
end

defmodule Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.DefersAll do
  @moduledoc "Not reported: every return of `handle_call/3` defers the reply."
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def build(job), do: GenServer.call(__MODULE__, {:build, job}, :infinity)

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:build, job}, from, state) do
    {_pid, ref} = spawn_monitor(fn -> exit({:built, job * 2}) end)
    {:noreply, Map.put(state, ref, from)}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, {:built, result}}, state) do
    {from, state} = Map.pop(state, ref)
    GenServer.reply(from, {:ok, result})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}
end

defmodule Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.TailCallsModule do
  @moduledoc "Reported: one clause leaves its return to another module's function."
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def build(job), do: GenServer.call(__MODULE__, {:build, job}, :infinity)
  def lookup(key), do: GenServer.call(__MODULE__, {:lookup, key})

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:build, job}, from, state) do
    {_pid, ref} = spawn_monitor(fn -> exit({:built, job * 2}) end)
    {:noreply, Map.put(state, ref, from)}
  end

  def handle_call({:lookup, key}, from, state),
    do: Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.Answers.lookup(key, from, state)

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, {:built, result}}, state) do
    {from, state} = Map.pop(state, ref)
    GenServer.reply(from, {:ok, result})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}
end

defmodule Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.TailCallsHandedModule do
  @moduledoc "Reported: one clause leaves its return to a function of a module the request names."
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def build(job), do: GenServer.call(__MODULE__, {:build, job}, :infinity)
  def ask(module), do: GenServer.call(__MODULE__, {:ask, module})

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:build, job}, from, state) do
    {_pid, ref} = spawn_monitor(fn -> exit({:built, job * 2}) end)
    {:noreply, Map.put(state, ref, from)}
  end

  def handle_call({:ask, module}, from, state), do: module.answer(from, state)

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, {:built, result}}, state) do
    {from, state} = Map.pop(state, ref)
    GenServer.reply(from, {:ok, result})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}
end

defmodule Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.TailCallsHandedFun do
  @moduledoc "One clause returns what a function the request holds answers: it may answer there too."
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def build(job), do: GenServer.call(__MODULE__, {:build, job}, :infinity)
  def run(fun), do: GenServer.call(__MODULE__, {:run, fun})

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:build, job}, from, state) do
    {_pid, ref} = spawn_monitor(fn -> exit({:built, job * 2}) end)
    {:noreply, Map.put(state, ref, from)}
  end

  def handle_call({:run, fun}, from, state), do: fun.(from, state)

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, {:built, result}}, state) do
    {from, state} = Map.pop(state, ref)
    GenServer.reply(from, {:ok, result})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}
end

defmodule Argus.Test.Fixtures.Kinds.HandsOffOrAnswers.TailReadsField do
  @moduledoc "One clause returns a term it reads from the state: it may be a reply."
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  def build(job), do: GenServer.call(__MODULE__, {:build, job}, :infinity)
  def last, do: GenServer.call(__MODULE__, :last)

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:build, job}, from, state) do
    {_pid, ref} = spawn_monitor(fn -> exit({:built, job * 2}) end)
    {:noreply, Map.put(state, ref, from)}
  end

  def handle_call(:last, _from, state), do: state.last

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, {:built, result}}, state) do
    {from, state} = Map.pop(state, ref)
    GenServer.reply(from, {:ok, result})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}
end

for name <- [CallerA, CallerB, CallerC, CallerD, CallerE] do
  defmodule Module.concat(Argus.Test.Fixtures.Kinds.HandsOffOrAnswers, name) do
    @moduledoc "One of the five modules that wait on each server."
    alias Argus.Test.Fixtures.Kinds.HandsOffOrAnswers, as: Servers

    def defers_all(job), do: Servers.DefersAll.build(job)
    def tail_calls_module(job), do: Servers.TailCallsModule.build(job)
    def tail_calls_handed_module(job), do: Servers.TailCallsHandedModule.build(job)
    def tail_calls_handed_fun(job), do: Servers.TailCallsHandedFun.build(job)
    def tail_reads_field(job), do: Servers.TailReadsField.build(job)
  end
end
