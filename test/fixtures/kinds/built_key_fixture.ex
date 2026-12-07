defmodule Argus.Test.Fixtures.Kinds.BuiltKey do
  @moduledoc """
  A row looked up and written under a key its function builds (a rate
  limiter's `{key, window}`), with the lookup, the write or both in
  helpers the key is handed to: the pair is one where the helpers are
  handed the one key, and none where each is handed a key of its own or
  the write is one that cannot clobber. Each table is named for its
  module, so a copy of the program under other names has tables of its
  own.
  """

  defmodule ReadInHelper do
    @moduledoc "Reported: the helper looks up the key `hit/2` inserts under."
    def start, do: :ets.new(__MODULE__, [:named_table, :public])

    def hit(key, scale) do
      full_key = {key, window(scale)}

      case read_row(full_key) do
        [{_, counter}] ->
          :atomics.add_get(counter, 1, 1)

        [] ->
          :ets.insert(__MODULE__, {full_key, :atomics.new(1, signed: false)})
          hit(key, scale)
      end
    end

    def window(scale), do: div(System.system_time(:millisecond), scale)

    defp read_row(full_key) do
      answer = :ets.lookup(__MODULE__, full_key)
      :erlang.yield()
      answer
    end
  end

  defmodule BothInHelpers do
    @moduledoc "Reported: both helpers are handed the one key `hit/2` builds."
    def start, do: :ets.new(__MODULE__, [:named_table, :public])

    def hit(key, scale) do
      full_key = {key, window(scale)}

      case read_row(full_key) do
        [{_, counter}] ->
          :atomics.add_get(counter, 1, 1)

        [] ->
          write_row(full_key)
          hit(key, scale)
      end
    end

    def window(scale), do: div(System.system_time(:millisecond), scale)

    defp read_row(full_key) do
      answer = :ets.lookup(__MODULE__, full_key)
      :erlang.yield()
      answer
    end

    defp write_row(full_key) do
      :erlang.yield()
      :ets.insert(__MODULE__, {full_key, :atomics.new(1, signed: false)})
    end
  end

  defmodule AnotherKeyWritten do
    @moduledoc """
    Quiet: the write's helper is handed another key than the one looked
    up (the next window's), so the lookup decides nothing of that row.
    """
    def start, do: :ets.new(__MODULE__, [:named_table, :public])

    def hit(key, scale) do
      full_key = {key, window(scale)}

      case read_row(full_key) do
        [{_, counter}] ->
          :atomics.add_get(counter, 1, 1)

        [] ->
          write_row({key, next_window(scale)})
          0
      end
    end

    def window(scale), do: div(System.system_time(:millisecond), scale)
    def next_window(scale), do: div(System.system_time(:millisecond), scale) + 1

    defp read_row(full_key) do
      answer = :ets.lookup(__MODULE__, full_key)
      :erlang.yield()
      answer
    end

    defp write_row(full_key) do
      :erlang.yield()
      :ets.insert(__MODULE__, {full_key, :atomics.new(1, signed: false)})
    end
  end

  defmodule InsertsNewInHelper do
    @moduledoc "Quiet: the helper's write is `insert_new`, which keeps the first row."
    def start, do: :ets.new(__MODULE__, [:named_table, :public])

    def hit(key, scale) do
      full_key = {key, window(scale)}

      case read_row(full_key) do
        [{_, counter}] ->
          :atomics.add_get(counter, 1, 1)

        [] ->
          write_row(full_key)
          hit(key, scale)
      end
    end

    def window(scale), do: div(System.system_time(:millisecond), scale)

    defp read_row(full_key) do
      answer = :ets.lookup(__MODULE__, full_key)
      :erlang.yield()
      answer
    end

    defp write_row(full_key) do
      :erlang.yield()
      :ets.insert_new(__MODULE__, {full_key, :atomics.new(1, signed: false)})
    end
  end
end
