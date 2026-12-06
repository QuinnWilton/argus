defmodule Argus.Test.Scenarios.Races do
  @moduledoc """
  Scenario classes of the races analysis beside the ETS claim
  `Argus.Test.Scenarios` writes itself: a name one process looks up
  and releases while a function any process may run releases it too,
  a row a server reads and rewrites while an export deletes it, a
  delete by key that takes a row another process made meanwhile, a
  value published in one table before the row it keys in another (by
  the ways the two writes are made, by the ways the value reaches a
  reader's key, and by the processes that write and read), a row
  counted after a lookup found it while another process takes it, and
  a start decided by a lookup: of the name it registers, or in the
  registry its child registers in. Two classes are modules of their
  own: the harms of an ETS read that decides a write
  (`Argus.Test.Scenarios.Races.RowHarm`), and those of a dirty Mnesia
  pair (`Argus.Test.Scenarios.Races.RecordPair`).

  Most repairs are the planted program one step away: the two
  operations in the other order, on another key or another table, a
  rival that cannot interleave. Each is a program the rules must tell
  from the flaw by one condition.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios
  alias Argus.Test.Scenarios.Races.RecordPair
  alias Argus.Test.Scenarios.Races.RowHarm

  @classes [
    :name_released,
    :row_rival,
    :row_harm,
    :broad_delete,
    :claim_cleared,
    :published_early,
    :published_read,
    :published_across,
    :row_missing,
    :name_claimed,
    :child_claimed,
    :record_pair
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
      callback: [:handle_call, :handle_cast],
      # The repair: the rival releases another name, or the release's
      # failure is rescued: in the callback, in the helper that
      # releases, or in the callback around such a helper.
      repair: [:other_name, :rescue, :rescue_in_helper, :rescue_around_helper]
    ]
  end

  def shapes(:row_rival) do
    [
      # The row's key: three elements, or a pair. (A bare variable for
      # a key may be any term, the rival's other key among them.)
      key: [:triple, :pair],
      # The rival's write: spelled in the export, or a delete in another
      # module's one-line accessor that the export hands the key.
      rival: [:delete, :insert, :accessor],
      # The repair: the rival works on a row under another key (a tuple
      # of another shape, an atom, or its own pid), or on another table.
      repair: [:other_key, :other_table, :literal_row, :own_row]
    ]
  end

  def shapes(:row_harm), do: RowHarm.shapes()
  def shapes(:record_pair), do: RecordPair.shapes()

  def shapes(:broad_delete) do
    [
      # The key: the parameter, a tuple no other module of the program
      # spells, or an atom.
      key: [:param, :tagged, :literal],
      # The table: named, handed to the one function that takes the
      # module's requests, or unnamed and made by the function that
      # starts a rival and does the work.
      table: [:named, :handed_in, :unnamed],
      # The repair: the delete takes exactly the rows in hand; the table
      # is one only its owner writes; the delete comes first; the rows
      # are read again and left; another key is deleted than was read,
      # or the rows read are another table's; the rival's row is one
      # `insert_new` cannot add beside the rows read, is under another
      # key, or is made only while its server starts.
      repair: [
        :delete_object,
        :protected,
        :delete_first,
        :no_delete,
        :other_key,
        :other_table,
        :insert_new,
        :rival_key,
        :rival_init
      ]
    ]
  end

  def shapes(:claim_cleared) do
    [
      key: [:param, :tagged, :literal],
      table: [:named, :handed_in, :unnamed],
      # The repair: the delete takes the killed claimant's own row; the
      # table is one only its owner writes; the delete comes first; the
      # key is read and left; the key is deleted from another table; a
      # claim is under another key, or is made only while its server
      # starts.
      repair: [
        :delete_object,
        :protected,
        :delete_first,
        :no_delete,
        :other_table,
        :rival_key,
        :rival_init
      ]
    ]
  end

  def shapes(:published_early) do
    [
      # The read that raises on the row not yet there.
      reader: [:lookup_element, :update_counter],
      # The value published in the writer itself, or in a helper, under
      # the name or under an atom the helper spells.
      publish: [:inline, :helper, :helper_literal],
      # The row written in the writer itself, in a helper it calls, in
      # one that helper calls after a write of its own or after other
      # work, or by a function of another module.
      complete: [:inline, :helper, :helper_chain, :helper_relay, :remote],
      # The repair. The row first, a reader with a default, or one that
      # rescues the miss. The published table only asked whether it has
      # the name, or read and the answer dropped: no reader is handed
      # the value. The row under the name, the value an atom spelled in
      # both writes, or the published row under the value itself: no row
      # is keyed by what a reader could be handed. The reader's key an
      # atom, or read out of a third table's one row, there or in a
      # helper. Or the tables written and read by one server's callbacks.
      repair: [
        :row_first,
        :default,
        :rescue,
        :member_only,
        :lookup_dropped,
        :other_key,
        :literal_value,
        :same_key,
        :literal_read,
        :other_source,
        :helper_source,
        :one_process
      ]
    ]
  end

  def shapes(:published_read) do
    [
      reader: [:lookup_element, :update_counter],
      # How the published value leaves its table: the lookup's answer
      # returned, matched and sent on, or handed to a function.
      handout: [:returned, :matched, :passed],
      # The reader's key: an export's parameter, the parameter of a
      # function behind an export that takes it in the same place among
      # its own or in another, that of a function the module only hands
      # on as a fun, the value looked up in the published table, a
      # library call's answer (computed from the parameter, or read out
      # of a persistent term), or that of an export that hands its own
      # parameter back.
      key: [
        :export,
        :behind_export,
        :behind_moved,
        :fun_ref,
        :of_lookup,
        :of_call,
        :of_term,
        :of_helper
      ],
      repair: [:row_first, :default, :rescue]
    ]
  end

  def shapes(:published_across) do
    [
      # Which of the two is one server's work: the writes, with any
      # process reading; the read, with any process writing; or each
      # the work of a server of its own.
      runs: [:writer_server, :reader_server, :two_servers],
      reader: [:lookup_element, :update_counter],
      repair: [:row_first, :default]
    ]
  end

  def shapes(:row_missing) do
    [
      # The act that raises on the row gone since the lookup found it.
      act: [:update_counter, :lookup_element],
      # The pair in one function, or the act or the check in a helper.
      where: [:inline, :act_helper, :check_helper],
      remover: [:take, :delete],
      # The row's key: the parameter, an atom, or the process's own pid.
      key: [:param, :literal, :own],
      # The pair run by any process, or by one server while any process
      # removes.
      runs: [:anywhere, :server],
      # The repair: an act with a default, a rescue of the miss, one
      # process that counts and flushes a table only it writes, or a
      # remover of another row: one under an atom of its own, or the
      # removing process's.
      repair: [:default, :rescue, :owner, :other_row, :own_row]
    ]
  end

  def shapes(:name_claimed) do
    [
      start: [:gen_server, :agent],
      lookup: [:process_whereis, :erlang_whereis],
      # How the start's answer is taken as a winner's: matched, handed
      # to a function that takes a winner's apart, or the loser's made
      # the reason of an exit.
      taken: [:matched, :passed, :decides],
      # The start made where its answer is taken, or in a helper that
      # hands the answer back.
      where: [:inline, :helper],
      # The repair: the loser's answer taken where the start is made, in
      # the helper that makes it, or two calls above the function that
      # makes it; or the answer dropped and the name looked up again,
      # whichever caller won.
      repair: [:at_start, :in_helper, :two_down, :dropped]
    ]
  end

  def shapes(:child_claimed) do
    [
      # The registry: named, or the caller's.
      registry: [:named, :variable],
      # The claim: a child started, which registers itself, or the
      # caller's own registration.
      claim: [:start_child, :register],
      # The repair: the loser's answer taken, or a lookup that decides
      # nothing.
      repair: [:taken, :unchecked]
    ]
  end

  @doc "Whether the knobs' values are a shape of their class."
  @spec shape?(Scenarios.knobs()) :: boolean()
  # A table handed in is made out of view: none of its makers is there
  # to keep it to itself, or to write a row as it starts. And the two
  # repairs make a named table of their own, whatever the knob.
  def shape?(%{class: class, table: table, repair: repair})
      when class in [:broad_delete, :claim_cleared] and table in [:handed_in, :unnamed] and
             repair in [:protected, :rival_init],
      do: false

  # A key that is the caller's may be any term, the rival's other key
  # among them.
  def shape?(%{class: class, key: :param, repair: :rival_key})
      when class in [:broad_delete, :claim_cleared],
      do: false

  # And the pid of the process that removes its own row.
  def shape?(%{class: :row_missing, key: :param, repair: :own_row}), do: false
  def shape?(_knobs), do: true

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

  def expectation(%{class: :row_harm} = k), do: RowHarm.expectation(k)
  def expectation(%{class: :record_pair} = k), do: RecordPair.expectation(k)

  def expectation(%{class: class, table: table}) when class in [:broad_delete, :claim_cleared] do
    handed = if table == :named, do: 0, else: 1

    {kind, function} =
      case class do
        :broad_delete -> {"ets_broad_delete/after_read", {:release, 1 + handed}}
        :claim_cleared -> {"ets_broad_delete/after_kill", {:cancel, 2 + handed}}
      end

    %{analysis: :races, kind: kind, family: "ets_broad_delete", function: function}
  end

  def expectation(%{class: :published_across, runs: runs}) do
    %{
      analysis: :races,
      kind: "ets_publish_order",
      family: "ets_publish_order",
      function: if(runs == :reader_server, do: {:register, 2}, else: {:handle_call, 3})
    }
  end

  # A finding is at its publishing write: in the helper, where one makes it.
  def expectation(%{class: class} = k) when class in [:published_early, :published_read] do
    function =
      if Map.get(k, :publish, :inline) == :inline, do: {:register, 2}, else: {:announce, 2}

    %{
      analysis: :races,
      kind: "ets_publish_order",
      family: "ets_publish_order",
      function: function
    }
  end

  # A finding is at its act: in the helper that counts, where one does.
  def expectation(%{class: :row_missing, where: where, key: key, runs: runs}) do
    function =
      case {where, key, runs} do
        {:act_helper, :param, _} -> {:bump, 1}
        {:act_helper, _, _} -> {:bump, 0}
        {_, _, :anywhere} -> {:log, 1}
        {_, _, :server} -> {:handle_cast, 2}
      end

    %{analysis: :races, kind: "ets_missing_row", family: "ets_missing_row", function: function}
  end

  def expectation(%{class: :child_claimed, registry: registry}) do
    %{
      analysis: :races,
      kind: "registry_race/start",
      family: "registry_race",
      function: {:ensure, if(registry == :variable, do: 2, else: 1)}
    }
  end

  # A finding is at its act: in the helper that starts, where one does.
  def expectation(%{class: :name_claimed, where: where}) do
    %{
      analysis: :races,
      kind: "registry_race/start",
      family: "registry_race",
      function: if(where == :helper, do: {:start, 1}, else: {:ensure, 1})
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :name_released} = k, planted?, tag) do
    name = ":lease_#{String.downcase(tag)}"
    repair = if planted?, do: :none, else: k.repair
    other = if repair == :other_name, do: ":other_#{String.downcase(tag)}", else: name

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

    # A name its holder released meanwhile makes the release raise.
    rescue_ = fn answer, indent ->
      "#{indent}rescue\n#{indent}  ArgumentError -> #{answer}\n"
    end

    {released, helper} =
      case repair do
        :rescue_in_helper ->
          {"release()",
           "  defp release do\n    #{release.(name)}\n    :erlang.yield()\n" <>
             rescue_.("false", "  ") <> "  end\n"}

        :rescue_around_helper ->
          {"release()", "  defp release do\n    #{release.(name)}\n    :erlang.yield()\n  end\n"}

        _in_the_callback ->
          {release.(name), ""}
      end

    rescued? = repair in [:rescue, :rescue_around_helper]

    work =
      Scenarios.pre(k) <>
        "    if #{lookup} != nil do\n      #{released}\n    end\n"

    {call, cast} =
      case k.callback do
        :handle_call ->
          rescued = if rescued?, do: rescue_.("{:reply, :ok, state}", "  "), else: ""

          {"  def handle_call(:release, _from, state) do\n#{work}    {:reply, :ok, state}\n#{rescued}  end\n",
           "  def handle_cast(:poke, state), do: {:noreply, state}\n"}

        :handle_cast ->
          rescued = if rescued?, do: rescue_.("{:noreply, state}", "  "), else: ""

          {"",
           "  def handle_cast(:release, state) do\n#{work}    {:noreply, state}\n#{rescued}  end\n"}
      end

    {rival_module, rival_export} =
      case k.rival do
        :module -> {"  defmodule Rival do\n    def drop, do: #{release.(other)}\n  end\n", ""}
        :export -> {"", "  def drop, do: #{release.(other)}\n"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
      "  def init(arg), do: {:ok, arg}\n" <>
      call <> Scenarios.cast_clauses(k, cast) <> helper <> rival_export <> rival_module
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
        k.repair == :literal_row -> {table, ":meta"}
        k.repair == :own_row -> {table, "self()"}
        k.repair == :other_table -> {spare, key}
      end

    {rival, store} =
      case k.rival do
        :delete ->
          {":ets.delete(#{rival_table}, #{rival_key})", ""}

        :insert ->
          {":ets.insert(#{rival_table}, {#{rival_key}, 0})", ""}

        :accessor ->
          {"__MODULE__.Store.remove(#{rival_key})",
           "\n  defmodule Store do\n    def remove(key), do: :ets.delete(#{rival_table}, key)\n  end\n"}
      end

    own_cast =
      "  def handle_cast({:count, id, name}, state) do\n#{Scenarios.pre(k)}    case #{read} do\n      #{hit}\n      #{miss}\n    end\n\n    {:noreply, state}\n  end\n"

    "  use GenServer\n" <>
      "  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)\n" <>
      "  def init(state) do\n    :ets.new(#{table}, [:named_table, :public, :ordered_set])\n    :ets.new(#{spare}, [:named_table, :public, :ordered_set])\n    {:ok, state}\n  end\n" <>
      "  def count(id, name), do: GenServer.cast(__MODULE__, {:count, id, name})\n" <>
      Scenarios.cast_clauses(k, own_cast) <>
      "  def drop(id, name), do: {id, name, #{rival}}\n" <> store
  end

  def body(%{class: :row_harm} = k, planted?, tag), do: RowHarm.body(k, planted?, tag)
  def body(%{class: :record_pair} = k, planted?, tag), do: RecordPair.body(k, planted?, tag)

  # A table where each process keeps a row of its own under a key: the
  # waiters of a key (`broad_delete`), or the one claim on it
  # (`claim_cleared`). The planted module deletes the key, and with it a
  # row made since it read the rows or killed the claimant.
  def body(%{class: class} = k, planted?, tag) when class in [:broad_delete, :claim_cleared] do
    trigger = if class == :broad_delete, do: :read, else: :kill
    broad_body(Map.put(k, :after, trigger), planted?, tag)
  end

  # Two tables: a name's id, and the row the id keys. A reader handed
  # an id out of the first reads the second in a way that raises where
  # the row is not there yet.
  def body(%{class: :published_early} = k, planted?, tag) do
    low = String.downcase(tag)
    t = published_tables(tag)
    repair = if planted?, do: :none, else: k.repair
    main = ":main_#{low}"

    # The published row, and the key and the value of the row it keys.
    under = if k.publish == :helper_literal, do: ":current_#{low}", else: "name"

    {published, row_key, value} =
      case repair do
        :other_key -> {"{#{under}, id}", "name", "id"}
        :literal_value -> {"{#{under}, #{main}}", main, "id"}
        :same_key -> {"{id, id}", "id", "name"}
        _plain -> {"{#{under}, id}", "id", "name"}
      end

    row = if k.reader == :update_counter, do: "{#{row_key}, 0}", else: "{#{row_key}, #{value}}"
    answer = "{:ok, id, name}"

    {publish, announce} =
      case k.publish do
        :inline ->
          {"    :ets.insert(#{t.by_name}, #{published})\n", ""}

        helper when helper in [:helper, :helper_literal] ->
          {"    announce(name, id)\n",
           "  defp announce(name, id) do\n    true = :ets.insert(#{t.by_name}, #{published})\n    #{answer}\n  end\n\n"}
      end

    put = "true = :ets.insert(#{t.by_id}, #{row})\n"

    {complete, helper, inner} =
      case k.complete do
        :inline ->
          {"    :ets.insert(#{t.by_id}, #{row})\n", "", ""}

        :helper ->
          {"    index(id, name)\n",
           "  defp index(id, name) do\n    #{put}    #{answer}\n  end\n\n", ""}

        chain when chain in [:helper_chain, :helper_relay] ->
          first =
            if chain == :helper_chain,
              do: ":ets.insert(#{t.log}, {:last, id})",
              else: ":erlang.yield()"

          {"    index(id, name)\n",
           "  defp index(id, name) do\n    #{first}\n    store(id, name)\n  end\n\n" <>
             "  defp store(id, name) do\n    #{put}    #{answer}\n  end\n\n", ""}

        :remote ->
          {"    __MODULE__.Index.put(id, name)\n", "",
           "  defmodule Index do\n    def put(id, name) do\n      #{put}      #{answer}\n    end\n  end\n"}
      end

    writes = if repair == :row_first, do: complete <> publish, else: publish <> complete

    read =
      published_read(k.reader, t.by_id, if(repair == :literal_read, do: main, else: "id"), repair)

    def_ = if repair == :one_process, do: "defp", else: "def"

    handout =
      case repair do
        :member_only ->
          "  def known?(name), do: :ets.member(#{t.by_name}, name)\n"

        :lookup_dropped ->
          "  def touch(name) do\n    :ets.lookup(#{t.by_name}, name)\n    :ok\n  end\n"

        _handed ->
          "  #{def_} id_of(name), do: :ets.lookup(#{t.by_name}, name)\n"
      end

    reader =
      case repair do
        :rescue ->
          "  def read(id) do\n    #{read}\n  rescue\n    ArgumentError -> nil\n  end\n"

        :literal_read ->
          "  def read, do: #{read}\n"

        :other_source ->
          "  def read do\n    [{_current, id}] = :ets.lookup(#{t.aside}, #{main})\n    #{read}\n  end\n"

        :helper_source ->
          "  def read do\n    id = current()\n    #{read}\n  end\n\n" <>
            "  defp current do\n    [{_current, id}] = :ets.lookup(#{t.aside}, #{main})\n    id\n  end\n"

        _plain ->
          "  #{def_} read(id), do: #{read}\n"
      end

    aside =
      for {table, true} <- [
            {t.aside, repair in [:other_source, :helper_source]},
            {t.log, k.complete == :helper_chain}
          ],
          into: "",
          do: "    :ets.new(#{table}, [:named_table, :public, :set])\n"

    server =
      if repair == :one_process do
        "  use GenServer\n" <>
          "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
          "  def init(arg) do\n    setup()\n    {:ok, arg}\n  end\n\n" <>
          "  def handle_call({:register, name, id}, _from, state), do: {:reply, register(name, id), state}\n" <>
          "  def handle_call({:id_of, name}, _from, state), do: {:reply, id_of(name), state}\n" <>
          "  def handle_call({:read, id}, _from, state), do: {:reply, read(id), state}\n\n"
      else
        ""
      end

    server <>
      "  #{def_} setup do\n    :ets.new(#{t.by_name}, [:named_table, :public, :set])\n" <>
      aside <>
      "    :ets.new(#{t.by_id}, [:named_table, :public, :set])\n  end\n\n" <>
      "  #{def_} register(name, id) do\n#{Scenarios.pre(k)}#{writes}    #{answer}\n  end\n\n" <>
      announce <> helper <> handout <> reader <> inner
  end

  # The same two tables, and the ways a value gets from the first to
  # the key of a read of the second.
  def body(%{class: :published_read} = k, planted?, tag) do
    t = published_tables(tag)
    repair = if planted?, do: :none, else: k.repair
    row = if k.reader == :update_counter, do: "{id, 0}", else: "{id, name}"
    publish = "    :ets.insert(#{t.by_name}, {name, id})\n"
    complete = "    :ets.insert(#{t.by_id}, #{row})\n"
    writes = if repair == :row_first, do: complete <> publish, else: publish <> complete
    lookup = ":ets.lookup(#{t.by_name}, name)"

    handout =
      case k.handout do
        :returned ->
          "  def id_of(name), do: #{lookup}\n"

        :matched ->
          "  def tell(name, pid) do\n    [{_name, id}] = #{lookup}\n    send(pid, {:id, id})\n    :ok\n  end\n"

        :passed ->
          "  def tell(name) do\n    decode(#{lookup})\n    :ok\n  end\n\n" <>
            "  defp decode(rows) do\n    :erlang.yield()\n    List.first(rows)\n  end\n"
      end

    read = published_read(k.reader, t.by_id, "id", repair)
    rescued = if repair == :rescue, do: "  rescue\n    ArgumentError -> nil\n", else: ""

    reader =
      case k.key do
        :export ->
          "  def read(id) do\n    #{read}\n#{rescued}  end\n"

        behind when behind in [:behind_export, :behind_moved] ->
          params = if behind == :behind_export, do: "id, opts", else: "opts, id"

          "  def fetch(#{params}), do: get(id, opts)\n\n" <>
            "  defp get(id, opts) do\n    value = #{read}\n    :erlang.yield()\n    {value, opts}\n#{rescued}  end\n"

        :fun_ref ->
          "  def read_all(ids), do: Enum.map(ids, &__MODULE__.read/1)\n\n" <>
            "  def read(id) do\n    #{read}\n#{rescued}  end\n"

        :of_lookup ->
          "  def read(name) do\n    [{_name, id}] = #{lookup}\n    #{read}\n#{rescued}  end\n"

        :of_call ->
          "  def read(text) do\n    id = String.to_integer(text)\n    #{read}\n#{rescued}  end\n"

        :of_term ->
          "  def read do\n    id = :persistent_term.get(:current_#{String.downcase(tag)})\n    #{read}\n#{rescued}  end\n"

        :of_helper ->
          "  def read(raw) do\n    id = checked(raw)\n    #{read}\n#{rescued}  end\n\n" <>
            "  def checked(raw) do\n    :erlang.yield()\n    raw\n  end\n"
      end

    "  def setup do\n    :ets.new(#{t.by_name}, [:named_table, :public, :set])\n" <>
      "    :ets.new(#{t.by_id}, [:named_table, :public, :set])\n  end\n\n" <>
      "  def register(name, id) do\n#{Scenarios.pre(k)}#{writes}  end\n\n" <>
      handout <> reader
  end

  # The same two tables, written and read by processes of which one
  # at least is a server: a reader in another process than the writer
  # reads between the two writes, though neither runs twice at once.
  def body(%{class: :published_across} = k, planted?, tag) do
    t = published_tables(tag)
    repair = if planted?, do: :none, else: k.repair
    row = if k.reader == :update_counter, do: "{id, 0}", else: "{id, name}"
    publish = "    :ets.insert(#{t.by_name}, {name, id})\n"
    complete = "    :ets.insert(#{t.by_id}, #{row})\n"

    writes =
      Scenarios.pre(k) <>
        if(repair == :row_first, do: complete <> publish, else: publish <> complete)

    read = published_read(k.reader, t.by_id, "id", repair)
    lookup = ":ets.lookup(#{t.by_name}, name)"

    server = fn indent ->
      "#{indent}use GenServer\n" <>
        "#{indent}def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n"
    end

    tables =
      "    :ets.new(#{t.by_name}, [:named_table, :public, :set])\n" <>
        "    :ets.new(#{t.by_id}, [:named_table, :public, :set])\n"

    init = "  def init(arg) do\n#{tables}    {:ok, arg}\n  end\n\n"

    writer_call =
      "  def handle_call({:register, name, id}, _from, state) do\n#{writes}    {:reply, :ok, state}\n  end\n"

    case k.runs do
      :writer_server ->
        server.("  ") <>
          init <>
          writer_call <>
          "\n  def id_of(name), do: #{lookup}\n  def read(id), do: #{read}\n"

      :reader_server ->
        server.("  ") <>
          init <>
          "  def register(name, id) do\n#{writes}    :ok\n  end\n\n" <>
          "  def id_of(name), do: #{lookup}\n\n" <>
          "  def handle_call({:read, id}, _from, state), do: {:reply, #{read}, state}\n"

      :two_servers ->
        server.("  ") <>
          init <>
          writer_call <>
          "\n  defmodule Reader do\n" <>
          server.("    ") <>
          "    def init(arg), do: {:ok, arg}\n" <>
          "    def handle_call({:id_of, name}, _from, state), do: {:reply, #{lookup}, state}\n" <>
          "    def handle_call({:read, id}, _from, state), do: {:reply, #{read}, state}\n  end\n"
    end
  end

  # A key's row made on the first event and counted on the later ones,
  # while a timer's flush takes it. The first row is made with
  # `insert_new/2`, so that the lookup and the write are no lost update
  # beside the flaw.
  def body(%{class: :row_missing} = k, planted?, tag) do
    low = String.downcase(tag)
    table = ":debounce_#{low}"
    repair = if planted?, do: :none, else: k.repair

    key =
      case k.key do
        :param -> "key"
        :literal -> ":slot_#{low}"
        :own -> "self()"
      end

    act = missing_act(k, table, key, repair == :default)
    owner? = repair == :owner
    server? = owner? or k.runs == :server

    arm =
      if owner?,
        do: "Process.send_after(self(), {:flush, key}, 10)",
        else: ":timer.apply_after(10, __MODULE__, :flush, [key])"

    pair = Scenarios.pre(k) <> missing_pair(k, table, key, act, arm)

    removed =
      case repair do
        :other_row -> ":stale_#{low}"
        :own_row -> "self()"
        # The row itself: under the atom, or under whatever key the
        # remover is handed.
        _the_row -> if k.key == :literal, do: key, else: "key"
      end

    remove = if k.remover == :take, do: "take", else: "delete"

    flush =
      if owner? do
        "  def handle_info({:flush, key}, state) do\n    :ets.#{remove}(#{table}, key)\n    {:noreply, state}\n  end\n"
      else
        "  def flush(key), do: {key, :ets.#{remove}(#{table}, #{removed})}\n"
      end

    access = if owner?, do: ":protected", else: ":public"

    work =
      if server? do
        rescued =
          if repair == :rescue, do: "  rescue\n    ArgumentError -> {:noreply, state}\n", else: ""

        own =
          "  def handle_cast({:log, key}, state) do\n#{pair}    {:noreply, state}\n#{rescued}  end\n"

        "  use GenServer\n" <>
          "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
          "  def init(arg) do\n    :ets.new(#{table}, [:set, :named_table, #{access}])\n    {:ok, arg}\n  end\n" <>
          Scenarios.cast_clauses(k, own)
      else
        rescued = if repair == :rescue, do: "  rescue\n    ArgumentError -> :ok\n", else: ""

        "  def setup, do: :ets.new(#{table}, [:set, :named_table, #{access}])\n\n" <>
          "  def log(key) do\n#{pair}    :ok\n#{rescued}  end\n\n"
      end

    work <> flush <> missing_helpers(k, table, key, act)
  end

  # A process started under a name where a lookup found none: two
  # callers both find none, and the second start answers
  # `{:error, {:already_started, pid}}`, which the planted module takes
  # for a winner's.
  def body(%{class: :name_claimed} = k, planted?, _tag) do
    repair = if planted?, do: :none, else: k.repair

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

    # The start as the function that takes its answer spells it, and
    # the helpers below it.
    hands_back = fn head, call ->
      "\n  defp #{head} do\n    answer = #{call}\n    :erlang.yield()\n    answer\n  end\n"
    end

    takes = fn call ->
      "case #{call} do\n      {:ok, pid} -> pid\n      {:error, {:already_started, pid}} -> pid\n    end"
    end

    {made, helpers} =
      case {repair, k.where} do
        {:in_helper, _} ->
          {nil, "\n  defp start(name) do\n    #{takes.(start)}\n  end\n"}

        {:two_down, _} ->
          {"start(name)",
           hands_back.("start(name)", "launch(name)") <> hands_back.("launch(name)", start)}

        {_, :inline} ->
          {start, ""}

        {_, :helper} ->
          {"start(name)", hands_back.("start(name)", start)}
      end

    indent = &String.replace(&1, "\n", "\n    ")

    {none, unwrap} =
      case {repair, k.taken} do
        {:in_helper, _} ->
          {"start(name)", ""}

        {:dropped, _} ->
          {"_ = #{made}\n        #{lookup}", ""}

        {repair, _} when repair in [:at_start, :two_down] ->
          {indent.(takes.(made)), ""}

        {:none, :matched} ->
          {"{:ok, pid} = #{made}\n        pid", ""}

        {:none, :passed} ->
          {"unwrap(#{made})", "\n  defp unwrap({:ok, pid}), do: pid\n"}

        {:none, :decides} ->
          {indent.(
             "case #{made} do\n      {:ok, pid} -> pid\n      other -> exit(other)\n    end"
           ), ""}
      end

    "  def ensure(name) do\n#{Scenarios.pre(k)}    case #{lookup} do\n      nil ->\n        #{none}\n\n      pid ->\n        pid\n    end\n  end\n" <>
      helpers <> unwrap <> init
  end

  # A child started where a lookup in a registry found none under the
  # key: the child registers itself, and of two callers that both find
  # none the second is answered `{:error, {:already_started, pid}}`.
  def body(%{class: :child_claimed} = k, planted?, _tag) do
    {registry, handed} =
      case k.registry do
        :named -> {"__MODULE__.Registry", ""}
        :variable -> {"registry", "registry, "}
      end

    {claim, won, lost} =
      case k.claim do
        :start_child ->
          {"DynamicSupervisor.start_child(__MODULE__.Supervisor, {__MODULE__.Worker, key})",
           "{:ok, pid}", "{:error, {:already_started, pid}}"}

        :register ->
          {"Registry.register(#{registry}, key, nil)", "{:ok, pid}",
           "{:error, {:already_registered, pid}}"}
      end

    lookup = "Registry.lookup(#{registry}, key)"

    work =
      cond do
        planted? ->
          "    case #{lookup} do\n      [] ->\n        #{won} = #{claim}\n        pid\n\n" <>
            "      [{pid, _value}] ->\n        pid\n    end\n"

        k.repair == :taken ->
          "    case #{lookup} do\n      [] ->\n        case #{claim} do\n          #{won} -> pid\n" <>
            "          #{lost} -> pid\n        end\n\n" <>
            "      [{pid, _value}] ->\n        pid\n    end\n"

        k.repair == :unchecked ->
          "    seen = #{lookup}\n    #{won} = #{claim}\n    {seen, pid}\n"
      end

    "  def ensure(#{handed}key) do\n#{Scenarios.pre(k)}#{work}  end\n"
  end

  # The owner alone keeps the table.
  defp broad_body(%{repair: :protected} = k, false, tag) do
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
           "    Process.exit(pid, :kill)\n    :ets.delete(#{table}, #{key})\n", "{key, pid}"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)\n" <>
      "  def init(arg) do\n    :ets.new(#{table}, [:named_table, :protected, :duplicate_bag])\n    {:ok, arg}\n  end\n" <>
      "  def handle_call({:keep, key, pid}, _from, state) do\n    {:reply, {key, :ets.insert(#{table}, {#{key}, pid})}, state}\n  end\n\n" <>
      "  def handle_call(#{request}, _from, state) do\n#{Scenarios.pre(k)}#{work}    {:reply, #{answer}, state}\n  end\n"
  end

  # The rows are made by the server alone, as it starts: before any
  # process can ask for the release, or the cancel.
  defp broad_body(%{repair: :rival_init} = k, false, tag) do
    table = ":rows_#{String.downcase(tag)}"
    key = broad_key(k, tag)

    "  use GenServer\n" <>
      "  def start_link(key), do: GenServer.start_link(__MODULE__, key, name: __MODULE__)\n" <>
      "  def init(key) do\n    :ets.new(#{table}, [:named_table, :public, :duplicate_bag])\n" <>
      "    :ets.insert(#{table}, {#{key}, self()})\n    {:ok, key}\n  end\n\n" <>
      broad_worker(k, table, key, ":ets.delete(#{table}, #{key})", "", false)
  end

  defp broad_body(k, planted?, tag) do
    low = String.downcase(tag)
    {table, spare} = broad_tables(k, tag)
    key = broad_key(k, tag)
    repair = if planted?, do: :none, else: k.repair

    # The row each process makes for itself.
    row_key =
      case {repair, k.key} do
        {:rival_key, :tagged} -> "{:else_#{low}, key}"
        {:rival_key, :literal} -> ":else_#{low}"
        _same -> key
      end

    insert = if k.after == :kill or repair == :insert_new, do: "insert_new", else: "insert"
    handed = if k.table == :named, do: "", else: "table, "
    type = if k.after == :read, do: ":duplicate_bag", else: ":set"

    start =
      if k.table == :named do
        "  def start do\n    :ets.new(#{table}, [:named_table, :public, #{type}])\n" <>
          "    :ets.new(#{spare}, [:named_table, :public, #{type}])\n  end\n\n"
      else
        ""
      end

    def_ = broad_def(k)

    maker =
      case k.after do
        :read ->
          "  #{def_} wait(#{handed}key) do\n    :ets.#{insert}(#{table}, {#{row_key}, self()})\n\n" <>
            "    receive do\n      {:done, ^key} -> :ok\n    end\n  end\n\n"

        :kill ->
          "  #{def_} claim(#{handed}key), do: {key, :ets.#{insert}(#{table}, {#{row_key}, self()})}\n\n"
      end

    delete =
      case {repair, k.after} do
        {:delete_object, :read} -> "Enum.each(waiters, &:ets.delete_object(#{table}, &1))"
        {:delete_object, :kill} -> ":ets.delete_object(#{table}, {#{key}, pid})"
        {:no_delete, _} -> ":ets.lookup(#{table}, #{key})"
        {:other_key, _} -> ":ets.delete(#{table}, #{broad_other_key(k, tag)})"
        {:other_table, :kill} -> ":ets.delete(#{spare}, #{key})"
        _delete -> ":ets.delete(#{table}, #{key})"
      end

    # The rows read are the other table's, where that is the repair.
    read_in = if repair == :other_table, do: spare, else: table

    # What the worker is handed before the key, and the entry's two
    # clauses: what each takes for tables, and the worker's request.
    {worker_handed, maker_tables, worker_tables, more} =
      case {k.table, repair, k.key, k.after} do
        {handed_or_made, :other_table, _, :read} when handed_or_made != :named ->
          {"table, spare, ", "table, _spare", "table, spare", ""}

        {handed_or_made, :other_table, _, :kill} when handed_or_made != :named ->
          {"spare, ", "table, _spare", "_table, spare", ""}

        {_, :other_key, :param, _} ->
          {handed <> "other, ", "table", "table", ", other"}

        _plain ->
          {handed, "table", "table", ""}
      end

    entry =
      case {k.table, k.after} do
        {:named, _} ->
          ""

        {:handed_in, :read} ->
          "  def handle(#{maker_tables}, {:wait, key}), do: wait(table, key)\n" <>
            "  def handle(#{worker_tables}, {:release, key#{more}}), do: release(#{worker_handed}key)\n\n"

        {:handed_in, :kill} ->
          "  def handle(#{maker_tables}, {:claim, key}), do: claim(table, key)\n" <>
            "  def handle(#{worker_tables}, {:cancel, key, pid}), do: cancel(#{worker_handed}key, pid)\n\n"

        {:unnamed, trigger} ->
          made = fn name -> ":ets.new(:#{name}_#{low}, [:public, #{type}])" end

          second =
            if repair == :other_table, do: "    spare = #{made.("spare")}\n", else: ""

          {rival, work} =
            case trigger do
              :read ->
                {"    spawn(fn -> wait(table, key) end)\n", "release(#{worker_handed}key)"}

              :kill ->
                {"    pid = spawn(fn -> claim(table, key) end)\n",
                 "cancel(#{worker_handed}key, pid)"}
            end

          "  def run(key#{more}) do\n    table = #{made.("rows")}\n" <>
            second <> rival <> "    #{work}\n  end\n\n"
      end

    start <>
      entry <>
      maker <> broad_worker(k, read_in, key, delete, worker_handed, repair == :delete_first)
  end

  defp published_tables(tag) do
    low = String.downcase(tag)

    %{
      by_name: ":by_name_#{low}",
      by_id: ":by_id_#{low}",
      aside: ":aside_#{low}",
      log: ":log_#{low}"
    }
  end

  # The read of the row, which raises where there is none unless the
  # repair gives it a default.
  defp published_read(reader, table, key, repair) do
    case {reader, repair == :default} do
      {:lookup_element, false} -> ":ets.lookup_element(#{table}, #{key}, 2)"
      {:lookup_element, true} -> ":ets.lookup_element(#{table}, #{key}, 2, nil)"
      {:update_counter, false} -> ":ets.update_counter(#{table}, #{key}, 1)"
      {:update_counter, true} -> ":ets.update_counter(#{table}, #{key}, 1, {#{key}, 0})"
    end
  end

  defp broad_key(%{key: :param}, _tag), do: "key"
  defp broad_key(%{key: :tagged}, tag), do: "{:held_#{String.downcase(tag)}, key}"
  defp broad_key(%{key: :literal}, tag), do: ":held_#{String.downcase(tag)}"

  # A key the function is handed beside the one it reads.
  defp broad_other_key(%{key: :param}, _tag), do: "other"
  defp broad_other_key(%{key: :tagged}, tag), do: "{:done_#{String.downcase(tag)}, key}"
  defp broad_other_key(%{key: :literal}, tag), do: ":done_#{String.downcase(tag)}"

  defp broad_tables(%{table: table}, _tag) when table in [:handed_in, :unnamed],
    do: {"table", "spare"}

  defp broad_tables(%{table: :named, after: trigger}, tag) do
    name = if trigger == :read, do: "waiters", else: "claims"
    {":#{name}_#{String.downcase(tag)}", ":spare_#{String.downcase(tag)}"}
  end

  # The functions a table is handed to are its entry's own.
  defp broad_def(%{table: :named}), do: "def"
  defp broad_def(%{table: _handed_or_made}), do: "defp"

  # The function that reads the key's rows, or kills its claimant, and
  # deletes: `delete` after the trigger, or before it.
  defp broad_worker(k, table, key, delete, handed, first?) do
    case k.after do
      :read ->
        read = "waiters = :ets.lookup(#{table}, #{key})"
        steps = if first?, do: [delete, read], else: [read, delete]

        "  #{broad_def(k)} release(#{handed}key) do\n#{Scenarios.pre(k)}" <>
          Enum.map_join(steps, &"    #{&1}\n") <>
          "    Enum.each(waiters, fn {_key, pid} -> send(pid, {:done, key}) end)\n  end\n"

      :kill ->
        kill = "Process.exit(pid, :kill)"
        steps = if first?, do: [delete, kill], else: [kill, delete]

        "  #{broad_def(k)} cancel(#{handed}key, pid) do\n#{Scenarios.pre(k)}" <>
          Enum.map_join(steps, &"    #{&1}\n") <> "    key\n  end\n"
    end
  end

  # The lookup and the two branches: no row, which makes one and arms
  # the flush, and a row, which is counted.
  defp missing_pair(k, table, key, act, arm) do
    first = "        :ets.insert_new(#{table}, {#{key}, 0})\n        _ = #{arm}\n        :ok\n"
    handed = if k.key == :param, do: "key", else: ""
    found = if k.where == :act_helper, do: "bump(#{handed})", else: act

    case k.where do
      :check_helper ->
        "    if exists?(#{handed}) do\n      #{found}\n      :ok\n    else\n" <>
          String.replace(first, "        ", "      ") <> "    end\n\n"

      _inline_or_act ->
        "    case :ets.lookup(#{table}, #{key}) do\n      [] ->\n" <>
          first <> "\n      [_existing] ->\n        #{found}\n        :ok\n    end\n\n"
    end
  end

  defp missing_act(%{act: :update_counter}, table, key, false),
    do: ":ets.update_counter(#{table}, #{key}, {2, 1})"

  defp missing_act(%{act: :update_counter}, table, key, true),
    do: ":ets.update_counter(#{table}, #{key}, {2, 1}, {#{key}, 0})"

  defp missing_act(%{act: :lookup_element}, table, key, false),
    do: ":ets.lookup_element(#{table}, #{key}, 2)"

  defp missing_act(%{act: :lookup_element}, table, key, true),
    do: ":ets.lookup_element(#{table}, #{key}, 2, 0)"

  # A helper is handed the key where the key is its caller's parameter.
  defp missing_helpers(%{where: :inline}, _table, _key, _act), do: ""

  defp missing_helpers(%{where: where} = k, table, key, act) do
    handed = if k.key == :param, do: "(key)", else: ""

    case where do
      :act_helper -> "\n  defp bump#{handed} do\n    _ = #{act}\n    :ok\n  end\n"
      :check_helper -> "\n  defp exists?#{handed}, do: :ets.lookup(#{table}, #{key}) != []\n"
    end
  end
end
