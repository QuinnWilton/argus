defmodule Argus.Test.Fixtures.Kinds.SlicedTables do
  @moduledoc """
  Tables one `:ets.new/2` site makes per element, kept under two fields
  of a struct, and helpers handed one of them in ways that say which,
  or do not: read from a field, forwarded by a relay nothing calls,
  picked by a name the code does not show. And the same per-element
  site written as a function that calls itself.
  """

  defmodule Relayed do
    @moduledoc """
    `put/2` is handed the claims by `claim/2`, and whatever `relay/2`
    is handed by callers out of view: its table may be either.
    """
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
      owner(db, key)
      claimed(db, key)
      claim(db, key)
    end

    def claim(db, key), do: put(db.claims, key)
    def claimed(db, key), do: :ets.lookup(db.claims, key)
    def owner(db, key), do: :ets.lookup(db.owners, key)
    def relay(table, key), do: put(table, key)

    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule ByField do
    @moduledoc "Beside it: `put/2` is handed the claims and nothing else."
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
      owner(db, key)
      claimed(db, key)
      claim(db, key)
    end

    def claim(db, key), do: put_through(db.claims, key)
    def claimed(db, key), do: :ets.lookup(db.claims, key)
    def owner(db, key), do: :ets.lookup(db.owners, key)

    defp put_through(table, key), do: put(table, key)
    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule Picked do
    @moduledoc "`put/2` is handed the table a name picks where the call is made."
    defstruct [:claims, :owners]

    def new do
      tables =
        Map.new([claims: :set, owners: :set], fn {name, type} ->
          {name, :ets.new(name, [type, :public])}
        end)

      %__MODULE__{claims: tables.claims, owners: tables.owners}
    end

    def run(name, key) do
      db = new()
      :ets.lookup(db.claims, key)
      :ets.lookup(db.owners, key)
      put(pick(db, name), key)
    end

    defp pick(db, :claims), do: db.claims
    defp pick(db, _other), do: db.owners

    defp put(table, key), do: :ets.insert(table, {key, self()})
  end

  defmodule BuiltByRecursion do
    @moduledoc "The per-element site is a function that calls itself."
    defstruct [:claims, :owners]

    def new do
      tables = build([:claims, :owners], %{})
      %__MODULE__{claims: tables.claims, owners: tables.owners}
    end

    def run(key) do
      db = new()
      :ets.lookup(db.owners, key)
      :ets.insert(db.claims, {key, self()})
    end

    defp build([], tables), do: tables

    defp build([name | rest], tables),
      do: build(rest, Map.put(tables, name, :ets.new(name, [:public])))
  end

  defmodule KnownByField do
    @moduledoc """
    A reader nothing in view calls: its table is known only as the
    field it is read from, which is a field the sliced sites keep a
    table under.
    """
    def peek(db, key), do: :ets.lookup(db.claims, key)
  end
end
