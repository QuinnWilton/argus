defmodule Argus.Test.Fixtures.Kinds.TransactionRoutes do
  @moduledoc """
  Transactions opened by other routes than a repo's `transaction/1`
  handed its closure in place: Postgrex's own `transaction/2`, as
  Realtime and Sequin open one on a connection, and a closure
  handed to an `Ecto.Multi` the repo then runs, as NervesHub does.

  Each body writes a shared table, which a rollback does not undo.
  """

  defmodule Repo do
    @moduledoc false
    @behaviour Ecto.Repo

    def transaction(fun), do: fun.()
    def insert(row), do: {:ok, row}
  end

  defmodule OnAConnection do
    @moduledoc "Reported: the write is inside Postgrex's transaction."
    @compile {:no_warn_undefined, [Postgrex]}

    def save(conn, row) do
      Postgrex.transaction(conn, fn conn ->
        Postgrex.query!(conn, "insert into rows values ($1)", [row.id])
        :ets.insert(:routes_cache, {row.id, row})
      end)
    end
  end

  defmodule AfterTheConnection do
    @moduledoc "Quiet: the same write once Postgrex's transaction is over."
    @compile {:no_warn_undefined, [Postgrex]}

    def save(conn, row) do
      result =
        Postgrex.transaction(conn, fn conn ->
          Postgrex.query!(conn, "insert into rows values ($1)", [row.id])
        end)

      :ets.insert(:routes_cache, {row.id, row})
      result
    end
  end

  defmodule ThroughAMulti do
    @moduledoc "Reported: the function's one closure is a step of the multi the repo runs."
    @compile {:no_warn_undefined, [Ecto.Multi]}
    alias Argus.Test.Fixtures.Kinds.TransactionRoutes.Repo

    def save(row) do
      Ecto.Multi.new()
      |> Ecto.Multi.run(:cache, fn _repo, _changes ->
        {:ok, :ets.insert(:routes_cache, {row.id, row})}
      end)
      |> Repo.transaction()
    end
  end

  defmodule ThroughTwoSteps do
    @moduledoc """
    Quiet: the function builds two closures and hands the transaction
    neither, so which runs inside it is not said.
    """
    @compile {:no_warn_undefined, [Ecto.Multi]}
    alias Argus.Test.Fixtures.Kinds.TransactionRoutes.Repo

    def save(row) do
      Ecto.Multi.new()
      |> Ecto.Multi.run(:row, fn _repo, _changes -> Repo.insert(row) end)
      |> Ecto.Multi.run(:cache, fn _repo, _changes ->
        {:ok, :ets.insert(:routes_cache, {row.id, row})}
      end)
      |> Repo.transaction()
    end
  end

  defmodule ThroughAWrapper do
    @moduledoc """
    Reported: the closure is handed to a helper that hands it on as the
    transaction's body.
    """
    alias Argus.Test.Fixtures.Kinds.TransactionRoutes.Repo

    def save(row) do
      in_transaction(fn -> :ets.insert(:routes_cache, {row.id, row}) end)
    end

    defp in_transaction(fun), do: Repo.transaction(fun)
  end

  defmodule Wrapper do
    @moduledoc "Another module's wrapper of the transaction, and of that wrapper."
    alias Argus.Test.Fixtures.Kinds.TransactionRoutes.Repo

    def run(fun), do: Repo.transaction(fun)
    def run_logged(label, fun), do: {label, run(fun)}

    def run_then(fun) do
      result = Repo.transaction(fn -> Repo.insert(:audit) end)
      fun.()
      result
    end
  end

  defmodule ThroughAnothersWrapper do
    @moduledoc "Reported: the wrapper is another module's, behind one more."
    alias Argus.Test.Fixtures.Kinds.TransactionRoutes.Wrapper

    def save(row) do
      Wrapper.run_logged(:save, fn -> :ets.insert(:routes_cache, {row.id, row}) end)
    end
  end

  defmodule AfterTheWrapper do
    @moduledoc """
    Quiet: the helper runs the closure it is handed once its own
    transaction is over.
    """
    alias Argus.Test.Fixtures.Kinds.TransactionRoutes.Wrapper

    def save(row) do
      Wrapper.run_then(fn -> :ets.insert(:routes_cache, {row.id, row}) end)
    end
  end
end
