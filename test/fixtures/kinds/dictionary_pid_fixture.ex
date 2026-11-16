defmodule Argus.Test.Fixtures.Kinds.DictionaryPid do
  @moduledoc """
  A server's pid kept in the process dictionary and read back before a
  call, by ways other than handing the read value straight to the call.
  Distilled from Ash, which keeps its context in the dictionary and
  reads it through helpers, into terms and under other keys.

  Each module's `run/0` puts the pid and then asks, in one process, so
  the read names what was put.
  """

  defmodule Server do
    @moduledoc "The process each module starts and asks."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:ping, _from, state), do: {:reply, :pong, state}
  end

  defmodule IntoField do
    @moduledoc "The read value is stored in a field of a term, and the call reads the field."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      {:ok, pid} = Server.start_link(:field)
      Process.put(:fixture_field_server, pid)
      ask()
    end

    defp ask do
      context = %{server: Process.get(:fixture_field_server), retries: 0}
      GenServer.call(context.server, :ping)
    end
  end

  defmodule UnderAnotherKey do
    @moduledoc "The read value is put again under a second key, which the call reads."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      {:ok, pid} = Server.start_link(:rekeyed)
      Process.put(:fixture_first_key, pid)
      Process.put(:fixture_second_key, Process.get(:fixture_first_key))
      GenServer.call(Process.get(:fixture_second_key), :ping)
    end
  end

  defmodule ThroughHelpers do
    @moduledoc "The key is read by a helper of a helper."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      {:ok, pid} = Server.start_link(:helpers)
      Process.put(:fixture_helper_server, pid)
      GenServer.call(current(), :ping)
    end

    defp current, do: lookup()
    defp lookup, do: Process.get(:fixture_helper_server)
  end

  defmodule UpdatedTerm do
    @moduledoc "The dictionary holds a term with the pid in a field, read back and updated."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      {:ok, pid} = Server.start_link(:updated)
      Process.put(:fixture_context, %{server: pid, retries: 0})
      ask()
    end

    defp ask do
      context = %{Process.get(:fixture_context) | retries: 1}
      GenServer.call(context.server, :ping)
    end
  end

  defmodule PutElsewhere do
    @moduledoc "The key is put by a process this one spawns: the read here names nothing."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      spawn(fn ->
        {:ok, pid} = Server.start_link(:elsewhere)
        Process.put(:fixture_elsewhere_server, pid)
      end)

      ask()
    end

    defp ask do
      context = %{server: Process.get(:fixture_elsewhere_server), retries: 0}
      GenServer.call(context.server, :ping)
    end
  end

  defmodule RegisteredFromDictionary do
    @moduledoc "The read value is registered under a name, and the call is to the name."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      {:ok, pid} = Server.start_link(:registered)
      Process.put(:fixture_registered_server, pid)
      Process.register(Process.get(:fixture_registered_server), :fixture_dictionary_name)
      GenServer.call(:fixture_dictionary_name, :ping)
    end
  end

  defmodule RegisteredUnderSecondName do
    @moduledoc "A pid registered under one name is looked up and registered under a second, which the call names."
    alias Argus.Test.Fixtures.Kinds.DictionaryPid.Server

    def run do
      {:ok, pid} = Server.start_link(:renamed)
      Process.register(pid, :fixture_first_name)
      Process.register(Process.whereis(:fixture_first_name), :fixture_second_name)
      GenServer.call(:fixture_second_name, :ping)
    end
  end
end
