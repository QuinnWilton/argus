defmodule Argus.Test.Fixtures.Kinds.TupleKeyLonger do
  @moduledoc """
  A recorder, one named process, that reads and rewrites the row under
  a three-element key in a public table, beside an export any process
  may call that deletes a row. A delete under a two-element key is of
  another row. A delete under the recorder's own key can land between
  its lookup and its insert.
  """

  defmodule ShorterRival do
    @moduledoc "Quiet: the export deletes `{id, :meta}`, a key of two elements."
    use GenServer

    @table :kinds_tuple_key_shorter

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(@table, [:named_table, :public, :ordered_set])
      {:ok, state}
    end

    def count(id, name), do: GenServer.cast(__MODULE__, {:count, id, name})

    @impl true
    def handle_cast({:count, id, name}, state) do
      case :ets.lookup(@table, {:collected, id, name}) do
        [{key, count}] -> :ets.insert(@table, {key, count + 1})
        [] -> :ok
      end

      {:noreply, state}
    end

    def drop(id), do: :ets.delete(@table, {id, :meta})
  end

  defmodule SameRival do
    @moduledoc "Reported: the export deletes `{:collected, id, name}`, the recorder's row."
    use GenServer

    @table :kinds_tuple_key_same

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state) do
      :ets.new(@table, [:named_table, :public, :ordered_set])
      {:ok, state}
    end

    def count(id, name), do: GenServer.cast(__MODULE__, {:count, id, name})

    @impl true
    def handle_cast({:count, id, name}, state) do
      case :ets.lookup(@table, {:collected, id, name}) do
        [{key, count}] -> :ets.insert(@table, {key, count + 1})
        [] -> :ok
      end

      {:noreply, state}
    end

    def drop(id, name), do: :ets.delete(@table, {:collected, id, name})
  end
end
