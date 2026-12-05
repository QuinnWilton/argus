defmodule Argus.Findings.Scope do
  @moduledoc false

  # The table a build's finding builders look instructions up in.
  #
  # A builder is handed a row and answers a finding
  # (`c:Argus.Analysis.finding/2`); the anchors it makes name
  # instructions by ID, and an ID says where it is only through a table
  # (`Argus.Sites`). `Argus.Findings.Build` runs the builders of one build
  # inside `with_sites/2`, and `Argus.Findings.Anchor`,
  # `Argus.Findings.Names` and `Argus.Findings.Rows` ask `fetch/1` and
  # `func_of/1`, so no builder carries the table and none reads an ID's
  # text.
  #
  # The table is the calling process's, for the length of the call, and
  # each ID asked about is looked up once. Outside any `with_sites/2` the
  # lookup is by the ID's spelling (`Argus.Sites.spelled/0`): a builder
  # called on a row written by hand answers as it does in a build of rows
  # with no program behind them.

  alias Argus.InstrId
  alias Argus.Sites

  @sites {__MODULE__, :sites}
  @found {__MODULE__, :found}

  @doc "Runs `fun` with `sites` as the table `fetch/1` and `func_of/1` read."
  @spec with_sites(Sites.t(), (-> result)) :: result when result: var
  def with_sites(%Sites{} = sites, fun) when is_function(fun, 0) do
    outer = {Process.put(@sites, sites), Process.put(@found, %{})}

    try do
      fun.()
    after
      restore(@sites, elem(outer, 0))
      restore(@found, elem(outer, 1))
    end
  end

  defp restore(key, nil), do: Process.delete(key)
  defp restore(key, value), do: Process.put(key, value)

  @doc "The instruction `id` names in the table in scope, or `:error`."
  @spec fetch(String.t()) :: {:ok, InstrId.t()} | :error
  def fetch(id) when is_binary(id) do
    case Process.get(@sites) do
      nil ->
        Sites.fetch(Sites.spelled(), id)

      sites ->
        found = Process.get(@found)

        case found do
          %{^id => answer} ->
            answer

          _ ->
            answer = Sites.fetch(sites, id)
            Process.put(@found, Map.put(found, id, answer))
            answer
        end
    end
  end

  @doc "The ID of the function `id` is an instruction of, by the table in scope."
  @spec func_of(String.t()) :: {:ok, String.t()} | :error
  def func_of(id) when is_binary(id) do
    with {:ok, %InstrId{module: module, func: func, arity: arity}} <- fetch(id) do
      {:ok, InstrId.func_id(module, func, arity)}
    end
  end
end
