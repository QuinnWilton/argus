defmodule Argus.Test.Fixtures.Kinds.DictionaryTable do
  @moduledoc """
  A counter table each calling process makes for itself and keeps in
  its dictionary. Kept there alone, no other process holds it, and a
  read that decides a write on it races with nothing. Handed to a
  process it starts, as an argument or in a closure, the table has
  left its maker.
  """

  defmodule KeptAlone do
    @moduledoc "Quiet: the table goes nowhere but the dictionary."
    def bump(key) do
      tab = table()

      case :ets.lookup(tab, key) do
        [] -> :ets.insert(tab, {key, 1})
        [{^key, n}] -> :ets.insert(tab, {key, n + 1})
      end
    end

    defp table do
      case Process.get(:dictionary_kept) do
        nil ->
          t = :ets.new(:dictionary_kept, [:public])
          Process.put(:dictionary_kept, t)
          t

        t ->
          t
      end
    end
  end

  defmodule HandedToSpawn do
    @moduledoc "Reported: the table is an argument of a process the maker spawns."
    def bump(key) do
      tab = table()

      case :ets.lookup(tab, key) do
        [] -> :ets.insert(tab, {key, 1})
        [{^key, n}] -> :ets.insert(tab, {key, n + 1})
      end
    end

    defp table do
      case Process.get(:dictionary_spawned) do
        nil ->
          t = :ets.new(:dictionary_spawned, [:public])
          Process.put(:dictionary_spawned, t)
          spawn(__MODULE__, :audit, [t])
          t

        t ->
          t
      end
    end

    def audit(table), do: :ets.insert(table, {:audited, 1})
  end

  defmodule CapturedBySpawn do
    @moduledoc "Reported: a closure the maker spawns captured the table."
    def bump(key) do
      tab = table()

      case :ets.lookup(tab, key) do
        [] -> :ets.insert(tab, {key, 1})
        [{^key, n}] -> :ets.insert(tab, {key, n + 1})
      end
    end

    defp table do
      case Process.get(:dictionary_captured) do
        nil ->
          t = :ets.new(:dictionary_captured, [:public])
          Process.put(:dictionary_captured, t)
          spawn(fn -> :ets.insert(t, {:audited, 1}) end)
          t

        t ->
          t
      end
    end
  end

  defmodule CapturedByEach do
    @moduledoc "Quiet: a closure that captured the table runs in the maker's own process."
    def bump(key) do
      tab = table()

      case :ets.lookup(tab, key) do
        [] -> :ets.insert(tab, {key, 1})
        [{^key, n}] -> :ets.insert(tab, {key, n + 1})
      end
    end

    defp table do
      case Process.get(:dictionary_each) do
        nil ->
          t = :ets.new(:dictionary_each, [:public])
          Process.put(:dictionary_each, t)
          Enum.each([:audited], fn row -> :ets.insert(t, {row, 1}) end)
          t

        t ->
          t
      end
    end
  end
end
