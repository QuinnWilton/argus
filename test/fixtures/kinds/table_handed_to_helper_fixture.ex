defmodule Argus.Test.Fixtures.Kinds.TableHandedToHelper do
  @moduledoc """
  A lookup that finds no row decides an insert, where the insert is made
  by a helper that is handed the table its caller reads from a field.
  Distilled from BB's robot state, whose readers and writers take the
  table their caller reads from the state (`get_all_schemas(state.table)`).

  The first modules keep a table, or two from two sites, in a map. The
  last two keep two tables that one `:ets.new/2` site makes under two
  fields of a struct, as roux's database does: there the field the
  caller reads is what tells the helper's table from its sibling.
  """

  defmodule Inline do
    @moduledoc "Reported: the lookup and the insert both read the table from the field."
    def run(key) do
      state = %{table: :ets.new(:handed_inline, [:public]), claims: 0}
      spawn(fn -> claim(state, key) end)
      claim(state, key)
    end

    def claim(state, key) do
      case :ets.lookup(state.table, key) do
        [] ->
          :ets.insert(state.table, {key, self()})
          :won

        _found ->
          :lost
      end
    end
  end

  defmodule ThroughHelper do
    @moduledoc "The same claim, the insert made by a helper handed `state.table`."
    def run(key) do
      state = %{table: :ets.new(:handed_helper, [:public]), claims: 0}
      spawn(fn -> claim(state, key) end)
      claim(state, key)
    end

    def claim(state, key) do
      case :ets.lookup(state.table, key) do
        [] ->
          put(state.table, key)
          :won

        _found ->
          :lost
      end
    end

    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule LookupByHelper do
    @moduledoc "The same claim, the lookup made by a helper handed `state.table`."
    def run(key) do
      state = %{table: :ets.new(:handed_lookup, [:public]), claims: 0}
      spawn(fn -> claim(state, key) end)
      claim(state, key)
    end

    def claim(state, key) do
      case get(state.table, key) do
        [] ->
          :ets.insert(state.table, {key, self()})
          :won

        _found ->
          :lost
      end
    end

    defp get(table, key), do: :ets.lookup(table, key)
  end

  defmodule BothByHelpers do
    @moduledoc "The same claim, the lookup and the insert each made by a helper handed `state.table`."
    def run(key) do
      state = %{table: :ets.new(:handed_both, [:public]), claims: 0}
      spawn(fn -> claim(state, key) end)
      claim(state, key)
    end

    def claim(state, key) do
      case get(state.table, key) do
        [] ->
          put(state.table, key)
          :won

        _found ->
          :lost
      end
    end

    defp get(table, key), do: :ets.lookup(table, key)
    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule OtherField do
    @moduledoc """
    Quiet: two tables from two sites under two fields. The helper is handed the log,
    which the function reads itself, and the lookup read the claims.
    """
    def run(key) do
      state = %{
        table: :ets.new(:handed_claims, [:public]),
        log: :ets.new(:handed_log, [:public, :bag])
      }

      spawn(fn -> claim(state, key) end)
      claim(state, key)
    end

    def claim(state, key) do
      case :ets.lookup(state.table, key) do
        [] ->
          put(state.log, key)
          :ets.member(state.log, key)

        _found ->
          :lost
      end
    end

    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule HelpersOnTwoFields do
    @moduledoc "Quiet: the lookup's helper is handed the claims, the insert's helper the log."
    def run(key) do
      state = %{
        table: :ets.new(:helpers_claims, [:public]),
        log: :ets.new(:helpers_log, [:public, :bag])
      }

      spawn(fn -> claim(state, key) end)
      claim(state, key)
    end

    def claim(state, key) do
      case get(state.table, key) do
        [] ->
          put(state.log, key)
          :won

        _found ->
          :lost
      end
    end

    defp get(table, key), do: :ets.lookup(table, key)
    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule SameOfTwo do
    @moduledoc "The helper is handed the claims table, which the lookup read."
    defstruct [:claims, :owners]

    def new do
      tables =
        Map.new([claims: :set, owners: :set], fn {name, type} ->
          {name, :ets.new(name, [type, :public])}
        end)

      %__MODULE__{claims: tables.claims, owners: tables.owners}
    end

    def run(key) do
      db = new()
      spawn(fn -> claim(db, key) end)
      owner(db, key)
      claim(db, key)
    end

    def claim(db, key) do
      case :ets.lookup(db.claims, key) do
        [] ->
          put(db.claims, key)
          :won

        _found ->
          :lost
      end
    end

    def owner(db, key), do: :ets.lookup(db.owners, key)

    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule OtherOfTwo do
    @moduledoc "Quiet: the helper is handed the owners table, and the lookup read the claims table."
    defstruct [:claims, :owners]

    def new do
      tables =
        Map.new([claims: :set, owners: :set], fn {name, type} ->
          {name, :ets.new(name, [type, :public])}
        end)

      %__MODULE__{claims: tables.claims, owners: tables.owners}
    end

    def run(key) do
      db = new()
      spawn(fn -> claim(db, key) end)
      owner(db, key)
      claim(db, key)
    end

    def claim(db, key) do
      case :ets.lookup(db.claims, key) do
        [] ->
          put(db.owners, key)
          :won

        _found ->
          :lost
      end
    end

    def owner(db, key), do: :ets.lookup(db.owners, key)

    defp put(table, key), do: :ets.insert(table, {key, self()})
  end
end
