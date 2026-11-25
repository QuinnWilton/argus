defmodule Argus.Test.Scenarios.Ets do
  @moduledoc """
  Scenario classes of the ETS analysis: a named table a server's
  `start_link` makes, in the process that starts the server, and a
  table its owner makes that callers read in their own processes, with
  nothing for the time the owner is down.
  """

  alias Argus.Test.Scenarios

  @classes [:table_in_start, :read_beside_owner]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:table_in_start) do
    [
      # The table made by `start_link/1`, or by a helper it calls.
      where: [:inline, :helper],
      server: [:elixir, :raw],
      # The repair: the table made by `init/1`, a table with no name,
      # or a start that asks whether the table is there first.
      repair: [:in_init, :unnamed, :asks_first]
    ]
  end

  def shapes(:read_beside_owner) do
    [
      read: [:lookup, :member, :lookup_element, :select],
      # The read in an export of the owner's module, or in a module of
      # its own.
      reader: [:export, :module],
      # The read in the export, or in a helper it calls.
      where: [:inline, :helper],
      # The repair: the read asked of the owner, a rescue for the time
      # the table is gone, or an heir that keeps the table.
      repair: [:through_owner, :rescued, :heir]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :table_in_start, repair: repair}) do
    %{
      analysis: :ets,
      kind: "ets_created_in_start",
      family: "ets_created_in_start",
      function: :any,
      # The table `init/1` makes is the server's, which nothing here
      # supervises: its crash loses the table.
      also: if(repair == :in_init, do: [{:repaired, "ets_unprotected_owner"}], else: [])
    }
  end

  def expectation(%{class: :read_beside_owner, repair: repair}) do
    # Nothing supervises the owner, so its crash loses the table: said
    # of every module here but the one that names an heir.
    unprotected = {:planted, "ets_unprotected_owner"}

    %{
      analysis: :ets,
      kind: "ets_read_outside_owner",
      family: "ets_read_outside_owner",
      function: :any,
      also:
        if(repair == :heir,
          do: [unprotected],
          else: [unprotected, {:repaired, "ets_unprotected_owner"}]
        )
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :table_in_start} = k, planted?, tag) do
    table = ":keys_#{String.downcase(tag)}"
    new = ":ets.new(#{table}, [:named_table, :public])"

    start =
      case k.server do
        :elixir -> "GenServer.start_link(__MODULE__, arg, name: __MODULE__)"
        :raw -> ":gen_server.start_link({:local, __MODULE__}, __MODULE__, arg, [])"
      end

    head =
      case k.server do
        :elixir -> "  use GenServer\n"
        :raw -> "  @behaviour :gen_server\n"
      end

    make =
      cond do
        planted? -> new
        k.repair == :asks_first -> "(:ets.whereis(#{table}) == :undefined and #{new})"
        k.repair == :unnamed -> ":ets.new(#{table}, [:public])"
        k.repair == :in_init -> nil
      end

    {in_start, helper} =
      case {make, k.where} do
        {nil, _where} -> {"", ""}
        {make, :inline} -> {"    #{make}\n", ""}
        {make, :helper} -> {"    make_table()\n", "  defp make_table, do: #{make}\n"}
      end

    in_init = if make == nil, do: "    #{new}\n", else: ""

    head <>
      "  def start_link(arg) do\n#{Scenarios.pre(k)}#{in_start}    #{start}\n  end\n" <>
      "  def init(arg) do\n#{in_init}    {:ok, arg}\n  end\n" <>
      "  def handle_call(_request, _from, state), do: {:reply, :ok, state}\n" <>
      Scenarios.cast_clauses(k, "  def handle_cast(:refresh, state), do: {:noreply, state}\n") <>
      helper
  end

  def body(%{class: :read_beside_owner} = k, planted?, tag) do
    table = ":rows_#{String.downcase(tag)}"
    heir? = not planted? and k.repair == :heir
    through? = not planted? and k.repair == :through_owner
    rescued? = not planted? and k.repair == :rescued

    options =
      if heir?,
        do: "[:named_table, :protected, {:heir, Process.whereis(:init), :kept}]",
        else: "[:named_table, :protected]"

    read =
      case k.read do
        :lookup -> ":ets.lookup(#{table}, key)"
        :member -> ":ets.member(#{table}, key)"
        :lookup_element -> ":ets.lookup_element(#{table}, key, 2)"
        :select -> ":ets.select(#{table}, [{{key, :\"$1\"}, [], [:\"$1\"]}])"
      end

    guarded =
      if rescued?,
        do: "try do\n      #{read}\n    rescue\n      ArgumentError -> :down\n    end",
        else: read

    {fetch, helper} =
      cond do
        through? ->
          {"GenServer.call(Owner, {:fetch, key})", ""}

        k.where == :inline ->
          {guarded, ""}

        k.where == :helper ->
          {"read(key)", "    defp read(key) do\n    #{guarded}\n    end\n"}
      end

    export = "    def fetch(key) do\n#{Scenarios.pre(k)}    #{fetch}\n    end\n" <> helper

    served =
      if through?,
        do: "    def handle_call({:fetch, key}, _from, state), do: {:reply, #{read}, state}\n",
        else: ""

    owner = fn extra ->
      """
        defmodule Owner do
          @moduledoc false
          use GenServer
          def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

          def init(arg) do
            :ets.new(#{table}, #{options})
            {:ok, arg}
          end

          def handle_cast({:put, key, value}, state) do
            :ets.insert(#{table}, {key, value})
            {:noreply, state}
          end

          def handle_cast({:drop, key}, state) do
            :ets.delete(#{table}, key)
            {:noreply, state}
          end

      #{served}#{extra}  end
      """
    end

    case k.reader do
      :export ->
        owner.(export)

      :module ->
        owner.("") <> "  defmodule Reader do\n    @moduledoc false\n" <> export <> "  end\n"
    end
  end
end
