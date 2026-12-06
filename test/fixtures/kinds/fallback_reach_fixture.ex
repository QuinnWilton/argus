defmodule Argus.Test.Fixtures.Kinds.FallbackReach do
  @moduledoc """
  Ways a server's pid reaches a call that the points-to stage's
  field-insensitive pass follows by rules of its own, which only Ash
  and Phoenix LiveView reached: the stage runs that pass when a program
  outgrows the full stage's budget, and it must still find the targets
  the full stage finds. Each module starts a server and asks it, the
  pid going by one of those ways. Distilled from Ash's generators
  (`Ash.Generator.once/2`), its option maps and the maps it folds over.
  """

  defmodule Server do
    @moduledoc "The process each module starts and asks."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @doc "Starts a server and answers its pid alone."
    def start(arg) do
      {:ok, pid} = GenServer.start_link(__MODULE__, arg)
      pid
    end

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:ping, _from, state), do: {:reply, :pong, state}
  end

  defmodule KeptBarePid do
    @moduledoc "The start is a function of the server's that answers the pid alone."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run do
      pid = Server.start(:bare)
      GenServer.call(pid, :ping)
    end
  end

  defmodule KeyedByPid do
    @moduledoc "The pid is a key of a map, and the call is made for each pair of it."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run(status) do
      {:ok, pid} = Server.start_link(:keyed)
      workers = %{pid => status}
      for {worker, _status} <- workers, do: GenServer.call(worker, :ping)
    end
  end

  defmodule PassedThrough do
    @moduledoc "The pid goes through a function that answers its argument."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run do
      {:ok, pid} = Server.start_link(:passed)
      GenServer.call(checked(pid), :ping)
    end

    defp checked(pid) when is_pid(pid), do: pid
  end

  defmodule CapturedField do
    @moduledoc "A task's closure captures a term and reads the pid from a field of it."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run do
      {:ok, pid} = Server.start_link(:field)
      context = %{server: pid, attempts: 0}
      Task.start(fn -> GenServer.call(context.server, :ping) end)
    end
  end

  defmodule CapturedNested do
    @moduledoc "The same, the pid two fields down in the captured term."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run do
      {:ok, pid} = Server.start_link(:nested)
      context = %{session: %{server: pid}, attempts: 0}
      Task.start(fn -> GenServer.call(context.session.server, :ping) end)
    end
  end

  defmodule CapturedUnderComputedKey do
    @moduledoc "The same, the inner term stored under a key computed at run time."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run(name) do
      {:ok, pid} = Server.start_link(:computed)
      registry = %{name => %{server: pid}}
      Task.start(fn -> GenServer.call(registry.primary.server, :ping) end)
    end
  end

  defmodule CapturedForHelper do
    @moduledoc "A task's closure captures the pid and hands it to the helper that calls."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run do
      {:ok, pid} = Server.start_link(:helper)
      Task.start(fn -> ask(pid) end)
    end

    defp ask(server), do: GenServer.call(server, :ping)
  end

  defmodule ListOrMap do
    @moduledoc "The pid is a key of a map handed to a function that also takes a list of pairs."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run(status) do
      {:ok, pid} = Server.start_link(:either)
      first(%{pid => status})
    end

    defp first([{worker, _status} | _rest]), do: GenServer.call(worker, :ping)
    defp first(workers) when is_map(workers), do: first(Map.to_list(workers))
  end

  defmodule HandsThePair do
    @moduledoc """
    The call is handed a pair that holds the pid in its second place,
    where the runtime reads a node: a pass that follows fields names no
    target for it, and one that does not names the server.
    """
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run do
      {:ok, pid} = Server.start_link(:pair)
      context = %{session: {:primary, pid}, attempts: 0}
      Task.start(fn -> GenServer.call(context.session, :ping) end)
    end
  end

  defmodule HandsAnEntry do
    @moduledoc "The same, the pair stored under a key computed at run time."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run(name) do
      {:ok, pid} = Server.start_link(:entry)
      waiting = %{name => {:primary, pid}}
      Task.start(fn -> GenServer.call(waiting.primary, :ping) end)
    end
  end

  defmodule NeverHanded do
    @moduledoc "Quiet: the call's pid comes from the caller, and the started server goes nowhere."
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def run(other) do
      {:ok, _pid} = Server.start_link(:unused)
      Task.start(fn -> ask(other) end)
    end

    defp ask(server), do: GenServer.call(server, :ping)
  end

  defmodule StateIsAStart do
    @moduledoc """
    `init/1` answers a start's own `{:ok, pid}`, through a function that
    answers its argument: the server's state is the pid, and a callback
    asks it.
    """
    use GenServer
    alias Argus.Test.Fixtures.Kinds.FallbackReach.Server

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: checked(Server.start_link(arg))

    @impl true
    def handle_call(:ask, _from, worker), do: {:reply, GenServer.call(worker, :ping), worker}

    defp checked({:ok, pid} = started) when is_pid(pid), do: started
  end

  defmodule StateIsItsArgument do
    @moduledoc """
    The same server with no start: `init/1` answers `{:ok, arg}` through
    the same function, and the state is whatever its starter handed it.
    """
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: checked({:ok, arg})

    @impl true
    def handle_call(:ask, _from, worker), do: {:reply, GenServer.call(worker, :ping), worker}

    defp checked({:ok, pid} = started) when is_pid(pid), do: started
  end
end
