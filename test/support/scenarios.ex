defmodule Argus.Test.Scenarios do
  @moduledoc """
  Generated programs with a known flaw: what a property of the analyses
  is checked over, beside the hand-written kinds fixtures.

  A scenario is a map of knobs, never source text (`t:knobs/0`).
  `render/3` writes the module the knobs describe, twice over: with
  the flaw planted, and repaired by the fix a person would make.
  `expectation/1` says which finding the planted module must be
  reported as, by kind and function. So these are held of every
  scenario (`check!/2`), none of them by an expected value written
  beside a fixture:

    * **planted**: the planted module is reported, with that kind, at
      that function;
    * **repaired**: the repaired module is reported as nothing of that
      kind's family;
    * **noise**: the module is reported alike with its noise knobs at
      their plainest;
    * **once**: nothing is reported of the module at a helper and
      again, as the same kind, at the helper's only caller
      (`Argus.Test.Duplicates`);
    * **quiet**: beside the flaw, the scenario's analysis reports of
      the two modules exactly the kinds the class says come with it
      (`also`), and nothing else. A rule made to fire more widely
      fires on programs like these, which are written to have one
      flaw, and one made to fire less loses what comes with it.

  There are three sorts of knob, kept apart.

    * The *class* is the flaw that is planted (`classes/0`).
    * *Shape* knobs choose among spellings of the same flaw that the
      rules read by different paths: which form of an API makes the
      call (so that every form a table lists is asked about at the
      level of a finding), whether the call is in a helper, which
      callback holds it, whether the server is an Elixir `GenServer` or
      a bare `:gen_server`, which of several fixes repairs it.
    * *Noise* knobs must not matter: statements before the flaw,
      unrelated functions, dead code, unrelated clauses and where they
      stand.

  Each knob's generator lists its plainest value first, and StreamData
  shrinks toward it: a failure shrinks to the plainest program that
  still fails, and compiles at every step, since only knobs shrink.

  A combination of knobs argus is known to get wrong is listed in
  `test/kinds/scenario_exceptions.exs` with its reason
  (`t:exception/0`). A scenario an exception matches must fail the
  property it names, so the list only shrinks deliberately.
  """

  import ExUnit.Assertions
  import StreamData

  alias Argus.Test.Metamorphic

  @typedoc "The knobs that must not matter."
  @type noise :: %{
          pre: 0..2,
          fillers: 0..2,
          fillers_first: boolean(),
          dead: boolean(),
          clauses: 0..2,
          clauses_first: boolean()
        }

  @typedoc "A scenario: its class, its shape knobs by name, and its noise."
  @type knobs :: %{
          required(:class) => atom(),
          required(:noise) => noise(),
          optional(atom()) => term()
        }

  @typedoc """
  What a scenario's planted module must be reported as: the analysis,
  the kind (a prefix of it), the kind's family, which the repaired
  module must show nothing of (a prefix too), and the function, or
  `:any` where a shape knob moves the flaw between functions. `also`
  lists the other kinds the analysis rightly reports, each with the
  module it is reported of: a chain that is there whatever the
  timeouts, what a repair itself does.
  """
  @type expectation :: %{
          required(:analysis) => atom(),
          required(:kind) => String.t(),
          required(:family) => String.t(),
          required(:function) => {atom(), arity()} | :any,
          optional(:also) => [{:planted | :repaired, String.t()}]
        }

  @typedoc "The properties held of a scenario."
  @type property :: :planted | :repaired | :noise | :once | :quiet

  @typedoc """
  Knob values argus is known to get wrong: every scenario whose knobs
  hold `knobs` (a value, or a list of values any of which matches)
  fails `property`. Noise knobs are named under `:noise`.
  """
  @type exception :: %{
          name: String.t(),
          property: property(),
          knobs: %{optional(atom()) => term()},
          reason: String.t()
        }

  @plain_noise %{
    pre: 0,
    fillers: 0,
    fillers_first: false,
    dead: false,
    clauses: 0,
    clauses_first: false
  }

  @classes [
    :monitor_wait,
    :unhandled_message,
    :ets_claim,
    :timer_cancel,
    :timer_rearmed,
    :dropped_start,
    :kills_monitored
  ]

  # The modules that hold further classes, an analysis each
  # (`Argus.Test.Scenarios.Class`).
  @class_modules [
    Argus.Test.Scenarios.Mailbox,
    Argus.Test.Scenarios.Monitors,
    Argus.Test.Scenarios.Timers,
    Argus.Test.Scenarios.Startup,
    Argus.Test.Scenarios.Failure,
    Argus.Test.Scenarios.Blocking,
    Argus.Test.Scenarios.Races,
    Argus.Test.Scenarios.Shutdown,
    Argus.Test.Scenarios.Coupling,
    Argus.Test.Scenarios.Effects,
    Argus.Test.Scenarios.Ets,
    Argus.Test.Scenarios.Exposure,
    Argus.Test.Scenarios.StateMachine,
    Argus.Test.Scenarios.Structure,
    Argus.Test.Scenarios.UnsafeInput
  ]

  @doc "The flaws a scenario can plant."
  @spec classes() :: [atom()]
  def classes, do: @classes ++ Enum.flat_map(@class_modules, & &1.classes())

  @doc "The analyses the classes' findings are of."
  @spec analyses() :: [atom()]
  def analyses do
    classes() |> Enum.map(&class_analysis/1) |> Enum.uniq() |> Enum.sort()
  end

  @doc "The classes whose findings are `analysis`'s."
  @spec classes(atom()) :: [atom()]
  def classes(analysis), do: Enum.filter(classes(), &(class_analysis(&1) == analysis))

  # Every scenario of a class is of one analysis: its plainest says which.
  defp class_analysis(class), do: expectation(hd(every(class))).analysis

  @doc """
  The scenarios an ordinary run checks of `analysis`'s classes, chosen
  by `seed`: a slice of each class (`sample/2`), and for each of
  `exceptions` the plainest scenario it is about, so that an exception
  is asked to fail by every run.
  """
  @spec slice(atom(), integer(), [exception()]) :: [knobs()]
  def slice(analysis, seed, exceptions \\ []) do
    for class <- classes(analysis),
        every = every(class),
        excepted = for(e <- exceptions, s = Enum.find(every, &matches?(e, &1)), do: s),
        scenario <- Enum.uniq(sample(class, seed) ++ excepted),
        do: scenario
  end

  # The module that holds `class`, or nil for one written here.
  defp home(class) when class in @classes, do: nil

  defp home(class) do
    Enum.find(@class_modules, &(class in &1.classes())) ||
      raise ArgumentError, "no scenario class #{inspect(class)}"
  end

  @doc "The noise knobs at their plainest."
  @spec plain_noise() :: noise()
  def plain_noise, do: @plain_noise

  @doc "A scenario with its noise knobs at their plainest."
  @spec plain(knobs()) :: knobs()
  def plain(knobs), do: %{knobs | noise: @plain_noise}

  # ── Helpers of one expression ──────────────────────────────────────

  @typedoc """
  The two shapes of a private helper a knob may put an expression in.
  `:helper` is the expression alone: one straight line, which the
  analyses read where the helper is called
  (`Argus.Pipeline.Forwarders`), so the scenario is the inline one
  written another way. `:helper_works` hands the expression's answer
  back after a call of the helper's own: a function, which the rules
  read through (what it is handed, what it answers, what reaches it).
  """
  @type helper_shape :: :helper | :helper_works

  @doc "Whether a knob's value puts its expression in a helper."
  @spec helper?(term()) :: boolean()
  def helper?(where), do: where in [:helper, :helper_works]

  @doc """
  The definition of a private helper `head` (`"read(key)"`) whose body
  is `expression`, in `shape` (`t:helper_shape/0`), indented by
  `indent`.
  """
  @spec helper(helper_shape(), String.t(), String.t(), String.t()) :: String.t()
  def helper(shape, head, expression, indent \\ "  ")

  def helper(:helper, head, expression, indent),
    do: "#{indent}defp #{head}, do: #{expression}\n"

  # The yield is the helper's own work: a call the compiler cannot take
  # out, which no analysis reads anything into.
  def helper(:helper_works, head, expression, indent) do
    "#{indent}defp #{head} do\n#{indent}  answer = #{expression}\n" <>
      "#{indent}  :erlang.yield()\n#{indent}  answer\n#{indent}end\n"
  end

  # ── Generators ─────────────────────────────────────────────────────

  # Each class's shape knobs and the values each takes, plainest first.
  @shapes %{
    monitor_wait: [
      monitor: [:process_monitor, :erlang_monitor],
      # The monitor taken where the wait is, by a one-line helper, or by
      # a helper that does work of its own beside it, or by such a
      # helper reached through another that ends by calling it.
      helper: [:inline, :watch, :watch_works, :watch_relayed],
      # The repair: the release spelled in the timeout's arm, or in a helper.
      release: [:inline, :helper],
      demonitor: [:process_demonitor, :erlang_demonitor]
    ],
    unhandled_message: [
      send: [:send, :send_after, :erlang_send_after, :process_send, :erlang_send],
      # The send in the callback, in a helper the callback calls (one
      # that only sends, or one with work of its own), or in a helper
      # the callback hands its own pid.
      where: [:inline, :helper, :helper_works, :helper_handed],
      callback: [:init, :handle_cast, :handle_call, :handle_info, :handle_continue],
      server: [:elixir, :raw],
      # The start spelled in `start_link/1`, or by a helper handed the module.
      start: [:inline, :helper],
      # The message, and what the repair's clause takes it by: an atom,
      # a tuple by its tag, or a tuple by every element (`:literal`).
      message: [:atom, :tuple, :literal],
      # The repair: a clause for the message, or the message taken
      # out of another call's answer, which nothing here can read.
      repair: [:clause, :of_answer]
    ],
    ets_claim: [
      # The table: named, kept under a field of a struct the module
      # makes, or one of two a per-element `:ets.new/2` makes.
      table: [:named, :field, :sliced],
      # A `run/1` that makes the tables and claims from two processes,
      # and may read the module's other table as well, which is what
      # tells the two tables of a per-element site apart. Without it
      # the claim is a library function, its callers out of view.
      driver: [true, :reads_both, false],
      check: [:lookup, :member],
      # The read, the write or both in a helper handed the table.
      helper: [:inline, :act, :check, :both],
      # The repair: the one operation that reads and writes, or the
      # write made to another table than the one that was read.
      repair: [:insert_new, :other_table]
    ],
    timer_cancel: [
      arm: [:process_send_after, :erlang_send_after],
      cancel: [:process_cancel_timer, :erlang_cancel_timer],
      # The message spelled where the timer is armed, or handed to the
      # function that arms and stores.
      message: [:literal, :param],
      # The timer armed in the function that stores it, at once or
      # after other work, or by a helper of either shape; by a working
      # helper under another (`:helper_wrapped`); or by a helper handed
      # the message through one wrapper that passes it on (`:relayed`),
      # through two, or through one under a wrapper that spells it.
      schedule: [
        :inline,
        :inline_works,
        :helper,
        :helper_works,
        :helper_wrapped,
        :relayed,
        :relayed_twice,
        :spelled_above
      ],
      # The cancel in the callback, in a helper handed the state, or in
      # one handed the reference, at once or through another helper.
      where: [:inline, :helper, :handed, :handed_twice],
      # What else runs the cancelling helper: nothing, `terminate/2`, or
      # `terminate/2` through a helper the callback calls too.
      terminate: [:none, :shares_helper, :shares_cleanup],
      # Where the repair's flush is: after the cancel, in a helper
      # called after it, or in a closure handed to a call after it.
      flush: [:inline, :helper_works, :closure],
      # The repair: a flush, or the cancel left to `terminate/2`, two
      # calls down, by a callback that stops.
      repair: [:flush, :on_exit],
      callback: [:handle_cast, :handle_call]
    ],
    timer_rearmed: [
      # What becomes of the loop's timer reference: dropped, or put in
      # the state by the arming function's last expression, by a
      # helper's, or after a helper armed the timer. Repaired by
      # keeping each reference under the key it was armed for, where it
      # was dropped, and by cancelling the stored one before arming
      # again, where it was stored.
      # `:dropped_below` drops a reference a helper armed and handed
      # back, in the function the loop's clause calls.
      keep: [:dropped, :dropped_below, :put_last, :helper_puts_last, :schedule_helper],
      # The message spelled where the timer is armed, or handed to the
      # function that arms.
      message: [:literal, :param],
      arm: [:process_send_after, :erlang_send_after]
    ],
    dropped_start: [
      # Every start `checked_result_api` lists (`start_forms/0`).
      form: :start_forms,
      # The start in the function that drops its answer, or in a
      # helper that hands the answer back to it, at once or after work
      # of its own.
      where: [:inline, :helper, :helper_works],
      # The repair: the answer matched, or taken apart by a case.
      check: [:match, :case]
    ],
    kills_monitored: [
      # Every stop `process_stop_api` lists (`stop_forms/0`), a task
      # supervisor's, which is a supervisor's operation and no row of
      # that table, and an exit signal, which is no stop to it.
      stop: :stop_forms,
      # The stop in the callback, or in a helper handed the pid.
      helper: [:inline, :helper],
      # A helper that only forwards to its call, which is read where it
      # is called, or one that answers for itself, which the rules
      # read as a function: the stop's, and the release's beside it.
      helpers: [:forward, :own],
      # The process watched: one a caller hands in, or one the server
      # starts itself and so knows, where the stop's is still any.
      watched: [:handed, :started],
      # The repair: the monitor released by the callback before the
      # stop, by the function that forgets the process, or by a helper
      # called beside the one that stops.
      release: [:caller, :callee, :sibling]
    ]
  }

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(class) when class in @classes do
    for {knob, values} <- Map.fetch!(@shapes, class) do
      {knob,
       case values do
         :start_forms -> start_forms()
         :stop_forms -> stop_forms() ++ [:task_supervisor, :exit_kill]
         values -> values
       end}
    end
  end

  def shapes(class), do: home(class).shapes(class)

  @doc "Knobs for a scenario of any class."
  @spec knobs() :: StreamData.t(knobs())
  def knobs, do: one_of(Enum.map(classes(), &knobs/1))

  @doc "Knobs for a scenario of `class`."
  @spec knobs(atom()) :: StreamData.t(knobs())
  def knobs(class) do
    shape = for {knob, values} <- shapes(class), into: %{}, do: {knob, member_of(values)}

    shape
    |> Map.merge(%{class: constant(class), noise: noise()})
    |> fixed_map()
    |> filter(&shape?/1, 100)
  end

  @doc """
  Whether `knobs` describe a shape of their class: every combination of
  its shape knobs' values, but for those its module says are none
  (`c:Argus.Test.Scenarios.Class.shape?/1`).
  """
  @spec shape?(knobs()) :: boolean()
  # The classes written here. A knob not there yet (a slice being put
  # together) refuses nothing.
  def shape?(%{class: :timer_cancel} = k) do
    message = Map.get(k, :message, :literal)
    schedule = Map.get(k, :schedule, :inline)
    where = Map.get(k, :where, :helper)
    terminate = Map.get(k, :terminate, :none)
    flush = Map.get(k, :flush, :inline)
    repair = Map.get(k, :repair, :flush)
    plain? = message == :literal and terminate == :none and flush == :inline and repair == :flush
    old_schedule? = schedule in [:inline, :inline_works, :helper, :helper_works]

    cond do
      # Each knob added for one rule is asked of the plainest module
      # that holds it, not of every other knob's values.
      plain? -> old_schedule? or where in [:inline, :helper]
      schedule != :inline -> false
      message == :param -> terminate == :none and flush == :inline and repair == :flush
      terminate != :none -> where == :helper and flush == :inline and repair == :flush
      flush != :inline -> where == :inline and repair == :flush
      true -> where == :helper
    end
  end

  # A whole-literal clause differs from a tagged one in the repair's
  # head alone: asked of every send and callback, in the plainest server.
  def shape?(%{class: :unhandled_message, message: :literal} = k) do
    Map.get(k, :where, :inline) == :inline and Map.get(k, :server, :elixir) == :elixir and
      Map.get(k, :start, :inline) == :inline and Map.get(k, :repair, :clause) == :clause
  end

  def shape?(%{class: :timer_rearmed} = k),
    do: Map.get(k, :message, :literal) == :literal or Map.get(k, :keep, :dropped) == :dropped

  def shape?(%{class: class}) when class in @classes, do: true

  def shape?(%{class: class} = knobs) do
    home = home(class)

    not (Code.ensure_loaded?(home) and function_exported?(home, :shape?, 1)) or
      home.shape?(knobs)
  end

  @doc """
  Every scenario of `class` with no noise: each combination of its
  shape knobs' values that is a shape of it (`shape?/1`), the plainest
  first.
  """
  @spec every(atom()) :: [knobs()]
  def every(class) do
    class
    |> shapes()
    |> Enum.reverse()
    |> Enum.reduce([%{class: class, noise: @plain_noise}], fn {knob, values}, scenarios ->
      for value <- values, scenario <- scenarios, do: Map.put(scenario, knob, value)
    end)
    |> Enum.filter(&shape?/1)
  end

  @doc """
  A slice of `class`'s scenarios with no noise, chosen by `seed`: every
  pair of values of two of its shape knobs that some shape of the class
  holds is in some scenario of the slice, and so is every value of a
  knob too long to pair (one that lists an API table's forms, or a
  class's many repairs). Another seed is another slice, so the whole
  product (`every/1`) is covered over a few runs, and by one run that
  asks for it.
  """
  @spec sample(atom(), integer()) :: [knobs()]
  def sample(class, seed) do
    shapes = shapes(class)
    # A knob of many values (a table's forms) is too long to pair with
    # every other knob's values: its forms go round the slice's scenarios.
    {long, short} = Enum.split_with(shapes, fn {_knob, values} -> length(values) > 6 end)
    rand = :rand.seed_s(:exsss, {seed, :erlang.phash2(class), 1})

    {product, rand} =
      short
      |> Enum.reverse()
      |> Enum.reduce([%{}], fn {knob, values}, rows ->
        for value <- values, row <- rows, do: Map.put(row, knob, value)
      end)
      |> Enum.filter(&shape?(Map.put(&1, :class, class)))
      |> shuffle(rand)

    rows = pairwise(product, short)
    longest = long |> Enum.map(fn {_knob, values} -> length(values) end) |> Enum.max(fn -> 0 end)
    rows = rows ++ Enum.take(Stream.cycle(product), max(longest - length(rows), 0))

    {long, _rand} =
      Enum.map_reduce(long, rand, fn {knob, values}, rand ->
        {values, rand} = shuffle(values, rand)
        {{knob, values}, rand}
      end)

    # A form that makes no shape of its row gives its turn to the next
    # that does.
    slice =
      for {row, index} <- Enum.with_index(rows) do
        Enum.reduce(long, Map.put(row, :class, class), fn {knob, values}, row ->
          {before, from} = Enum.split(values, rem(index, length(values)))
          value = Enum.find(from ++ before, hd(from), &shape?(Map.put(row, knob, &1)))
          Map.put(row, knob, value)
        end)
        |> Map.put(:noise, @plain_noise)
      end

    # And a form no row took in its turn is in the first shape that
    # holds it.
    left =
      for {knob, values} <- long,
          value <- values,
          not Enum.any?(slice, &(&1[knob] == value)),
          do: {knob, value}

    slice ++
      if left == [] do
        []
      else
        {every, _rand} = shuffle(every(class), rand)

        for {knob, value} <- left,
            scenario = Enum.find(every, &(&1[knob] == value)),
            uniq: true,
            do: scenario
      end
  end

  defp shuffle(list, rand) do
    {keyed, rand} =
      Enum.map_reduce(list, rand, fn item, rand ->
        {key, rand} = :rand.uniform_s(rand)
        {{key, item}, rand}
      end)

    {keyed |> Enum.sort() |> Enum.map(&elem(&1, 1)), rand}
  end

  # Rows of `product`, taken greedily in its order, that between them
  # hold every pair of values of two knobs.
  defp pairwise(product, knobs) do
    pairs = fn row ->
      for {a, _} <- knobs, {b, _} <- knobs, a < b, into: MapSet.new(), do: {a, row[a], b, row[b]}
    end

    {rows, _covered} =
      Enum.reduce(product, {[], MapSet.new()}, fn row, {rows, covered} ->
        new = pairs.(row)

        if rows == [] or not MapSet.subset?(new, covered),
          do: {[row | rows], MapSet.union(covered, new)},
          else: {rows, covered}
      end)

    Enum.reverse(rows)
  end

  defp noise do
    fixed_map(%{
      pre: integer(0..2),
      fillers: integer(0..2),
      fillers_first: boolean(),
      dead: boolean(),
      clauses: integer(0..2),
      clauses_first: boolean()
    })
  end

  # ── API forms ──────────────────────────────────────────────────────

  # How each start whose dropped answer is reported is spelled, by the
  # row of `checked_result_api` that lists it. `name` is an atom of the
  # module's own, for the forms that register one.
  @start_spellings %{
    {"GenServer", "start_link", 2} => "GenServer.start_link(__MODULE__, arg)",
    {"GenServer", "start_link", 3} => "GenServer.start_link(__MODULE__, arg, [])",
    {"GenServer", "start", 2} => "GenServer.start(__MODULE__, arg)",
    {"GenServer", "start", 3} => "GenServer.start(__MODULE__, arg, [])",
    {":gen_server", "start_link", 3} => ":gen_server.start_link(__MODULE__, arg, [])",
    {":gen_server", "start_link", 4} =>
      ":gen_server.start_link({:local, :NAME}, __MODULE__, arg, [])",
    {":gen_server", "start", 3} => ":gen_server.start(__MODULE__, arg, [])",
    {":gen_server", "start", 4} => ":gen_server.start({:local, :NAME}, __MODULE__, arg, [])",
    {"Agent", "start_link", 1} => "Agent.start_link(fn -> arg end)",
    {"Agent", "start_link", 2} => "Agent.start_link(fn -> arg end, [])",
    {"Agent", "start_link", 3} => "Agent.start_link(Map, :new, [arg])",
    {"Agent", "start_link", 4} => "Agent.start_link(Map, :new, [arg], [])",
    {"Agent", "start", 1} => "Agent.start(fn -> arg end)",
    {"Agent", "start", 2} => "Agent.start(fn -> arg end, [])",
    {"Agent", "start", 3} => "Agent.start(Map, :new, [arg])",
    {"Agent", "start", 4} => "Agent.start(Map, :new, [arg], [])",
    {"Supervisor", "start_link", 2} => "Supervisor.start_link([], strategy: arg)"
  }

  # A start the table lists that no scenario spells, and why.
  @unspelled_starts %{
    {"Supervisor", "start_link", 3} =>
      "takes a supervisor's callback module, which the scenario's server is not"
  }

  @doc """
  The forms of a start a `:dropped_start` scenario draws from: the
  rows of `checked_result_api` that are starts, each as `{module,
  function, arity}`, plainest first. A row with no spelling here and
  no stated reason raises: a start added to the table is asked about
  at the level of a finding, or said not to be.
  """
  @spec start_forms() :: [{String.t(), String.t(), arity()}]
  def start_forms do
    listed =
      for [mod, name, arity, _fate] <- start_rows(),
          name in ["start", "start_link"],
          do: {mod, name, arity}

    missing =
      Enum.reject(
        listed,
        &(Map.has_key?(@start_spellings, &1) or Map.has_key?(@unspelled_starts, &1))
      )

    stale =
      Enum.reject(Map.keys(@start_spellings) ++ Map.keys(@unspelled_starts), &(&1 in listed))

    if missing != [] or stale != [] do
      raise ArgumentError,
            "the start forms of Argus.Test.Scenarios and the rows of checked_result_api " <>
              "disagree: no spelling for #{inspect(missing)}; no row for #{inspect(stale)}"
    end

    first = {"GenServer", "start_link", 2}
    [first | Enum.sort(Enum.filter(listed, &Map.has_key?(@start_spellings, &1)) -- [first])]
  end

  # How each stop of a process is spelled, by the row of
  # `process_stop_api` that lists it. `PID` is the process stopped.
  @stop_spellings %{
    {"GenServer", "stop", 1} => "GenServer.stop(PID)",
    {"GenServer", "stop", 2} => "GenServer.stop(PID, :normal)",
    {"GenServer", "stop", 3} => "GenServer.stop(PID, :normal, 5_000)",
    {"Agent", "stop", 1} => "Agent.stop(PID)",
    {"Agent", "stop", 2} => "Agent.stop(PID, :normal)",
    {"Agent", "stop", 3} => "Agent.stop(PID, :normal, 5_000)",
    {":gen_server", "stop", 1} => ":gen_server.stop(PID)",
    {":gen_server", "stop", 3} => ":gen_server.stop(PID, :normal, 5_000)",
    {":gen_statem", "stop", 1} => ":gen_statem.stop(PID)",
    {":gen_statem", "stop", 3} => ":gen_statem.stop(PID, :normal, 5_000)",
    {":proc_lib", "stop", 1} => ":proc_lib.stop(PID)",
    {":proc_lib", "stop", 3} => ":proc_lib.stop(PID, :normal, 5_000)",
    {"Supervisor", "terminate_child", 2} => "Supervisor.terminate_child(:scenario_sup, PID)",
    {"DynamicSupervisor", "terminate_child", 2} =>
      "DynamicSupervisor.terminate_child(:scenario_sup, PID)",
    {":supervisor", "terminate_child", 2} => ":supervisor.terminate_child(:scenario_sup, PID)"
  }

  @doc """
  The forms of a stop a `:kills_monitored` scenario draws from: every
  row of `process_stop_api`, plainest first. A row with no spelling
  here, and a spelling with no row, raise.
  """
  @spec stop_forms() :: [{String.t(), String.t(), arity()}]
  def stop_forms do
    rows = Argus.Tables.rows(Argus.Rules.Clientlib.ProcessTables)["process_stop_api"]
    listed = for [mod, name, arity, _target] <- rows, do: {mod, name, arity}
    spelled = Map.keys(@stop_spellings)

    if Enum.sort(listed) != Enum.sort(spelled) do
      raise ArgumentError,
            "the stop forms of Argus.Test.Scenarios and the rows of process_stop_api " <>
              "disagree: no spelling for #{inspect(listed -- spelled)}; no row for " <>
              inspect(spelled -- listed)
    end

    first = {"GenServer", "stop", 1}
    [first | Enum.sort(listed -- [first])]
  end

  defp start_rows do
    Argus.Tables.rows(Argus.Rules.Clientlib.StartTables)["checked_result_api"]
  end

  # ── Rendering ──────────────────────────────────────────────────────

  @doc """
  What the planted module of a scenario must be reported as
  (`t:expectation/0`).
  """
  @spec expectation(knobs()) :: expectation()
  # A helper's monitor is reported at the helper, which takes it.
  def expectation(%{class: :monitor_wait, helper: helper}) do
    %{
      analysis: :mailbox,
      kind: "monitor_leak/wait",
      family: "monitor_leak",
      function:
        case helper do
          :inline -> {:wait, 1}
          :watch_relayed -> {:watch_marked, 1}
          _watch -> {:watch, 1}
        end
    }
  end

  def expectation(%{class: :unhandled_message, callback: callback, where: where}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/sent/crash",
      family: "unhandled_info",
      function:
        case where do
          :inline -> {callback, callback_arity(callback)}
          :helper -> {:notify, 0}
          :helper_works -> {:notify, 0}
          :helper_handed -> {:notify, 1}
        end
    }
  end

  def expectation(%{class: :ets_claim}) do
    %{
      analysis: :races,
      kind: "ets_check_then_act/write",
      family: "ets_check_then_act",
      function: :any
    }
  end

  def expectation(%{class: :timer_cancel, callback: callback, where: where}) do
    %{
      analysis: :mailbox,
      kind: "timer_cancel_without_flush",
      family: "timer_cancel_without_flush",
      function: if(where == :inline, do: {callback, callback_arity(callback)}, else: :any)
    }
  end

  def expectation(%{class: :timer_rearmed, keep: keep}) do
    %{
      analysis: :mailbox,
      kind: "timer_loop_rearmed",
      family: "timer_loop_rearmed",
      function: {:handle_cast, 2},
      # The repair that cancels the stored timer does not take the
      # message it may already have sent.
      also:
        if(keep in [:dropped, :dropped_below],
          do: [],
          else: [repaired: "timer_cancel_without_flush"]
        )
    }
  end

  def expectation(%{class: :dropped_start, where: where}) do
    %{
      analysis: :startup,
      kind: "ignored_start_result",
      family: "ignored_start_result",
      function: if(helper?(where), do: :any, else: {:boot, 1})
    }
  end

  def expectation(%{class: :kills_monitored}) do
    %{
      analysis: :shutdown,
      kind: "kills_monitored_child",
      family: "kills_monitored_child",
      function: :any
    }
  end

  def expectation(%{class: class} = knobs), do: home(class).expectation(knobs)

  @doc "The arity of a server's callback."
  @spec callback_arity(atom()) :: arity()
  def callback_arity(:init), do: 1
  def callback_arity(:handle_call), do: 3

  def callback_arity(callback) when callback in [:handle_cast, :handle_info, :handle_continue],
    do: 2

  @doc """
  The source of the module a scenario describes, named `name`: with
  the flaw (`:planted`) or with its fix (`:repaired`). `tag` is text
  no other module of the program is rendered with, for the names that
  are identities across a program (a named table, a registered name).
  """
  @spec render(knobs(), String.t(), :planted | :repaired, String.t()) :: String.t()
  def render(%{noise: noise} = knobs, name, variant, tag) when variant in [:planted, :repaired] do
    fillers = fillers(noise.fillers)
    {first, last} = if noise.fillers_first, do: {fillers, ""}, else: {"", fillers}

    own =
      case knobs.class do
        class when class in @classes -> body(knobs, variant == :planted, tag)
        class -> home(class).body(knobs, variant == :planted, tag)
      end

    "defmodule #{name} do\n" <>
      first <>
      own <>
      last <>
      if(noise.dead, do: dead_code(), else: "") <>
      "end\n"
  end

  @doc """
  The plainest scenario of every class, planted and repaired, as one
  fixture family: what the metamorphic relations rewrite beside the
  kinds fixtures (`Argus.Test.Metamorphic.families/0`), so that a
  class's program is also held to be reported alike renamed,
  reordered, without debug information and the rest. Its modules are
  named for their class (`Scenario.TrapUnhandled.Planted`).
  """
  @spec family() :: {String.t(), String.t()}
  def family do
    source =
      for class <- classes(), variant <- [:planted, :repaired], into: "" do
        module = Macro.camelize(Atom.to_string(class))
        name = "Argus.Test.Fixtures.Kinds.Scenario.#{module}.#{Macro.camelize("#{variant}")}"
        render(hd(every(class)), name, variant, "family_#{class}_#{variant}") <> "\n"
      end

    {"scenario", source}
  end

  # ── Noise ──────────────────────────────────────────────────────────

  # Every function the noise adds is named `noise_…`: `check!/2` reads
  # no finding at one.
  @noise_prefix "noise_"

  @statements [
    "_ = :erlang.system_time()",
    "_ = Enum.map([1, 2, 3], fn x -> x * 2 end)"
  ]

  @doc "The statements the noise puts before a scenario's flaw, indented as a function's body."
  @spec pre(knobs()) :: String.t()
  def pre(%{noise: %{pre: count}}),
    do: @statements |> Enum.take(count) |> Enum.map_join("", &("    " <> &1 <> "\n"))

  @fillers [
    """
      def noise_tally(a, b), do: noise_tally_step({a, b}, [a | List.wrap(b)])
      defp noise_tally_step(pair, list), do: Enum.map(list, fn item -> {item, pair} end)
    """,
    """
      def noise_label(a, b) do
        case Map.get(%{k: a}, :k) do
          x when is_integer(x) -> x + 1
          _ -> if is_list(b), do: length(b), else: b
        end
      end
    """
  ]

  defp fillers(count), do: @fillers |> Enum.take(count) |> Enum.join("\n")

  defp dead_code do
    """
      def noise_dead(a, b), do: noise_dead_step({a, b}, [a | List.wrap(b)])
      defp noise_dead_step(x, y), do: Enum.map(y, fn e -> {e, x} end)
    """
  end

  @doc """
  `own`, a scenario's clauses of `handle_cast/2`, with the noise's
  clauses for requests the scenario is not about before or after them.
  """
  @spec cast_clauses(knobs(), String.t()) :: String.t()
  def cast_clauses(%{noise: %{clauses: count, clauses_first: first?}}, own) do
    extra =
      for n <- 1..count//1, into: "" do
        "  def handle_cast({:noise_note_#{n}, _value}, state), do: {:noreply, state}\n"
      end

    if first?, do: extra <> own, else: own <> extra
  end

  # ── The classes ────────────────────────────────────────────────────

  # A wait on a monitor that can end by its timeout with the monitor
  # still in place.
  defp body(%{class: :monitor_wait} = k, planted?, _tag) do
    monitor =
      case {k.helper, k.monitor} do
        {:inline, form} -> monitor_call(form)
        {_helper, _form} -> "watch(pid)"
      end

    release =
      cond do
        planted? -> ""
        k.release == :helper -> "        release(ref)\n"
        true -> "        #{demonitor_call(k.demonitor)}\n"
      end

    helpers =
      case k.helper do
        :inline ->
          ""

        :watch ->
          helper(:helper, "watch(pid)", monitor_call(k.monitor))

        :watch_works ->
          helper(:helper_works, "watch(pid)", monitor_call(k.monitor))

        # Ending by a call of its own module, `watch/1` is a function
        # and no forward.
        :watch_relayed ->
          "  defp watch(pid), do: watch_marked(pid)\n" <>
            helper(:helper_works, "watch_marked(pid)", monitor_call(k.monitor))
      end <>
        if(not planted? and k.release == :helper,
          do: "  defp release(ref), do: #{demonitor_call(k.demonitor)}\n",
          else: ""
        )

    """
      def wait(pid) do
    #{pre(k)}    ref = #{monitor}

        receive do
          {:DOWN, ^ref, :process, _pid, _reason} -> :down
        after
          1000 ->
    #{release}        :timeout
        end
      end

    #{helpers}
    """
  end

  # A server that sends itself a message it has no clause for.
  defp body(%{class: :unhandled_message} = k, planted?, _tag) do
    {message, pattern} =
      case k.message do
        :atom -> {":tock", ":tock"}
        :tuple -> {"{:loaded, :defaults}", "{:loaded, _what}"}
        :literal -> {"{:loaded, :defaults}", "{:loaded, :defaults}"}
      end

    of_answer? = not planted? and k.repair == :of_answer

    message =
      if of_answer?, do: "Application.fetch_env!(:argus_scenario, :message)", else: message

    to = if k.where == :helper_handed, do: "pid", else: "self()"

    send =
      case k.send do
        :send -> "send(#{to}, #{message})"
        :send_after -> "Process.send_after(#{to}, #{message}, 1_000)"
        :erlang_send_after -> ":erlang.send_after(1_000, #{to}, #{message})"
        :process_send -> "Process.send(#{to}, #{message}, [])"
        :erlang_send -> ":erlang.send(#{to}, #{message})"
      end

    {sent, notify} =
      case k.where do
        :inline -> {send, ""}
        :helper -> {"notify()", helper(:helper, "notify", send)}
        :helper_works -> {"notify()", helper(:helper_works, "notify", send)}
        :helper_handed -> {"notify(self())", "  defp notify(pid), do: #{send}\n"}
      end

    core = fn callback -> if k.callback == callback, do: pre(k) <> "    #{sent}\n", else: "" end

    {behaviour, start_call} =
      case k.server do
        :elixir -> {"  use GenServer\n", "GenServer.start_link(MODULE, arg)"}
        :raw -> {"  @behaviour :gen_server\n", ":gen_server.start_link(MODULE, arg, [])"}
      end

    start =
      case k.start do
        :inline ->
          "  def start_link(arg), do: #{String.replace(start_call, "MODULE", "__MODULE__")}\n"

        :helper ->
          "  def start_link(arg), do: start(__MODULE__, arg)\n" <>
            "  defp start(module, arg), do: #{String.replace(start_call, "MODULE", "module")}\n"
      end

    init =
      if k.callback == :handle_continue,
        do: "  def init(arg), do: {:ok, arg, {:continue, :load}}\n",
        else: "  def init(arg) do\n#{core.(:init)}    {:ok, arg}\n  end\n"

    continue =
      if k.callback == :handle_continue,
        do:
          "  def handle_continue(:load, state) do\n#{core.(:handle_continue)}    {:noreply, state}\n  end\n",
        else: ""

    tick =
      "  def handle_info(:tick, state) do\n#{core.(:handle_info)}    {:noreply, state}\n  end\n"

    taken = "  def handle_info(#{pattern}, state), do: {:noreply, state}\n"

    info =
      cond do
        planted? or of_answer? -> tick
        k.noise.clauses_first -> taken <> tick
        true -> tick <> taken
      end

    behaviour <>
      start <>
      init <>
      "  def handle_call(:ask, _from, state) do\n#{core.(:handle_call)}    {:reply, :ok, state}\n  end\n" <>
      cast_clauses(
        k,
        "  def handle_cast(:poke, state) do\n#{core.(:handle_cast)}    {:noreply, state}\n  end\n"
      ) <>
      info <>
      continue <>
      notify
  end

  # A claim on an ETS row: a read that finds no row decides the write
  # of one, and another process can write it between the two. Repaired
  # by the one operation that does both; and no claim at all where the
  # write is to another table than the read's.
  defp body(%{class: :ets_claim} = k, planted?, tag) do
    {table, other, head, new} = ets_tables(k, tag)
    written = if planted? or k.repair == :insert_new, do: table, else: other
    atomic? = not planted? and k.repair == :insert_new

    {check, absent} =
      case k.check do
        :lookup -> {":ets.lookup(TABLE, key)", "[]"}
        :member -> {":ets.member(TABLE, key)", "false"}
      end

    check_call =
      if k.helper in [:check, :both],
        do: "read(#{table}, key)",
        else: String.replace(check, "TABLE", table)

    act_call =
      if k.helper in [:act, :both],
        do: "put(#{written}, key)",
        else: ":ets.insert(#{written}, {key, self()})"

    # The repair that writes another table also reads it, in the
    # claiming function itself: the other table is one the function
    # knows, and still not the one its check read.
    answer = if written == table, do: ":ok", else: ":ets.member(#{other}, key)"

    claim =
      if atomic? do
        """
          def claim(#{head}) do
        #{pre(k)}    if :ets.insert_new(#{table}, {key, self()}), do: :ok, else: :taken
          end
        """
      else
        """
          def claim(#{head}) do
        #{pre(k)}    case #{check_call} do
              #{absent} ->
                #{act_call}
                #{answer}

              _ ->
                :taken
            end
          end
        """
      end

    helpers =
      if(not atomic? and k.helper in [:check, :both],
        do: "  defp read(table, key), do: #{String.replace(check, "TABLE", "table")}\n",
        else: ""
      ) <>
        if(not atomic? and k.helper in [:act, :both],
          do: "  defp put(table, key), do: :ets.insert(table, {key, self()})\n",
          else: ""
        )

    owner = if k.driver == :reads_both, do: "    :ets.lookup(#{other}, key)\n", else: ""

    driver =
      cond do
        k.driver == false ->
          ""

        k.table == :named ->
          "  def run(key) do\n    new()\n    spawn(fn -> claim(key) end)\n#{owner}    claim(key)\n  end\n"

        true ->
          "  def run(key) do\n    db = new()\n    spawn(fn -> claim(db, key) end)\n#{owner}    claim(db, key)\n  end\n"
      end

    new <> driver <> claim <> helpers
  end

  # A server that cancels a timer it armed for itself and does not take
  # the message the timer may already have sent.
  defp body(%{class: :timer_cancel} = k, planted?, _tag) do
    arm = timer_arm(k.arm)
    on_exit? = not planted? and k.repair == :on_exit
    flushes? = not planted? and k.repair == :flush

    cancel = fn ref ->
      case k.cancel do
        :process_cancel_timer -> "Process.cancel_timer(#{ref})"
        :erlang_cancel_timer -> ":erlang.cancel_timer(#{ref})"
      end
    end

    poll = fn indent ->
      "#{indent}receive do\n#{indent}  :tick -> :ok\n#{indent}after\n#{indent}  0 -> :ok\n#{indent}end\n"
    end

    {flush, drain} =
      case k.flush do
        :inline ->
          {poll.("        "), ""}

        # A helper that is a function: it binds the receive's answer and
        # goes on.
        :helper_works ->
          {"        drain()\n",
           "  defp drain do\n    answer =\n" <>
             poll.("      ") <> "\n    :erlang.yield()\n    answer\n  end\n"}

        :closure ->
          {"        Enum.each([:tick], fn _message ->\n" <>
             poll.("          ") <> "        end)\n", ""}
      end

    cancelled =
      if flushes? do
        "    if state.timer do\n      if #{cancel.("state.timer")} == false do\n" <>
          flush <> "      end\n    end\n"
      else
        "    if state.timer, do: #{cancel.("state.timer")}\n"
      end

    release = "  defp release(state) do\n#{cancelled}    :ok\n  end\n"

    # The helper that yields and ends by calling another is a function,
    # and no forward.
    cleanup = "  defp cleanup(state) do\n    :erlang.yield()\n    release(state)\n  end\n"

    {reset, helpers} =
      case {k.where, k.terminate} do
        _where when on_exit? ->
          {"", "  def terminate(_reason, state), do: cleanup(state)\n" <> cleanup <> release}

        {:inline, _terminate} ->
          {cancelled, ""}

        {:helper, :none} ->
          {"    release(state)\n", release}

        {:helper, :shares_helper} ->
          {"    release(state)\n",
           "  def terminate(_reason, state), do: release(state)\n" <> release}

        {:helper, :shares_cleanup} ->
          {"    cleanup(state)\n",
           "  def terminate(_reason, state), do: cleanup(state)\n" <> cleanup <> release}

        {handed, _terminate} ->
          stop =
            case handed do
              :handed ->
                "  defp stop(nil), do: :ok\n  defp stop(ref), do: #{cancel.("ref")}\n"

              :handed_twice ->
                "  defp stop(ref) do\n    :erlang.yield()\n    cancel(ref)\n  end\n" <>
                  "  defp cancel(nil), do: :ok\n  defp cancel(ref), do: #{cancel.("ref")}\n"
            end

          {"    stop(state.timer)\n" <> if(flushes?, do: poll.("    "), else: ""), stop}
      end

    # A function handed its message is exported wherever one is written
    # here: the compiler writes the atom in place of a private
    # function's parameter that every caller hands the same atom, and
    # the function would send a literal.
    relay = "  def later(message), do: schedule(message, 1_000)\n"
    handed = "  def schedule(message, ms), do: #{timer_arm(k.arm, "message", "ms")}\n"

    {armed, schedule} =
      case k.schedule do
        inline when inline in [:inline, :inline_works] ->
          {arm, ""}

        :helper_wrapped ->
          {"start()",
           "  defp start do\n    ref = schedule()\n    :erlang.yield()\n    ref\n  end\n" <>
             helper(:helper_works, "schedule", arm)}

        :relayed ->
          {"later(:tick)", relay <> handed}

        :relayed_twice ->
          {"soon(:tick)", "  def soon(message), do: later(message)\n" <> relay <> handed}

        :spelled_above ->
          {"tick_later()", "  defp tick_later, do: later(:tick)\n" <> relay <> handed}

        shape ->
          {"schedule()", helper(shape, "schedule", arm)}
      end

    # `:inline_works` binds the reference and does something else before
    # it stores it: the reference waits in a stack slot across a call.
    {arm_call, arming} =
      cond do
        k.message == :param ->
          {fn state -> "arm(#{state}, :tick)" end,
           "  def arm(state, message), do: " <>
             "Map.put(state, :timer, #{timer_arm(k.arm, "message", "1_000")})\n"}

        k.schedule == :inline_works ->
          {fn state -> "arm(#{state})" end,
           "  defp arm(state) do\n    ref = #{armed}\n    :erlang.yield()\n" <>
             "    Map.put(state, :timer, ref)\n  end\n"}

        true ->
          {fn state -> "arm(#{state})" end,
           "  defp arm(state), do: Map.put(state, :timer, #{armed})\n"}
      end

    {cast_return, call_return} =
      if on_exit?,
        do: {"{:stop, :normal, state}", "{:stop, :normal, :ok, state}"},
        else: {"{:noreply, #{arm_call.("state")}}", "{:reply, :ok, #{arm_call.("state")}}"}

    own_cast =
      if k.callback == :handle_cast,
        do: "  def handle_cast(:reset, state) do\n#{pre(k)}#{reset}    #{cast_return}\n  end\n",
        else: "  def handle_cast(:poke, state), do: {:noreply, state}\n"

    call =
      if k.callback == :handle_call,
        do:
          "  def handle_call(:reset, _from, state) do\n#{pre(k)}#{reset}    #{call_return}\n  end\n",
        else: ""

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(_arg), do: {:ok, #{arm_call.("%{timer: nil}")}}\n" <>
      call <>
      cast_clauses(k, own_cast) <>
      "  def handle_info(:tick, state), do: {:noreply, #{arm_call.("state")}}\n" <>
      arming <>
      schedule <>
      helpers <>
      if(flushes?, do: drain, else: "")
  end

  # A periodic timer armed again by a cast while the loop it belongs to
  # still runs: a second loop, which nothing can stop where the first
  # one's reference was dropped or written over.
  defp body(%{class: :timer_rearmed, keep: keep} = k, planted?, _tag)
       when keep in [:dropped, :dropped_below] do
    {message, tick, head} =
      case k.message do
        :literal -> {":tick", "", ""}
        :param -> {"message", ", :tick", ", message"}
      end

    arm = timer_arm(k.arm, message, "1_000")

    # `:dropped_below` arms in a helper that hands the reference back.
    {armed, schedule} =
      case keep do
        :dropped -> {arm, ""}
        :dropped_below -> {"schedule()", "  defp schedule, do: #{arm}\n"}
      end

    # Exported where it is handed its message, as `timer_cancel`'s is.
    defines = if k.message == :param, do: "def", else: "defp"

    arming =
      if planted? do
        "  #{defines} arm(%{timers: %{}} = state, _key#{head}) do\n    #{armed}\n    state\n  end\n"
      else
        "  #{defines} arm(%{timers: %{} = timers} = state, key#{head}) do\n    ref = #{armed}\n" <>
          "    %{state | timers: Map.put(timers, key, ref)}\n  end\n"
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(_arg), do: {:ok, arm(%{timers: %{}}, :first#{tick})}\n" <>
      cast_clauses(
        k,
        "  def handle_cast({:watch, key}, state) do\n#{pre(k)}    {:noreply, arm(state, key#{tick})}\n  end\n"
      ) <>
      "  def handle_info(:tick, state), do: {:noreply, arm(state, :again#{tick})}\n" <>
      arming <>
      schedule
  end

  defp body(%{class: :timer_rearmed} = k, planted?, _tag) do
    arm = timer_arm(k.arm)

    arming =
      case k.keep do
        :put_last ->
          "  defp arm(state), do: Map.put(state, :timer, #{arm})\n"

        :helper_puts_last ->
          "  defp arm(state), do: put_timer(state, #{arm})\n" <>
            "  defp put_timer(state, ref), do: Map.put(state, :timer, ref)\n"

        :schedule_helper ->
          "  defp arm(state), do: Map.put(state, :timer, schedule())\n" <>
            "  defp schedule, do: #{arm}\n"
      end

    cancel =
      if planted?, do: "", else: "    if state.timer, do: Process.cancel_timer(state.timer)\n"

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(_arg), do: {:ok, arm(%{timer: nil})}\n" <>
      cast_clauses(
        k,
        "  def handle_cast(:reset, state) do\n#{pre(k)}#{cancel}    {:noreply, arm(state)}\n  end\n"
      ) <>
      "  def handle_info(:tick, state), do: {:noreply, arm(state)}\n" <>
      arming
  end

  # A start whose answer is dropped: the process that did not start is
  # found out about later, by whoever calls it.
  defp body(%{class: :dropped_start} = k, planted?, tag) do
    start =
      @start_spellings |> Map.fetch!(k.form) |> String.replace(":NAME", ":scenario_#{tag}")

    {start, helper} =
      case k.where do
        :inline -> {start, ""}
        shape -> {"start(arg)", helper(shape, "start(arg)", start)}
      end

    use =
      cond do
        planted? ->
          "    #{start}\n    :done\n"

        k.check == :match ->
          "    {:ok, _pid} = #{start}\n    :done\n"

        true ->
          "    case #{start} do\n      {:ok, _pid} -> :done\n      other -> {:failed, other}\n    end\n"
      end

    "  use GenServer\n" <>
      "  def init(arg), do: {:ok, arg}\n" <>
      "  def boot(arg) do\n#{pre(k)}#{use}  end\n" <>
      helper
  end

  # A server that stops a process it monitors: the monitor's `:DOWN`
  # then arrives for a process the server has forgotten, and its clause
  # takes the stop for a crash.
  defp body(%{class: :kills_monitored} = k, planted?, _tag) do
    stop_call =
      case k.stop do
        :exit_kill -> "Process.exit(PID, :kill)"
        :task_supervisor -> "Task.Supervisor.terminate_child(:scenario_tasks, PID)"
        form -> Map.fetch!(@stop_spellings, form)
      end

    stop =
      case k.helper do
        :inline -> String.replace(stop_call, "PID", "Map.fetch!(watched, ref)")
        :helper -> "stop(Map.fetch!(watched, ref))"
      end

    release = if planted?, do: :none, else: k.release

    before_stop =
      case release do
        :caller -> "    Process.demonitor(ref, [:flush])\n"
        :sibling -> "    release(ref)\n"
        _ -> ""
      end

    forget = if release == :callee, do: "forget(watched, ref)", else: "Map.delete(watched, ref)"

    # A helper's body as its one call, or with an answer of its own.
    helper = fn head, call ->
      case k.helpers do
        :forward -> "  defp #{head}, do: #{call}\n"
        :own -> "  defp #{head} do\n    #{call}\n    :done\n  end\n"
      end
    end

    helpers =
      if(k.helper == :helper,
        do: helper.("stop(pid)", String.replace(stop_call, "PID", "pid")),
        else: ""
      ) <>
        case release do
          :callee ->
            "  defp forget(watched, ref) do\n    Process.demonitor(ref, [:flush])\n    Map.delete(watched, ref)\n  end\n"

          :sibling ->
            helper.("release(ref)", "Process.demonitor(ref, [:flush])")

          _ ->
            ""
        end

    own_cast =
      "  def handle_cast({:drop, ref}, watched) do\n" <>
        pre(k) <> before_stop <> "    #{stop}\n    {:noreply, #{forget}}\n  end\n"

    watch =
      case k.watched do
        :handed ->
          """
            def handle_call({:watch, pid}, _from, watched) do
              {:reply, :ok, Map.put(watched, Process.monitor(pid), pid)}
            end
          """

        :started ->
          """
            def handle_call({:watch, arg}, _from, watched) do
              {:ok, pid} = Agent.start(fn -> arg end)
              {:reply, :ok, Map.put(watched, Process.monitor(pid), pid)}
            end
          """
      end

    """
      use GenServer
      def init(_arg), do: {:ok, %{}}

    #{watch}
    #{cast_clauses(k, own_cast)}
      def handle_info({:DOWN, ref, :process, _pid, reason}, watched) do
        {:noreply, watched |> Map.delete(ref) |> Map.put(:crashed, reason)}
      end

    #{helpers}
    """
  end

  defp timer_arm(form), do: timer_arm(form, ":tick", "1_000")

  defp timer_arm(:process_send_after, message, ms),
    do: "Process.send_after(self(), #{message}, #{ms})"

  defp timer_arm(:erlang_send_after, message, ms),
    do: ":erlang.send_after(#{ms}, self(), #{message})"

  defp monitor_call(:process_monitor), do: "Process.monitor(pid)"
  defp monitor_call(:erlang_monitor), do: ":erlang.monitor(:process, pid)"

  defp demonitor_call(:process_demonitor), do: "Process.demonitor(ref, [:flush])"
  defp demonitor_call(:erlang_demonitor), do: ":erlang.demonitor(ref, [:flush])"

  # The table a claim is on and another the module makes, as the claim
  # spells them; the claim's parameters; and what makes the tables.
  defp ets_tables(%{table: :named}, tag) do
    new = """
      def new do
        :ets.new(:claims_#{tag}, [:named_table, :public, :set])
        :ets.new(:owners_#{tag}, [:named_table, :public, :set])
        :ok
      end
    """

    {":claims_#{tag}", ":owners_#{tag}", "key", new}
  end

  defp ets_tables(%{table: :field}, tag) do
    new = """
      defstruct [:claims, :owners]

      def new do
        %__MODULE__{
          claims: :ets.new(:claims_#{tag}, [:public]),
          owners: :ets.new(:owners_#{tag}, [:public])
        }
      end
    """

    {"db.claims", "db.owners", "db, key", new}
  end

  defp ets_tables(%{table: :sliced}, _tag) do
    new = """
      defstruct [:claims, :owners]

      def new do
        tables =
          Map.new([claims: :set, owners: :set], fn {name, type} ->
            {name, :ets.new(name, [type, :public])}
          end)

        %__MODULE__{claims: tables.claims, owners: tables.owners}
      end
    """

    {"db.claims", "db.owners", "db, key", new}
  end

  # ── Checking ───────────────────────────────────────────────────────

  @doc "The exceptions a file lists (`t:exception/0`)."
  @spec read_exceptions(Path.t()) :: [exception()]
  def read_exceptions(path) do
    {exceptions, _bindings} = Code.eval_file(path)
    exceptions
  end

  @doc "Whether `exception` is about the scenario `knobs` describe."
  @spec matches?(exception(), knobs()) :: boolean()
  def matches?(%{knobs: wanted}, knobs), do: holds?(wanted, knobs)

  defp holds?(wanted, knobs) do
    Enum.all?(wanted, fn
      {:noise, noise} -> holds?(noise, knobs.noise)
      {knob, values} when is_list(values) -> Map.get(knobs, knob, :no_such_knob) in values
      {knob, value} -> Map.get(knobs, knob, :no_such_knob) == value
    end)
  end

  @doc """
  Holds the properties of every scenario of `scenarios`, in one
  program solved once: each scenario's planted and repaired modules,
  and both again with the noise at its plainest where it is not. With
  `bystanders: true` the program stands beside modules that call
  nothing of it (`Argus.Test.Metamorphic.Relations.bystanders/0`),
  which must change nothing. With `toolchain:` the program is compiled
  by that toolchain's own compiler
  (`Argus.Test.Metamorphic.build_with/4`), and the same is held of it.

  A property an exception names for a scenario must fail of it; any
  other failure, and an excepted property that holds, fail the test
  with the scenario's knobs and source.
  """
  @spec check!([knobs()], keyword()) :: :ok
  def check!(scenarios, opts \\ []) do
    case failing(scenarios, opts) do
      [] ->
        :ok

      failures ->
        raise ExUnit.AssertionError,
          message: Enum.map_join(failures, "\n\n", fn {_knobs, _property, text} -> text end)
    end
  end

  @doc """
  What `check!/2` fails by: each scenario and property that does not
  hold as the exceptions say, with the failure's text. Empty when all
  hold.
  """
  @spec failing([knobs()], keyword()) :: [{knobs(), property(), String.t()}]
  def failing(scenarios, opts \\ []) do
    built = build(scenarios, opts)
    analyses = scenarios |> Enum.map(&expectation(&1).analysis) |> Enum.uniq() |> Enum.sort()

    # The program is solved by the analyses its scenarios' findings are
    # of, and no others.
    findings = Metamorphic.findings(built.program, analyses: analyses)
    judge(built, findings, opts)
  end

  @typedoc "Scenarios compiled as one program (`build/2`), and each module's source."
  @type built :: %{
          scenarios: [knobs()],
          program: Metamorphic.Program.t(),
          rendered: %{
            {non_neg_integer(), :planted | :repaired, :noisy | :plain} => {String.t(), String.t()}
          }
        }

  @doc """
  `scenarios` as one program: each scenario's planted and repaired
  modules, and both again with the noise at its plainest where it is
  not, compiled (`opts` as `check!/2`'s) and not yet solved.
  """
  @spec build([knobs()], keyword()) :: built()
  def build(scenarios, opts \\ []) do
    label = "Scenario#{System.unique_integer([:positive])}"
    dir = Keyword.get_lazy(opts, :dir, fn -> Argus.Test.Files.tmp_dir!("argus_scenarios") end)

    rendered =
      for {knobs, index} <- Enum.with_index(scenarios),
          {variant, noise} <- variants(knobs),
          into: %{} do
        local = "S#{index}." <> variant_name(variant, noise)
        knobs = if noise == :plain, do: plain(knobs), else: knobs
        name = "Argus.Test.Fixtures.Kinds." <> local

        {{index, variant, noise},
         {local, render(knobs, name, variant, "#{label}_#{index}_#{variant}_#{noise}")}}
      end

    source = rendered |> Enum.sort() |> Enum.map_join("\n", fn {_key, {_local, text}} -> text end)

    families =
      [{"scenarios", source}] ++
        if(Keyword.get(opts, :bystanders, false),
          do: [{"bystanders", Metamorphic.Relations.bystanders()}],
          else: []
        )

    program =
      case Keyword.get(opts, :toolchain) do
        nil -> Metamorphic.build(families, label, dir)
        toolchain -> Metamorphic.build_with(toolchain, families, label, dir)
      end

    # A derived protocol compiled in a running VM is told that the
    # protocol is consolidated, which a project's own build is not.
    warnings =
      program.warnings
      |> Map.values()
      |> List.flatten()
      |> Enum.reject(&String.contains?(&1, "has already been consolidated"))

    assert warnings == [],
           "the scenarios compile with warnings, which is the generator's fault:\n" <>
             inspect(program.warnings, pretty: true) <> "\n\n" <> source

    %{scenarios: scenarios, program: program, rendered: rendered}
  end

  @doc """
  What `findings`, argus's report of a built program, fail the
  scenarios' properties by (`failing/2`). Findings of other programs
  solved beside it are not read.
  """
  @spec judge(built(), [Argus.Findings.finding()], keyword()) ::
          [{knobs(), property(), String.t()}]
  def judge(%{scenarios: scenarios, program: program, rendered: rendered}, findings, opts \\ []) do
    exceptions = Keyword.get(opts, :exceptions, [])

    # A scenario's module may hold modules of its own (a supervisor
    # beside its children): what is reported of any of them is
    # reported of the scenario.
    places =
      findings
      |> Metamorphic.places(program.root)
      |> Enum.concat(module_places(findings, program.root))
      |> Enum.reject(fn {_analysis, _kind, _module, function, _arity} ->
        String.starts_with?(Atom.to_string(function), @noise_prefix)
      end)
      |> Enum.group_by(
        fn {_analysis, _kind, module, _function, _arity} ->
          module |> String.split(".") |> Enum.take(2) |> Enum.join(".")
        end,
        fn {analysis, kind, _module, function, arity} ->
          {analysis, kind, unnumbered(function), arity}
        end
      )

    at = fn index, variant, noise ->
      {local, _text} = Map.fetch!(rendered, {index, variant, noise})
      places |> Map.get(local, []) |> Enum.sort()
    end

    # What is reported twice, at a helper and at its only caller, by
    # the scenario's module.
    twice =
      findings
      |> Argus.Test.Duplicates.pairs(program.beams)
      |> Enum.group_by(fn %{helper: {module, _function, _arity}} ->
        module
        |> Metamorphic.local_name(program.root)
        |> String.split(".")
        |> Enum.take(2)
        |> Enum.join(".")
      end)

    twice_at = fn index ->
      for variant <- [:planted, :repaired],
          {local, _text} = Map.fetch!(rendered, {index, variant, :noisy}),
          %{kind: kind, helper: {_, helper, arity}, caller: {_, caller, caller_arity}} <-
            Map.get(twice, local, []),
          do: {variant, kind, {helper, arity}, {caller, caller_arity}}
    end

    # Where a finding expected at `function` of a scenario's planted
    # module stands (`standing/2`).
    stands = fn index, function ->
      {local, _text} = Map.fetch!(rendered, {index, :planted, :noisy})
      suffix = "." <> local <> ".beam"
      program.beams |> Enum.find(&String.ends_with?(&1, suffix)) |> standing(function)
    end

    for {knobs, index} <- Enum.with_index(scenarios),
        {property, failed?, detail} <- verdicts(knobs, index, at, twice_at, stands),
        excepted = Enum.filter(exceptions, &(&1.property == property and matches?(&1, knobs))),
        failed? != (excepted != []) do
      text = fn variant ->
        {_local, text} = Map.fetch!(rendered, {index, variant, :noisy})
        text
      end

      {knobs, property, failure(knobs, property, failed?, detail, excepted, text)}
    end
  end

  # Where a finding expected at `function` of the module in `beam`
  # stands: at the function, or, where the function is a helper that
  # only forwards and so is read where it is called
  # (`Argus.Pipeline.Forwarders`), at each function that calls it. A
  # class says which function holds the flaw as it is written, and need
  # not know which of its helpers' forms the compiler leaves a lone call.
  defp standing(nil, function), do: [function]

  defp standing(beam, function) do
    {:ok, data} = BeamSpy.BeamFile.disassemble(File.read!(beam))
    presented = Argus.Pipeline.Forwarders.present(data)
    kept = MapSet.new(presented.functions, fn {:function, name, arity, _, _} -> {name, arity} end)
    stands(data, kept, [function], [])
  end

  defp stands(_data, _kept, [], found),
    do: found |> Enum.map(fn {name, arity} -> {unnumbered(name), arity} end) |> Enum.uniq()

  defp stands(data, kept, [{name, arity} = function | rest], found) do
    if MapSet.member?(kept, function) do
      stands(data, kept, rest, [function | found])
    else
      callers =
        for {:function, caller, caller_arity, _, instrs} <- data.functions,
            Enum.any?(instrs, fn instr ->
              match?(
                {:ok, _module, ^name, ^arity},
                Argus.Extractor.Helpers.match_local_call(instr)
              )
            end),
            {caller, caller_arity} != function,
            do: {caller, caller_arity}

      stands(data, kept, callers ++ rest, found)
    end
  end

  # A finding of a module and no function of it (a supervisor listed
  # as a worker) has no place as `Argus.Test.Metamorphic` reads one:
  # here it is at the function `:module`, which no program defines by
  # that arity.
  defp module_places(findings, root) do
    for %{analysis: analysis, kind: kind, mfa: nil, module: module} <- findings,
        module != nil,
        do: {analysis, kind, Metamorphic.local_name(module, root), :module, -1}
  end

  # A closure's name without its number among its function's closures:
  # a statement of the noise that makes a closure numbers the
  # scenario's own one later.
  defp unnumbered(function) do
    name = Atom.to_string(function)

    case Regex.replace(~r/-fun-\d+-$/, name, "-fun-") do
      ^name -> function
      other -> String.to_atom(other)
    end
  end

  defp variants(%{noise: noise}) do
    noisy = [{:planted, :noisy}, {:repaired, :noisy}]
    if noise == @plain_noise, do: noisy, else: noisy ++ [{:planted, :plain}, {:repaired, :plain}]
  end

  defp variant_name(variant, noise),
    do: Macro.camelize("#{variant}") <> if(noise == :plain, do: "Plain", else: "")

  # Each property of one scenario: whether it fails, and what was seen.
  defp verdicts(knobs, index, at, twice_at, stands) do
    expected = expectation(knobs)
    planted = at.(index, :planted, :noisy)
    repaired = at.(index, :repaired, :noisy)

    functions =
      if expected.function == :any, do: :any, else: stands.(index, expected.function)

    fires? =
      Enum.any?(planted, fn {analysis, kind, function, arity} ->
        analysis == expected.analysis and String.starts_with?(kind, expected.kind) and
          (functions == :any or {function, arity} in functions)
      end)

    left =
      Enum.filter(repaired, fn {analysis, kind, _function, _arity} ->
        analysis == expected.analysis and String.starts_with?(kind, expected.family)
      end)

    noise =
      if knobs.noise == @plain_noise do
        []
      else
        for variant <- [:planted, :repaired],
            plain = at.(index, variant, :plain),
            noisy = at.(index, variant, :noisy),
            plain != noisy,
            do: {variant, plain: plain, with_noise: noisy}
      end

    others =
      for {variant, reported} <- [planted: planted, repaired: repaired],
          {analysis, kind, _function, _arity} <- reported,
          analysis == expected.analysis,
          not String.starts_with?(kind, expected.family),
          uniq: true,
          do: {variant, kind}

    also = expected |> Map.get(:also, []) |> Enum.sort()

    [
      {:quiet, Enum.sort(others) != also,
       "beside the flaw the scenario's analysis reports #{inspect(Enum.sort(others))}, " <>
         "and the class says #{inspect(also)}"},
      {:planted, not fires?, "the planted module is reported as #{inspect(planted)}"},
      {:repaired, left != [], "the repaired module is reported as #{inspect(left)}"},
      {:noise, noise != [], "the noise changes the report: #{inspect(noise)}"},
      {:once, twice_at.(index) != [],
       "reported at a helper and again at its only caller: #{inspect(twice_at.(index))}"}
    ]
  end

  defp failure(knobs, property, true, detail, [], text) do
    expected = expectation(knobs)

    "a scenario fails its #{property} property (expected #{expected.analysis} " <>
      "#{expected.kind} at #{inspect(expected.function)}): #{detail}\n" <>
      "knobs: #{inspect(knobs, limit: :infinity)}\n" <>
      "If argus is known to get this wrong, list the knob values in " <>
      "test/kinds/scenario_exceptions.exs with the reason.\n\n" <>
      "── planted ──\n" <> text.(:planted) <> "\n── repaired ──\n" <> text.(:repaired)
  end

  defp failure(knobs, property, false, _detail, excepted, _text) do
    names = Enum.map_join(excepted, ", ", &inspect(&1.name))

    "a scenario holds its #{property} property, which the exception #{names} says " <>
      "it does not: narrow the exception's knobs, or remove it\n" <>
      "knobs: #{inspect(knobs, limit: :infinity)}"
  end
end
