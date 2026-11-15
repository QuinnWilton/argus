defmodule Argus.Test.Fixtures.Kinds.TransactionEffects do
  @moduledoc """
  Effects a rollback cannot undo, one module for each category, each
  beside the same effect after the commit. Distilled from Sequin
  (`Sequin.YamlLoader.apply_from_yml/3`, a `:global.trans` in a callee of
  the transaction's closure) and its siblings in the corpus.
  """

  defmodule Repo do
    @moduledoc false
    @behaviour Ecto.Repo

    def transaction(fun), do: fun.()
    def insert(row), do: {:ok, row}
  end

  defmodule Health do
    @moduledoc "The effects, each in a function of its own."
    def lock(row), do: :global.trans({:health, self()}, fn -> row end)
    def cache(row), do: :ets.insert(:health_cache, {row.id, row})
    def export(row), do: File.write!("/var/health/#{row.id}", row.body)
    def notify(row), do: System.cmd("notify-send", [row.body])
  end

  defmodule LocksInside do
    @moduledoc "Reported: a cluster-wide lock taken while the transaction is open."
    def save(row) do
      Repo.transaction(fn ->
        Repo.insert(row)
        Health.lock(row)
      end)
    end
  end

  defmodule LocksAfter do
    @moduledoc "Quiet: the same callee, after the commit."
    def save(row) do
      with {:ok, row} <- Repo.transaction(fn -> Repo.insert(row) end), do: Health.lock(row)
    end
  end

  defmodule ReadsNodeInside do
    @moduledoc "Quiet: the node's name is read, and nothing is done to the cluster."
    def save(row), do: Repo.transaction(fn -> Repo.insert({node(), row}) end)
  end

  defmodule CachesInside do
    @moduledoc "Reported: a shared table written while the transaction is open."
    def save(row) do
      Repo.transaction(fn ->
        Repo.insert(row)
        Health.cache(row)
      end)
    end
  end

  defmodule CachesAfter do
    @moduledoc "Quiet: the table is written once the row is committed."
    def save(row) do
      with {:ok, row} <- Repo.transaction(fn -> Repo.insert(row) end), do: Health.cache(row)
    end
  end

  defmodule ReadsTableInside do
    @moduledoc "Quiet: a lookup changes nothing a rollback would have to undo."
    def save(row) do
      Repo.transaction(fn -> Repo.insert({:ets.lookup(:health_cache, row.id), row}) end)
    end
  end

  defmodule WritesFileInside do
    @moduledoc "Reported: a file written while the transaction is open."
    def save(row) do
      Repo.transaction(fn ->
        Repo.insert(row)
        Health.export(row)
      end)
    end
  end

  defmodule WritesFileAfter do
    @moduledoc "Quiet: the file is written once the row is committed."
    def save(row) do
      with {:ok, row} <- Repo.transaction(fn -> Repo.insert(row) end), do: Health.export(row)
    end
  end

  defmodule RunsProgramInside do
    @moduledoc "Reported: an external program run while the transaction is open."
    def save(row) do
      Repo.transaction(fn ->
        Repo.insert(row)
        Health.notify(row)
      end)
    end
  end

  defmodule RunsProgramAfter do
    @moduledoc "Quiet: the program runs once the row is committed."
    def save(row) do
      with {:ok, row} <- Repo.transaction(fn -> Repo.insert(row) end), do: Health.notify(row)
    end
  end
end
