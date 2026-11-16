defmodule Argus.Test.Fixtures.Kinds.FieldNamesake do
  @moduledoc """
  A claim on a table known only as the field it is read from
  (`db.claims`, in a function nothing in view calls), beside a module
  that keeps a table of each element under two fields, one of them
  `claims`. Where the claim is in the keeping module, or in one that
  reads the kept table from that field, the field is that table. In
  any other module the two only share a field's name.
  """

  defmodule Keeps do
    @moduledoc """
    Reported: `claim/2` is handed the struct by callers out of view,
    and the module keeps a public table under `claims`.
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
    end

    def claimed(db, key), do: :ets.lookup(db.claims, key)
    def owner(db, key), do: :ets.lookup(db.owners, key)

    def claim(db, key) do
      case :ets.lookup(db.claims, key) do
        [] ->
          :ets.insert(db.claims, {key, self()})
          :won

        _found ->
          :lost
      end
    end
  end

  defmodule Front do
    @moduledoc """
    Reported: another module's function that callers out of view hand
    the struct, in a module whose own reader is handed one `Keeps`
    made and reads its claims.
    """
    alias Argus.Test.Fixtures.Kinds.FieldNamesake.Keeps

    def run(key) do
      db = Keeps.new()
      claimed(db, key)
    end

    def claimed(db, key), do: :ets.lookup(db.claims, key)

    def claim(db, key) do
      case :ets.lookup(db.claims, key) do
        [] ->
          :ets.insert(db.claims, {key, self()})
          :won

        _found ->
          :lost
      end
    end
  end

  defmodule Namesake do
    @moduledoc """
    Quiet: a ledger of its own, whose `claims` nothing in view makes.
    Nothing ties it to the tables `Keeps` makes.
    """
    def claim(ledger, key) do
      case :ets.lookup(ledger.claims, key) do
        [] ->
          :ets.insert(ledger.claims, {key, self()})
          :won

        _found ->
          :lost
      end
    end
  end
end
