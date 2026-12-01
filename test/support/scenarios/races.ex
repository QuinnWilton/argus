defmodule Argus.Test.Scenarios.Races do
  @moduledoc """
  Scenario classes of the races analysis beside the ETS claim
  `Argus.Test.Scenarios` writes itself: a name one process looks up
  and releases while a function any process may run releases it too,
  and a row a server reads and rewrites while an export deletes it.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:name_released, :row_rival]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:name_released) do
    [
      lookup: [:process_whereis, :erlang_whereis],
      release: [:process_unregister, :erlang_unregister],
      # The rival release: in a module of its own, or an export of the
      # server's module.
      rival: [:module, :export],
      callback: [:handle_call, :handle_cast]
    ]
  end

  def shapes(:row_rival) do
    [
      # The row's key: three elements, or a pair. (A bare variable for
      # a key may be any term, the rival's other key among them.)
      key: [:triple, :pair],
      rival: [:delete, :insert],
      # The repair: the rival works on a row under another key, or on
      # another table.
      repair: [:other_key, :other_table]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :name_released, callback: callback}) do
    %{
      analysis: :races,
      kind: "registry_race/unregister",
      family: "registry_race",
      function: {callback, Scenarios.callback_arity(callback)}
    }
  end

  def expectation(%{class: :row_rival}) do
    %{
      analysis: :races,
      kind: "ets_check_then_act/write",
      family: "ets_check_then_act",
      function: {:handle_cast, 2}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :name_released} = k, planted?, tag) do
    name = ":lease_#{String.downcase(tag)}"
    other = if planted?, do: name, else: ":other_#{String.downcase(tag)}"

    lookup =
      case k.lookup do
        :process_whereis -> "Process.whereis(#{name})"
        :erlang_whereis -> ":erlang.whereis(#{name})"
      end

    release = fn name ->
      case k.release do
        :process_unregister -> "Process.unregister(#{name})"
        :erlang_unregister -> ":erlang.unregister(#{name})"
      end
    end

    work =
      Scenarios.pre(k) <>
        "    if #{lookup} != nil do\n      #{release.(name)}\n    end\n"

    {call, cast} =
      case k.callback do
        :handle_call ->
          {"  def handle_call(:release, _from, state) do\n#{work}    {:reply, :ok, state}\n  end\n",
           "  def handle_cast(:poke, state), do: {:noreply, state}\n"}

        :handle_cast ->
          {"", "  def handle_cast(:release, state) do\n#{work}    {:noreply, state}\n  end\n"}
      end

    {rival_module, rival_export} =
      case k.rival do
        :module -> {"  defmodule Rival do\n    def drop, do: #{release.(other)}\n  end\n", ""}
        :export -> {"", "  def drop, do: #{release.(other)}\n"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
      "  def init(arg), do: {:ok, arg}\n" <>
      call <> Scenarios.cast_clauses(k, cast) <> rival_export <> rival_module
  end

  def body(%{class: :row_rival} = k, planted?, tag) do
    table = ":rows_#{String.downcase(tag)}"
    spare = ":spare_#{String.downcase(tag)}"

    {key, short} =
      case k.key do
        :triple -> {"{:collected, id, name}", "{id, :meta}"}
        :pair -> {"{id, name}", "{:meta, id, name}"}
      end

    read = ":ets.lookup(#{table}, #{key})"
    hit = "[{key, count, _name}] -> :ets.insert(#{table}, {key, count + 1, name})"
    miss = "[] -> :ok"

    {rival_table, rival_key} =
      cond do
        planted? -> {table, key}
        k.repair == :other_key -> {table, short}
        true -> {spare, key}
      end

    rival =
      case k.rival do
        :delete -> ":ets.delete(#{rival_table}, #{rival_key})"
        :insert -> ":ets.insert(#{rival_table}, {#{rival_key}, 0})"
      end

    own_cast =
      "  def handle_cast({:count, id, name}, state) do\n#{Scenarios.pre(k)}    case #{read} do\n      #{hit}\n      #{miss}\n    end\n\n    {:noreply, state}\n  end\n"

    "  use GenServer\n" <>
      "  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)\n" <>
      "  def init(state) do\n    :ets.new(#{table}, [:named_table, :public, :ordered_set])\n    :ets.new(#{spare}, [:named_table, :public, :ordered_set])\n    {:ok, state}\n  end\n" <>
      "  def count(id, name), do: GenServer.cast(__MODULE__, {:count, id, name})\n" <>
      Scenarios.cast_clauses(k, own_cast) <>
      "  def drop(id, name), do: {name, #{rival}}\n"
  end
end
