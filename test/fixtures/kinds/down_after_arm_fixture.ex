defmodule Argus.Test.Fixtures.Kinds.DownAfterArm do
  @moduledoc """
  A manager that monitors a child a supervisor restarts and starts it
  again itself when the child goes down: two restart authorities. Its
  handler has a clause for a wider tuple before the `:DOWN` clause.

  The compiler selects on the tuple's arity and lays the arms out one
  after another, so the `:DOWN` arm follows the other arm's call in the
  listing. A reading that takes the registers after that call for the
  `:DOWN` arm's sees no message there, and no `:DOWN` handler.
  """

  defmodule Conn do
    @moduledoc "The child: restarted by its supervisor."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}
  end

  defmodule WiderClauseFirst do
    @moduledoc "Reported: the `:DOWN` clause, after a clause for a six-tuple, starts the child again."

    use GenServer

    alias Argus.Test.Fixtures.Kinds.DownAfterArm.Conn
    alias Argus.Test.Fixtures.Kinds.DownAfterArm.ConnSup

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:connect, _from, state), do: {:reply, :ok, connect(state)}

    @impl true
    def handle_info({:response, pid, ref, fin, status, headers}, state),
      do: {:noreply, note(state, {pid, ref, fin, status, headers})}

    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state),
      do: {:noreply, connect(state)}

    defp note(state, response), do: Map.put(state, :last, response)

    defp connect(state) do
      {:ok, pid} = DynamicSupervisor.start_child(ConnSup, {Conn, []})
      ref = Process.monitor(pid)
      Map.put(state, ref, pid)
    end
  end

  defmodule RetryAfterWiderClause do
    @moduledoc "Quiet: the clause that starts the child again takes a retry, not a `:DOWN`."

    use GenServer

    alias Argus.Test.Fixtures.Kinds.DownAfterArm.Conn
    alias Argus.Test.Fixtures.Kinds.DownAfterArm.ConnSup

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:connect, _from, state), do: {:reply, :ok, connect(state)}

    @impl true
    def handle_info({:response, pid, ref, fin, status, headers}, state),
      do: {:noreply, note(state, {pid, ref, fin, status, headers})}

    def handle_info({:retry, _ref, :process, _pid, _reason}, state),
      do: {:noreply, connect(state)}

    defp note(state, response), do: Map.put(state, :last, response)

    defp connect(state) do
      {:ok, pid} = DynamicSupervisor.start_child(ConnSup, {Conn, []})
      ref = Process.monitor(pid)
      Map.put(state, ref, pid)
    end
  end

  defmodule InfoArmAfterCast do
    @moduledoc "Reported: a state machine whose `:info` arm, after the `:cast` arm's call, takes the `:DOWN`."

    @behaviour :gen_statem

    alias Argus.Test.Fixtures.Kinds.DownAfterArm.Conn
    alias Argus.Test.Fixtures.Kinds.DownAfterArm.ConnSup

    def start_link(opts), do: :gen_statem.start_link(__MODULE__, opts, [])

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(data), do: {:ok, :connected, data}

    @impl true
    def handle_event(:cast, {:note, value}, _state, data), do: {:keep_state, note(data, value)}

    def handle_event({:call, from}, :connect, _state, data),
      do: {:keep_state, connect(data), [{:reply, from, :ok}]}

    def handle_event(:info, {:DOWN, _ref, :process, _pid, _reason}, _state, data),
      do: {:keep_state, connect(data)}

    defp note(data, value), do: Map.put(data, :last, value)

    defp connect(data) do
      {:ok, pid} = DynamicSupervisor.start_child(ConnSup, {Conn, []})
      Map.put(data, Process.monitor(pid), pid)
    end
  end
end
