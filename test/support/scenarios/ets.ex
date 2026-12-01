defmodule Argus.Test.Scenarios.Ets do
  @moduledoc """
  Scenario classes of the ETS analysis: a named table a server's
  `start_link` makes, in the process that starts the server; a table
  its owner makes that callers read in their own processes, with
  nothing for the time the owner is down; a table whose owner nothing
  restarts and no heir takes over; a table only ever added to; a table
  with no name, which only its maker can reach; and a table two
  modules work on without the option for that.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [
    :table_in_start,
    :read_beside_owner,
    :owner_unprotected,
    :table_grows,
    :table_unnamed,
    :table_contended
  ]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:table_in_start) do
    [
      # The table made by `start_link/1`, or by a helper it calls.
      where: [:inline, :helper, :helper_works],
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
      where: [:inline, :helper, :helper_works],
      # The repair: the read asked of the owner, a rescue for the time
      # the table is gone, or an heir that keeps the table.
      repair: [:through_owner, :rescued, :heir]
    ]
  end

  def shapes(:owner_unprotected) do
    [
      # The table made by `init/1`, or by a helper it calls.
      where: [:inline, :helper, :helper_works],
      access: [:public, :protected],
      # The repair: an heir, or an owner a supervisor restarts.
      repair: [:heir, :supervised]
    ]
  end

  def shapes(:table_grows) do
    [
      write: [:insert, :insert_new],
      callback: [:handle_cast, :handle_info],
      # The repair: rows deleted, by key, by pattern or all at once.
      repair: [:delete, :match_delete, :delete_all_objects]
    ]
  end

  def shapes(:table_unnamed) do
    [
      where: [:inline, :helper, :helper_works],
      type: [:set, :bag],
      repair: [:named]
    ]
  end

  def shapes(:table_contended) do
    [
      # What two modules do to the table, and so the option it lacks:
      # reads, writes, or writes to an ordered set.
      work: [:reads, :writes, :ordered_writes],
      # The repair: the option, or one module that does the work.
      repair: [:option, :one_module]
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

  def expectation(%{class: :owner_unprotected}) do
    %{
      analysis: :ets,
      kind: "ets_unprotected_owner",
      family: "ets_unprotected_owner",
      function: :any
    }
  end

  def expectation(%{class: :table_grows}) do
    %{
      analysis: :ets,
      kind: "ets_write_only_table",
      family: "ets_write_only_table",
      function: :any
    }
  end

  def expectation(%{class: :table_unnamed}) do
    %{
      analysis: :ets,
      kind: "ets_unnamed_in_process",
      family: "ets_unnamed_in_process",
      function: :any
    }
  end

  def expectation(%{class: :table_contended, work: work}) do
    kind =
      case work do
        :reads -> "ets_missing_read_concurrency"
        :writes -> "ets_missing_write_concurrency"
        :ordered_writes -> "ets_ordered_set_contention"
      end

    %{analysis: :ets, kind: kind, family: kind, function: :any}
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
        {make, shape} -> {"    make_table()\n", Scenarios.helper(shape, "make_table", make)}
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

        k.where == :helper_works ->
          {"read(key)", Scenarios.helper(:helper_works, "read(key)", guarded, "    ")}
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

  def body(%{class: :owner_unprotected} = k, planted?, tag) do
    table = ":state_#{String.downcase(tag)}"
    repair = if planted?, do: nil, else: k.repair
    heir = if repair == :heir, do: ", {:heir, Process.whereis(:init), :kept}", else: ""
    new = ":ets.new(#{table}, [:named_table, :#{k.access}#{heir}])"

    {make, helper} =
      case k.where do
        :inline -> {new, ""}
        shape -> {"make_table()", Scenarios.helper(shape, "make_table", new, "    ")}
      end

    supervisor =
      if repair == :supervised do
        """
          use Supervisor
          def start_link(arg), do: Supervisor.start_link(__MODULE__, arg)
          def init(_arg), do: Supervisor.init([Owner], strategy: :one_for_one)
        """
      else
        ""
      end

    """
      defmodule Owner do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

        def init(arg) do
    #{Scenarios.pre(k)}      #{make}
          {:ok, arg}
        end

        def handle_call({:fetch, key}, _from, state), do: {:reply, :ets.lookup(#{table}, key), state}

        def handle_cast({:put, key, value}, state) do
          :ets.insert(#{table}, {key, value})
          {:noreply, state}
        end

        def handle_cast({:drop, key}, state) do
          :ets.delete(#{table}, key)
          {:noreply, state}
        end

    #{helper}  end

    """ <> supervisor
  end

  def body(%{class: :table_grows} = k, planted?, tag) do
    table = ":seen_#{String.downcase(tag)}"

    write =
      case k.write do
        :insert -> ":ets.insert(#{table}, {key, :seen})"
        :insert_new -> ":ets.insert_new(#{table}, {key, :seen})"
      end

    note =
      case k.callback do
        :handle_cast ->
          Scenarios.cast_clauses(
            k,
            "  def handle_cast({:note, key}, state) do\n#{Scenarios.pre(k)}    #{write}\n    {:noreply, state}\n  end\n"
          )

        :handle_info ->
          "  def handle_info({:note, key}, state) do\n#{Scenarios.pre(k)}    #{write}\n    {:noreply, state}\n  end\n"
      end

    forget =
      cond do
        planted? -> ""
        k.repair == :delete -> ":ets.delete(#{table}, key)"
        k.repair == :match_delete -> ":ets.match_delete(#{table}, {key, :_})"
        k.repair == :delete_all_objects -> "(_ = key; :ets.delete_all_objects(#{table}))"
      end

    forgets =
      if planted?,
        do: "",
        else:
          "  def handle_call({:forget, key}, _from, state) do\n    #{forget}\n    {:reply, :ok, state}\n  end\n"

    """
      use GenServer
      def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

      def init(arg) do
        :ets.new(#{table}, [:named_table, :protected, {:heir, Process.whereis(:init), :kept}])
        {:ok, arg}
      end

      def handle_call({:seen?, key}, _from, state), do: {:reply, :ets.member(#{table}, key), state}
    """ <> forgets <> note
  end

  def body(%{class: :table_unnamed} = k, planted?, tag) do
    table = ":scratch_#{String.downcase(tag)}"
    named = if planted?, do: "", else: ":named_table, "
    new = ":ets.new(#{table}, [#{named}:#{k.type}, {:heir, Process.whereis(:init), :kept}])"

    {make, helper} =
      case k.where do
        :inline -> {new, ""}
        shape -> {"make_table()", Scenarios.helper(shape, "make_table", new)}
      end

    """
      use GenServer
      def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

      def init(_arg) do
    #{Scenarios.pre(k)}    {:ok, #{make}}
      end

      def handle_call({:fetch, key}, _from, table), do: {:reply, :ets.lookup(table, key), table}

      def handle_cast({:put, key, value}, table) do
        :ets.insert(table, {key, value})
        {:noreply, table}
      end

      def handle_cast({:drop, key}, table) do
        :ets.delete(table, key)
        {:noreply, table}
      end

    """ <> helper
  end

  def body(%{class: :table_contended} = k, planted?, tag) do
    table = ":shared_#{String.downcase(tag)}"
    option? = not planted? and k.repair == :option
    one? = not planted? and k.repair == :one_module

    options =
      case {k.work, option?} do
        {:reads, false} ->
          "[:named_table, :public, :set]"

        {:reads, true} ->
          "[:named_table, :public, :set, read_concurrency: true]"

        {:writes, false} ->
          "[:named_table, :public, :set]"

        {:writes, true} ->
          "[:named_table, :public, :set, write_concurrency: true]"

        {:ordered_writes, false} ->
          "[:named_table, :public, :ordered_set, write_concurrency: true]"

        {:ordered_writes, true} ->
          "[:named_table, :public, :set, write_concurrency: true]"
      end

    work = fn module ->
      body =
        case k.work do
          :reads -> "def get(key), do: :ets.lookup(#{table}, key)"
          _writes -> "def put(key, value), do: :ets.insert(#{table}, {key, value})"
        end

      "  defmodule #{module} do\n    @moduledoc false\n    #{body}\n  end\n"
    end

    # The module that makes the table reads, writes and drops rows as
    # well, so that the table is neither only written nor only read:
    # it is one of the two, and alone in the repair.
    """
      def setup do
    #{Scenarios.pre(k)}    :ets.new(#{table}, #{options})
      end

      def fetch(key), do: :ets.lookup(#{table}, key)
      def store(key, value), do: :ets.insert(#{table}, {key, value})
      def drop(key), do: :ets.delete(#{table}, key)
    """ <> if(one?, do: "", else: work.("Second"))
  end
end
