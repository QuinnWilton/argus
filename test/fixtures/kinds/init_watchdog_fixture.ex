defmodule Argus.Test.Fixtures.Kinds.InitWatchdog do
  @moduledoc """
  A watchdog `init/1` arms and cancels with no flush. A message it
  delivered while `init/1` blocked is taken after `init/1` returns by a
  `handle_info/2` clause for it: the clause takes a tuple message by its
  first element, as it takes an atom by itself.
  """

  defmodule TupleTaken do
    @moduledoc "Reported: the watchdog's message is a tuple, and a clause takes it by its tag."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      ref = Process.send_after(self(), {:watchdog, :init}, 5_000)
      sock = :gen_tcp.connect(Keyword.fetch!(opts, :host), 80, [:binary])
      Process.cancel_timer(ref)
      {:ok, %{sock: sock}}
    end

    @impl true
    def handle_info({:watchdog, phase}, s), do: {:stop, {:watchdog, phase}, s}
    def handle_info(_msg, s), do: {:noreply, s}
  end

  defmodule AtomTaken do
    @moduledoc "Reported: the same watchdog with an atom for its message."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      ref = Process.send_after(self(), :watchdog, 5_000)
      sock = :gen_tcp.connect(Keyword.fetch!(opts, :host), 80, [:binary])
      Process.cancel_timer(ref)
      {:ok, %{sock: sock}}
    end

    @impl true
    def handle_info(:watchdog, s), do: {:stop, :watchdog, s}
    def handle_info(_msg, s), do: {:noreply, s}
  end

  defmodule TupleDropped do
    @moduledoc "Quiet: no clause names the tuple's tag, and the catch-all drops the leftover."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      ref = Process.send_after(self(), {:watchdog, :init}, 5_000)
      sock = :gen_tcp.connect(Keyword.fetch!(opts, :host), 80, [:binary])
      Process.cancel_timer(ref)
      {:ok, %{sock: sock}}
    end

    @impl true
    def handle_info({:tick, _n}, s), do: {:noreply, s}
    def handle_info(_msg, s), do: {:noreply, s}
  end

  defmodule TupleFlushed do
    @moduledoc "Quiet: `init/1` takes the tuple out of the mailbox after the cancel."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      ref = Process.send_after(self(), {:watchdog, :init}, 5_000)
      sock = :gen_tcp.connect(Keyword.fetch!(opts, :host), 80, [:binary])
      Process.cancel_timer(ref)

      receive do
        {:watchdog, _phase} -> :ok
      after
        0 -> :ok
      end

      {:ok, %{sock: sock}}
    end

    @impl true
    def handle_info({:watchdog, phase}, s), do: {:stop, {:watchdog, phase}, s}
    def handle_info(_msg, s), do: {:noreply, s}
  end
end
