defmodule Argus.Test.Scenarios.Races do
  @moduledoc """
  Scenario classes of the races analysis beside the ETS claim
  `Argus.Test.Scenarios` writes itself: a name one process looks up
  and releases while a function any process may run releases it too,
  a row a server reads and rewrites while an export deletes it, a
  delete by key that takes a row another process made meanwhile, a
  value published in one table before the row it keys in another, a
  row counted after a lookup found it while another process takes it,
  and a named start decided by a lookup of the name.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [
    :name_released,
    :row_rival,
    :broad_delete,
    :published_early,
    :row_missing,
    :name_claimed
  ]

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

  def shapes(:broad_delete) do
    [
      # What the delete follows: a read of the key's rows, each a
      # waiter's own, or a kill of the process whose claim the key was.
      after: [:read, :kill],
      # The key: the parameter, or a tuple no other module of the
      # program spells.
      key: [:param, :tagged],
      # The repair: the delete takes exactly the rows in hand, or the
      # table is one only its owner writes.
      repair: [:delete_object, :protected]
    ]
  end

  def shapes(:published_early) do
    [
      # The read that raises on the row not yet there.
      reader: [:lookup_element, :update_counter],
      # The row written in the writer itself, or in a helper it calls.
      complete: [:inline, :helper],
      # The repair: the row first, a reader with a default, or one that
      # rescues the miss.
      repair: [:row_first, :default, :rescue]
    ]
  end

  def shapes(:row_missing) do
    [
      # The act that raises on the row gone since the lookup found it.
      act: [:update_counter, :lookup_element],
      # The pair in one function, or the act or the check in a helper.
      where: [:inline, :act_helper, :check_helper],
      remover: [:take, :delete],
      # The repair: an act with a default, a rescue of the miss, or one
      # process that counts and flushes a table only it writes.
      repair: [:default, :rescue, :owner]
    ]
  end

  def shapes(:name_claimed) do
    [
      start: [:gen_server, :agent],
      lookup: [:process_whereis, :erlang_whereis],
      # The repair: the loser's answer taken where the start is made, or
      # in the helper that makes it.
      repair: [:at_start, :in_helper]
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

  def expectation(%{class: :broad_delete, after: trigger}) do
    {kind, function} =
      case trigger do
        :read -> {"ets_broad_delete/after_read", {:release, 1}}
        :kill -> {"ets_broad_delete/after_kill", {:cancel, 2}}
      end

    %{analysis: :races, kind: kind, family: "ets_broad_delete", function: function}
  end

  def expectation(%{class: :published_early}) do
    %{
      analysis: :races,
      kind: "ets_publish_order",
      family: "ets_publish_order",
      function: {:register, 2}
    }
  end

  # A finding is at its act: in the helper that counts, where one does.
  def expectation(%{class: :row_missing, where: where}) do
    function = if where == :act_helper, do: {:bump, 1}, else: {:log, 1}
    %{analysis: :races, kind: "ets_missing_row", family: "ets_missing_row", function: function}
  end

  def expectation(%{class: :name_claimed}) do
    %{
      analysis: :races,
      kind: "registry_race/start",
      family: "registry_race",
      function: {:ensure, 1}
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

  # A table where each process keeps a row of its own under a key: the
  # waiters of a key, or the one claim on it. The planted module deletes
  # the key, and with it a row made since it read the rows or killed the
  # claimant.
  def body(%{class: :broad_delete, repair: :protected} = k, false, tag) do
    table = ":owned_#{String.downcase(tag)}"
    key = broad_key(k, tag)

    # The owner alone writes the table, so no row is made between its
    # read, or its kill, and its delete.
    {request, work, answer} =
      case k.after do
        :read ->
          {"{:drop, key}",
           "    rows = :ets.lookup(#{table}, #{key})\n    :ets.delete(#{table}, #{key})\n" <>
             "    Enum.each(rows, fn {_key, pid} -> send(pid, {:done, key}) end)\n", "rows"}

        :kill ->
          {"{:drop, key, pid}",
           "    Process.exit(pid, :kill)\n    :ets.delete(#{table}, #{key})\n", "pid"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
      "  def init(arg) do\n    :ets.new(#{table}, [:named_table, :protected, :duplicate_bag])\n    {:ok, arg}\n  end\n" <>
      "  def handle_call({:keep, key, pid}, _from, state) do\n    {:reply, :ets.insert(#{table}, {#{key}, pid}), state}\n  end\n\n" <>
      "  def handle_call(#{request}, _from, state) do\n#{Scenarios.pre(k)}#{work}    {:reply, #{answer}, state}\n  end\n"
  end

  def body(%{class: :broad_delete, after: :read} = k, planted?, tag) do
    table = ":waiters_#{String.downcase(tag)}"
    key = broad_key(k, tag)

    delete =
      if planted?,
        do: ":ets.delete(#{table}, #{key})",
        else: "Enum.each(waiters, &:ets.delete_object(#{table}, &1))"

    "  def start, do: :ets.new(#{table}, [:named_table, :public, :duplicate_bag])\n\n" <>
      "  def wait(key) do\n    :ets.insert(#{table}, {#{key}, self()})\n\n" <>
      "    receive do\n      {:done, ^key} -> :ok\n    end\n  end\n\n" <>
      "  def release(key) do\n#{Scenarios.pre(k)}    waiters = :ets.lookup(#{table}, #{key})\n    #{delete}\n" <>
      "    Enum.each(waiters, fn {_key, pid} -> send(pid, {:done, key}) end)\n  end\n"
  end

  def body(%{class: :broad_delete, after: :kill} = k, planted?, tag) do
    table = ":claims_#{String.downcase(tag)}"
    key = broad_key(k, tag)

    delete =
      if planted?,
        do: ":ets.delete(#{table}, #{key})",
        else: ":ets.delete_object(#{table}, {#{key}, pid})"

    "  def start, do: :ets.new(#{table}, [:named_table, :public])\n" <>
      "  def claim(key), do: :ets.insert_new(#{table}, {#{key}, self()})\n\n" <>
      "  def cancel(key, pid) do\n#{Scenarios.pre(k)}    Process.exit(pid, :kill)\n    #{delete}\n  end\n"
  end

  # Two tables: a name's id, and the row the id keys. A reader handed
  # an id out of the first reads the second in a way that raises where
  # the row is not there yet.
  def body(%{class: :published_early} = k, planted?, tag) do
    by_name = ":by_name_#{String.downcase(tag)}"
    by_id = ":by_id_#{String.downcase(tag)}"
    row = if k.reader == :update_counter, do: "{id, 0}", else: "{id, name}"
    publish = "    :ets.insert(#{by_name}, {name, id})\n"

    {complete, helper} =
      case k.complete do
        :inline ->
          {"    :ets.insert(#{by_id}, #{row})\n", ""}

        :helper ->
          {"    index(id, name)\n",
           "  defp index(id, name) do\n    true = :ets.insert(#{by_id}, #{row})\n    {:ok, name}\n  end\n\n"}
      end

    writes =
      if planted? or k.repair != :row_first, do: publish <> complete, else: complete <> publish

    default? = not planted? and k.repair == :default

    read =
      case {k.reader, default?} do
        {:lookup_element, false} -> ":ets.lookup_element(#{by_id}, id, 2)"
        {:lookup_element, true} -> ":ets.lookup_element(#{by_id}, id, 2, nil)"
        {:update_counter, false} -> ":ets.update_counter(#{by_id}, id, 1)"
        {:update_counter, true} -> ":ets.update_counter(#{by_id}, id, 1, {id, 0})"
      end

    reader =
      if not planted? and k.repair == :rescue do
        "  def read(id) do\n    #{read}\n  rescue\n    ArgumentError -> nil\n  end\n"
      else
        "  def read(id), do: #{read}\n"
      end

    "  def setup do\n    :ets.new(#{by_name}, [:named_table, :public, :set])\n    :ets.new(#{by_id}, [:named_table, :public, :set])\n  end\n\n" <>
      "  def register(name, id) do\n#{Scenarios.pre(k)}#{writes}  end\n\n" <>
      helper <>
      "  def id_of(name), do: :ets.lookup(#{by_name}, name)\n" <>
      reader
  end

  # A key's row made on the first event and counted on the later ones,
  # while a timer's flush takes it. The first row is made with
  # `insert_new/2`, so that the lookup and the write are no lost update
  # beside the flaw.
  def body(%{class: :row_missing, repair: :owner} = k, false, tag) do
    table = ":debounce_#{String.downcase(tag)}"

    own =
      "  def handle_cast({:log, key}, state) do\n#{Scenarios.pre(k)}" <>
        missing_pair(
          k,
          table,
          missing_act(k, table, false),
          "Process.send_after(self(), {:flush, key}, 10)"
        ) <>
        "    {:noreply, state}\n  end\n"

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
      "  def init(arg) do\n    :ets.new(#{table}, [:set, :named_table, :protected])\n    {:ok, arg}\n  end\n" <>
      Scenarios.cast_clauses(k, own) <>
      "  def handle_info({:flush, key}, state) do\n    #{missing_remover(k, table)}\n    {:noreply, state}\n  end\n" <>
      missing_helpers(k, table, missing_act(k, table, false))
  end

  def body(%{class: :row_missing} = k, planted?, tag) do
    table = ":debounce_#{String.downcase(tag)}"
    act = missing_act(k, table, not planted? and k.repair == :default)

    rescued =
      if not planted? and k.repair == :rescue,
        do: "  rescue\n    ArgumentError -> :ok\n",
        else: ""

    "  def setup, do: :ets.new(#{table}, [:set, :named_table, :public])\n\n" <>
      "  def log(key) do\n#{Scenarios.pre(k)}" <>
      missing_pair(k, table, act, ":timer.apply_after(10, __MODULE__, :flush, [key])") <>
      "    :ok\n" <>
      rescued <>
      "  end\n\n" <>
      "  def flush(key), do: #{missing_remover(k, table)}\n" <>
      missing_helpers(k, table, act)
  end

  # A process started under a name where a lookup found none: two
  # callers both find none, and the second start answers
  # `{:error, {:already_started, pid}}`, which the planted module's match
  # raises on.
  def body(%{class: :name_claimed} = k, planted?, _tag) do
    lookup =
      case k.lookup do
        :process_whereis -> "Process.whereis(name)"
        :erlang_whereis -> ":erlang.whereis(name)"
      end

    {start, init} =
      case k.start do
        :gen_server ->
          {"GenServer.start_link(__MODULE__, [], name: name)",
           "  def init(state), do: {:ok, state}\n"}

        :agent ->
          {"Agent.start_link(fn -> %{} end, name: name)", ""}
      end

    taken =
      "case #{start} do\n          {:ok, pid} -> pid\n          {:error, {:already_started, pid}} -> pid\n        end"

    {none, helper} =
      cond do
        planted? ->
          {"{:ok, pid} = #{start}\n        pid", ""}

        k.repair == :at_start ->
          {taken, ""}

        k.repair == :in_helper ->
          {"start(name)",
           "\n  defp start(name) do\n    " <>
             String.replace(taken, "        ", "    ") <> "\n  end\n"}
      end

    "  def ensure(name) do\n#{Scenarios.pre(k)}    case #{lookup} do\n      nil ->\n        #{none}\n\n      pid ->\n        pid\n    end\n  end\n" <>
      helper <> init
  end

  defp broad_key(%{key: :param}, _tag), do: "key"
  defp broad_key(%{key: :tagged}, tag), do: "{:held_#{String.downcase(tag)}, key}"

  # The lookup and the two branches: no row, which makes one and arms
  # the flush, and a row, which is counted.
  defp missing_pair(k, table, act, arm) do
    first = "        :ets.insert_new(#{table}, {key, 0})\n        _ = #{arm}\n        :ok\n"
    found = if k.where == :act_helper, do: "bump(key)", else: act

    case k.where do
      :check_helper ->
        "    if exists?(key) do\n      #{found}\n      :ok\n    else\n" <>
          String.replace(first, "        ", "      ") <> "    end\n\n"

      _inline_or_act ->
        "    case :ets.lookup(#{table}, key) do\n      [] ->\n" <>
          first <> "\n      [_existing] ->\n        #{found}\n        :ok\n    end\n\n"
    end
  end

  defp missing_act(%{act: :update_counter}, table, false),
    do: ":ets.update_counter(#{table}, key, {2, 1})"

  defp missing_act(%{act: :update_counter}, table, true),
    do: ":ets.update_counter(#{table}, key, {2, 1}, {key, 0})"

  defp missing_act(%{act: :lookup_element}, table, false),
    do: ":ets.lookup_element(#{table}, key, 2)"

  defp missing_act(%{act: :lookup_element}, table, true),
    do: ":ets.lookup_element(#{table}, key, 2, 0)"

  defp missing_remover(%{remover: :take}, table), do: ":ets.take(#{table}, key)"
  defp missing_remover(%{remover: :delete}, table), do: ":ets.delete(#{table}, key)"

  defp missing_helpers(%{where: :act_helper}, _table, act),
    do: "\n  defp bump(key) do\n    _ = #{act}\n    :ok\n  end\n"

  defp missing_helpers(%{where: :check_helper}, table, _act),
    do: "\n  defp exists?(key), do: :ets.lookup(#{table}, key) != []\n"

  defp missing_helpers(%{where: :inline}, _table, _act), do: ""
end
