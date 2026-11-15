defmodule Argus.Test.Fixtures.Kinds.AppliedByName do
  @moduledoc """
  A call made with `apply/3` on a list of arguments built beforehand,
  as Ash Admin's actor plug calls the plug its configuration names
  (`args = [conn]; apply(@plug, :set_actor_session, args)`). The
  arguments are a variable, so the compiler emits an apply, and what it
  calls is read from what reaches it.

  The callee writes a shared table, inside a transaction.
  """

  defmodule Repo do
    @moduledoc false
    @behaviour Ecto.Repo

    def transaction(fun), do: fun.()
    def insert(row), do: {:ok, row}
  end

  defmodule Cache do
    @moduledoc "The effect a rollback cannot undo."
    def store(row), do: :ets.insert(:applied_cache, {row.id, row})
  end

  defmodule AppliesNamed do
    @moduledoc "Reported: the module and the function are spelled where the apply is made."
    alias Argus.Test.Fixtures.Kinds.AppliedByName.{Cache, Repo}

    def save(row) do
      Repo.transaction(fn ->
        Repo.insert(row)
        args = [row]
        apply(Cache, :store, args)
      end)
    end
  end

  defmodule AppliesHandedIn do
    @moduledoc "Quiet: the module is the caller's to name, and nothing says which it is."
    alias Argus.Test.Fixtures.Kinds.AppliedByName.Repo

    def save(row, cache) do
      Repo.transaction(fn ->
        Repo.insert(row)
        args = [row]
        apply(cache, :store, args)
      end)
    end
  end
end
