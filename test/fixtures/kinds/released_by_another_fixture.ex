defmodule Argus.Test.Fixtures.Kinds.ReleasedByAnother do
  @moduledoc """
  A server, one process, that looks a literal name up and unregisters
  it if it is there. Alone it races with nothing. Where a function any
  process may run unregisters the same name, the name can go between
  the server's lookup and its release.
  """

  defmodule Contested do
    @moduledoc "Reported: `Rival.drop/0` releases the name this server looks up and releases."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:release, _from, state) do
      if Process.whereis(:kinds_contested_lease) != nil do
        Process.unregister(:kinds_contested_lease)
      end

      {:reply, :ok, state}
    end

    defmodule Rival do
      @moduledoc "Releases the contested name from whichever process calls it."
      def drop, do: Process.unregister(:kinds_contested_lease)
    end
  end

  defmodule Uncontested do
    @moduledoc "Quiet: the only other release in view is of another name."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:release, _from, state) do
      if Process.whereis(:kinds_uncontested_lease) != nil do
        Process.unregister(:kinds_uncontested_lease)
      end

      {:reply, :ok, state}
    end

    defmodule Bystander do
      @moduledoc "Releases a name the server does not touch."
      def drop, do: Process.unregister(:kinds_bystander_lease)
    end
  end
end
