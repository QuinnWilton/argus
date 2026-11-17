defmodule Argus.Test.Fixtures.Kinds.RetryAfterConnect do
  @moduledoc """
  A server that connects in `init/1` and arms a timer: one whose
  handler connects again, and one whose handler only reports.

  A connect in `init/1` with no way to try again later exhausts the
  supervisor's restart budget while the service is down. A timer is a
  way to try again only where what it runs connects.
  """

  defmodule TimerOnlyReports do
    @moduledoc "Reported: the module's one deferral is a metrics tick, which never connects."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      {:ok, sock} = :gen_tcp.connect(~c"db.internal", 5432, [], 5_000)
      Process.send_after(self(), :report, 1_000)
      {:ok, %{sock: sock, opts: opts}}
    end

    @impl true
    def handle_info(:report, state) do
      Process.send_after(self(), :report, 1_000)
      {:noreply, state}
    end
  end

  defmodule TimerReconnects do
    @moduledoc "Quiet: the timer's handler connects again."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      {:ok, sock} = :gen_tcp.connect(~c"db.internal", 5432, [], 5_000)
      {:ok, %{sock: sock, opts: opts}}
    end

    @impl true
    def handle_info(:reconnect, state) do
      case :gen_tcp.connect(~c"db.internal", 5432, [], 5_000) do
        {:ok, sock} ->
          {:noreply, %{state | sock: sock}}

        {:error, _reason} ->
          Process.send_after(self(), :reconnect, 1_000)
          {:noreply, state}
      end
    end
  end
end
