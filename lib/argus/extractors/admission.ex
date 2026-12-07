defmodule Argus.Extractors.Admission do
  @moduledoc false

  # Calls a function makes only once an admission control lets it.
  #
  # A request that starts a child under a supervisor with no
  # `max_children` is reported as a way to start children under no limit
  # (`unbounded_children_from_request`). A program may bound them
  # elsewhere: an admission check on the way from the request to the
  # start that refuses the work when too much is running (issue 19).
  # This extractor says, one function at a time, which of a function's
  # calls every path reaches through such a control; the rules compose
  # the functions (`Argus.Rules.Analyses.UnsafeInput`, `open_start`),
  # and report only a start some path reaches through none.
  #
  # ## What counts as a control
  #
  # Four shapes, each read from the function's own instructions.
  #
  # - **A count compared with a bound** (`count`). A branch on an
  #   ordering comparison (`<`, `>=`, `>`, `=<`) one of whose operands is
  #   made of a count the function read: a `:counters` or `:atomics`
  #   cell, an ETS counter updated or a table's size, the children a
  #   supervisor counts or lists, a registry's count (`@count_reads`),
  #   through a map key, a tuple element, `length/1`, `map_size/1` and
  #   arithmetic. The call is admitted on the edge where the count is
  #   below the other operand, and only when every path to it takes that
  #   edge (`SecurityValues.edge_covers?/4`: the branch dominates the
  #   call and without the edge the call is unreachable). The other
  #   operand is not read, but for a literal that is no number
  #   (`count < :infinity` refuses nothing).
  # - **A semaphore asked** (`acquire`). A branch on the boolean a
  #   `Semaphore.acquire/2` answered, the call on the edge where it is
  #   true.
  # - **A pool's worker held** (`pool`). A fun the function builds and
  #   hands to a call that runs it while it holds one of a fixed number
  #   of workers or slots (`@pool_calls`), and to nothing else: the fun's
  #   body runs as many times at once as the pool has workers.
  # - **An admission function's answer**. A branch on what a call of a
  #   function of the program answered: an atom it is compared with or
  #   selected by (`:ok`, `true`), the tag of a tuple (`{:ok, _}`), or
  #   any answer but `false` and `nil` (`if Limiter.admit?()`). The
  #   function called is another's to read, so the row names it and the
  #   answer, and the rules ask that function whether it gives that
  #   answer only where one of the controls above admits
  #   (`admits_by_answer`): `Limiter.admit/0`, which compares a counter
  #   with its limit and answers `:ok` below it.
  #
  # A control admits one pass of what it guards. A fun built under one,
  # which a call may then run for each element of a collection, has a
  # row all the same: that the control bounds nothing under a loop is
  # the rules' to say (`repeats`), which know what is a fun and what
  # calls itself.
  #
  # What this does not establish is stated where the finding is worded
  # and in `docs/analyses/unsafe-input.md`: that the count is of the
  # children started, that the bound is finite, that a slot is given
  # back. A comparison for equality is no control (`count != 0` bounds
  # nothing), nor is a rate limit (it bounds arrivals in a window, not
  # what runs at once), nor a limiter in another process, whose state is
  # no count this reads. Each of those leaves the finding, with its
  # wording.
  #
  # ## Emitted facts
  #
  # - `admitted_start(func, control)` — every call in `func` that
  #   starts a child of a supervisor at run time is admitted by a control
  #   of that kind.
  # - `admitted_call(caller, callee, control)` — every call of `callee`
  #   in `caller`, and every fun `caller` builds that is `callee`, is
  #   admitted by a control of that kind.
  # - `admitted_start_if(func, gate, answer)` and `admitted_call_if(caller,
  #   callee, gate, answer)` — the same, where the control is that a call
  #   of the function `gate` answered `answer`: an atom or a tuple's tag
  #   as `inspect/1` spells it, `truthy`, or `not` and a term for any
  #   answer but that term.
  # - `admits_by_answer(func, answer, control)` — `func` answers
  #   `answer` only where a control of that kind admits: every place that
  #   makes that answer is reached only through the control's edge, and
  #   every return's answer is read.
  #
  # A function with one start or call that is admitted and another that
  # is not has no row: the rows say "every". A function whose calls and
  # tests are too many to ask each of each (`@budget`) has none either.

  @behaviour Argus.Extractor

  alias Argus.Extractor.CallSites
  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Resolve
  alias Argus.Extractor.Runtime
  alias Argus.Extractor.Terms
  alias Argus.Extractors.SecurityValues
  alias Argus.Instr
  alias Argus.Instr.Reaching
  alias Argus.InstrId

  import Argus.Extractor.Facts, only: [add_fact: 3]

  # The reads of a count of what is running or held.
  @count_reads [
    {:counters, :get, 2},
    {:atomics, :get, 2},
    {:atomics, :add_get, 3},
    {:atomics, :sub_get, 3},
    {:ets, :update_counter, 3},
    {:ets, :update_counter, 4},
    {:ets, :select_count, 2},
    {DynamicSupervisor, :count_children, 1},
    {DynamicSupervisor, :which_children, 1},
    {Supervisor, :count_children, 1},
    {Supervisor, :which_children, 1},
    {:supervisor, :count_children, 1},
    {:supervisor, :which_children, 1},
    {Task.Supervisor, :children, 1},
    {Registry, :count, 1},
    {Registry, :count_match, 3},
    {Registry, :count_match, 4},
    {Registry, :count_select, 2}
  ]

  # A count read whose second argument says which count: a table's size.
  @sized_reads [{{:ets, :info, 2}, :size}]

  # The calls that answer a count their argument at a position holds or
  # is the size of.
  @count_passes %{
    {Enum, :count, 1} => 0,
    {MapSet, :size, 1} => 0,
    {:erlang, :length, 1} => 0,
    {Keyword, :fetch!, 2} => 0,
    {Keyword, :get, 2} => 0,
    {Keyword, :get, 3} => 0,
    {:proplists, :get_value, 2} => 1,
    {:proplists, :get_value, 3} => 1,
    # What the compiler writes for `value.field` where `value` may be no
    # map: the field of its first argument, as an `{:ok, field}`.
    {:elixir_erl_pass, :no_parens_remote, 2} => 0
  }

  # A semaphore's answer: true when a slot was taken.
  @acquire_calls [{Semaphore, :acquire, 2}]

  # The calls that run a fun while it holds a worker or a slot, each
  # with the position of the fun.
  @pool_calls %{
    {:poolboy, :transaction, 2} => 1,
    {:poolboy, :transaction, 3} => 1,
    {NimblePool, :checkout!, 3} => 2,
    {NimblePool, :checkout!, 4} => 2,
    {Semaphore, :call, 3} => 2,
    {:jobs, :run, 2} => 1
  }

  # The calls that start a child of a supervisor at run time: what
  # `dynamic_child` and `task_supervisor_start` are read from.
  @start_calls [
    {DynamicSupervisor, :start_child, 2},
    {Supervisor, :start_child, 2},
    {:supervisor, :start_child, 2}
  ]
  @task_starts [:start_child, :async, :async_nolink]

  @ordering [:is_lt, :is_ge]
  @equality Argus.Instr.equality_tests()

  # The most pairs of a gate and a call a function is asked of: past it
  # the function has no row, which leaves its calls unadmitted.
  @budget 4_000

  # How many registers a count is followed back through.
  @walk 48

  @doc "The reads of a count the extractor knows, for the scenarios that ask each."
  @spec count_reads() :: [mfa()]
  def count_reads, do: @count_reads ++ Enum.map(@sized_reads, &elem(&1, 0))

  @doc "The calls that run a fun under a pool's worker, each with the fun's position."
  @spec pool_calls() :: %{mfa() => non_neg_integer()}
  def pool_calls, do: @pool_calls

  @impl true
  def relations do
    [:admitted_start, :admitted_call, :admitted_start_if, :admitted_call_if, :admits_by_answer]
  end

  @impl true
  @spec extract(Argus.Extractor.module_data()) :: Argus.Facts.raw()
  def extract(%{module: module, functions: functions} = module_data) do
    sites = Enum.group_by(CallSites.for_module(module_data), & &1.func_id)

    functions
    |> Enum.reduce(%{}, fn {:function, name, arity, _entry, instrs}, facts ->
      func = InstrId.func_id(module, name, arity)
      calls = Map.get(sites, func, [])
      {gates, reads} = gates(calls, instrs, module)
      targets = targets(calls, instrs, module)
      pooled = pooled_funs(calls, instrs)

      if gates == [] or length(gates) * (length(targets) + 1) > @budget do
        facts
        |> admitted(func, Enum.map(targets, fn {_idx, target} -> {target, []} end), pooled)
        |> answers(func, instrs, nil, [], reads)
      else
        cfg = SecurityValues.proof_cfg(Helpers.cfg(module_data, name, arity), instrs)
        reached = Enum.map(targets, fn {idx, target} -> {target, controls(cfg, gates, idx)} end)

        facts
        |> admitted(func, reached, pooled)
        |> answers(func, instrs, cfg, gates, reads)
      end
    end)
    |> Map.new(fn {relation, rows} -> {relation, Enum.sort(Enum.uniq(rows))} end)
  end

  # What a control may admit: each start, each call into the program and
  # each fun built, by instruction, with what it runs.
  defp targets(calls, instrs, module) do
    starts = for %{mfa: mfa, idx: idx} <- calls, start?(mfa), do: {idx, :start}
    starts ++ program_calls(calls, module) ++ funs_built(instrs)
  end

  # A row for the starts, and one for each callee, whose every site has
  # a control: `reached` holds each site's target with the controls
  # every path to it passes.
  defp admitted(facts, func, reached, pooled) do
    reached
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(facts, fn
      {:start, sites}, acc ->
        Enum.reduce(every(sites), acc, fn
          {:answered, gate, answer}, acc ->
            add_fact(acc, :admitted_start_if, [func, gate, answer])

          control, acc ->
            add_fact(acc, :admitted_start, [func, control])
        end)

      {callee, sites}, acc ->
        controls =
          case {every(sites), pooled} do
            {[], %{^callee => control}} -> [control]
            {controls, _pooled} -> controls
          end

        Enum.reduce(controls, acc, fn
          {:answered, gate, answer}, acc ->
            add_fact(acc, :admitted_call_if, [func, func_id(callee), gate, answer])

          control, acc ->
            add_fact(acc, :admitted_call, [func, func_id(callee), control])
        end)
    end)
  end

  defp func_id({m, f, a}), do: InstrId.func_id(m, f, a)

  # The controls that admit every one of the sites, each with the
  # controls it is under: one of the function's own when each site has
  # one; else each answer of another function that every site without
  # a control of the function's own is under.
  defp every([]), do: []

  defp every(sites) do
    {own, asked} = Enum.split_with(sites, fn controls -> Enum.any?(controls, &is_binary/1) end)

    case asked do
      [] -> [own |> hd() |> Enum.find(&is_binary/1)]
      [first | rest] -> Enum.filter(first, fn control -> Enum.all?(rest, &(control in &1)) end)
    end
  end

  defp start?({Task.Supervisor, name, _arity}), do: name in @task_starts
  defp start?(mfa), do: mfa in @start_calls

  # The calls of functions that are not the runtime's, by instruction.
  defp program_calls(calls, module) do
    for %{mfa: mfa, idx: idx} = site <- calls, program?(site, module), do: {idx, mfa}
  end

  defp program?(%{mfa: {m, _f, _a} = mfa, remote?: remote?}, module),
    do: not start?(mfa) and (not remote? or m == module or not Runtime.module?(m))

  # The funs the function builds, each at the instruction that builds
  # it, by the function the fun is.
  defp funs_built(instrs) do
    for {{:make_fun3, {_m, _f, _a} = fun, _index, _uniq, _dst, _env}, idx} <-
          Enum.with_index(instrs),
        do: {idx, fun}
  end

  # The controls a call at `idx` is admitted by: those of the gates whose
  # edge every path to the call takes.
  defp controls(nil, _gates, _idx), do: []

  defp controls(cfg, gates, idx) do
    for {at, edge, control} <- gates,
        SecurityValues.edge_covers?(cfg, at, edge, idx),
        uniq: true,
        do: control
  end

  # ── Gates: the branch edges a control admits on ─────────────────────

  # Each as `{branch, edge, control}`: the control is its kind's word,
  # or `{:answered, gate, answer}` for a branch on what a call answered.
  defp gates(calls, instrs, module) do
    program =
      for %{mfa: mfa, idx: idx} = site <- calls, program?(site, module), into: %{}, do: {idx, mfa}

    counts =
      for %{mfa: mfa, idx: idx} <- calls,
          mfa in @count_reads or sized_read?(mfa, instrs, idx),
          into: MapSet.new(),
          do: idx

    passes =
      for %{mfa: mfa, idx: idx} <- calls,
          is_map_key(@count_passes, mfa),
          into: %{},
          do: {idx, mfa}

    acquires =
      for %{mfa: mfa, idx: idx} <- calls, mfa in @acquire_calls, into: MapSet.new(), do: idx

    asks? = map_size(program) > 0 or MapSet.size(acquires) > 0
    counts? = MapSet.size(counts) > 0

    {found(instrs, counts?, asks?, {counts, passes}, acquires, program), {counts, passes}}
  end

  defp found(instrs, counts?, asks?, reads, acquires, program) do
    instrs
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {{:test, op, _fail, [left, right]}, at} when op in @ordering and counts? ->
        count_gate(instrs, at, op, left, right, reads)

      # A function that calls nothing of the program, and asks no
      # semaphore, has no answer to branch on: its tests are not read.
      {{:test, op, _fail, [left, right]}, at} when op in @equality and asks? ->
        acquire_gate(instrs, at, op, left, right, acquires) ++
          answer_gate(instrs, at, op, left, right, program)

      {{:test, :is_tagged_tuple, _fail, [src, _arity, {:atom, tag}]}, at} when asks? ->
        case SecurityValues.identity_at(instrs, at, src) do
          {:call, call} when is_map_key(program, call) ->
            [{at, :branch_pass, answered(program, call, tag)}]

          _other ->
            []
        end

      {{:select_val, src, _default, {:list, arms}}, at} when asks? ->
        acquire_select(instrs, at, src, arms, acquires) ++
          answer_select(instrs, at, src, arms, program)

      _other ->
        []
    end)
  end

  defp sized_read?(mfa, instrs, idx) do
    case List.keyfind(@sized_reads, mfa, 0) do
      {_mfa, item} -> Resolve.resolve_register(instrs, idx, {:x, 1}) == {:ok, item}
      nil -> false
    end
  end

  # The edge of an ordering test on which the count is below the other
  # operand: `is_lt [a, b]` passes when a < b, `is_ge [a, b]` when
  # a >= b. A test of two counts, or of none, admits nothing.
  defp count_gate(instrs, at, op, left, right, reads) do
    case {counted?(instrs, at, left, reads), counted?(instrs, at, right, reads)} do
      {true, false} ->
        bounded_by(instrs, at, right, if(op == :is_lt, do: :branch_pass, else: :branch_fail))

      {false, true} ->
        bounded_by(instrs, at, left, if(op == :is_lt, do: :branch_fail, else: :branch_pass))

      _both_or_neither ->
        []
    end
  end

  # A bound that is a literal and no number refuses nothing: every
  # number is below an atom.
  defp bounded_by(instrs, at, bound, edge) do
    case SecurityValues.identity_at(instrs, at, bound) do
      {:literal, value} when not is_number(value) -> []
      _number_or_unread -> [{at, edge, "count"}]
    end
  end

  # Whether the operand is made of a count on every path that reaches
  # the test: each write that reaches it is a count read, a copy, a
  # field or an element of one, a BIF over one (`length(children)`,
  # `count + 1`), or a call that hands one on (`@count_passes`).
  # Followed by reaching definitions and not by one agreed identity: a
  # field read with a dot (`counts.active`) reaches its test from the
  # map's own read and from the call the compiler writes for a value
  # that is no map.
  defp counted?(instrs, at, operand, reads) do
    case Instr.slot(operand) do
      nil -> false
      reg -> count_made?(instrs, at, reg, reads, %{})
    end
  end

  defp count_made?(instrs, idx, reg, reads, seen) do
    if is_map_key(seen, {idx, reg}) or map_size(seen) > @walk do
      false
    else
      seen = Map.put(seen, {idx, reg}, true)
      sources = Reaching.sources(instrs, idx, reg)

      sources != [] and
        Enum.all?(sources, fn
          {:param, _pos} -> false
          at -> count_written?(instrs, at, reg, reads, seen)
        end)
    end
  end

  defp count_written?(instrs, at, reg, {counts, passes} = reads, seen) do
    instr = Reaching.at(instrs, at)
    from = fn operand -> count_from?(instrs, at, operand, reads, seen) end

    case {Instr.copy_source(instr, reg), instr} do
      {{kind, _n} = source, _instr} when kind in [:x, :y] ->
        from.(source)

      {nil, {:get_tuple_element, src, _index, _dst}} ->
        from.(src)

      {nil, {:get_map_elements, _fail, src, _pairs}} ->
        from.(src)

      {nil, {:bif, _name, _fail, args, _dst}} ->
        Enum.any?(args, from)

      {nil, {:gc_bif, _name, _fail, _live, args, _dst}} ->
        Enum.any?(args, from)

      {nil, _call} when is_map_key(passes, at) ->
        from.({:x, Map.fetch!(@count_passes, passes[at])})

      {nil, _other} ->
        reg == {:x, 0} and MapSet.member?(counts, at)

      _literal ->
        false
    end
  end

  defp count_from?(instrs, at, operand, reads, seen) do
    case Instr.slot(operand) do
      nil -> false
      reg -> count_made?(instrs, at, reg, reads, seen)
    end
  end

  # A semaphore's answer compared with a boolean: the edge on which it
  # is true.
  defp acquire_gate(instrs, at, op, left, right, acquires) do
    left_id = SecurityValues.identity_at(instrs, at, left)
    right_id = SecurityValues.identity_at(instrs, at, right)

    cond do
      acquired?(left_id, acquires) and boolean(right_id) != nil ->
        [{at, true_edge(op, boolean(right_id)), "acquire"}]

      acquired?(right_id, acquires) and boolean(left_id) != nil ->
        [{at, true_edge(op, boolean(left_id)), "acquire"}]

      true ->
        []
    end
  end

  # `if acquired` and `case acquired` select on the answer: its `true`
  # arm, or the default of a select whose every arm is false or nil.
  defp acquire_select(instrs, at, src, arms, acquires) do
    if acquired?(SecurityValues.identity_at(instrs, at, src), acquires) do
      atoms = arm_atoms(arms)
      trues = for true <- atoms, do: {at, {:select_arm, Terms.spell(true)}, "acquire"}
      trues ++ if(falsy_arms?(atoms, arms), do: [{at, :select_fail, "acquire"}], else: [])
    else
      []
    end
  end

  defp acquired?({:call, at}, acquires), do: MapSet.member?(acquires, at)
  defp acquired?(_identity, _acquires), do: false

  defp boolean({:literal, value}) when is_boolean(value), do: value
  defp boolean(_identity), do: nil

  defp true_edge(op, literal) do
    equal? = op in [:is_eq_exact, :is_eq]
    if equal? == literal, do: :branch_pass, else: :branch_fail
  end

  # The atoms a select's arms compare with, and whether those are all
  # its arms and each `false` or `nil`: an `if`, whose default any other
  # answer takes.
  defp arm_atoms(arms), do: for([{:atom, atom} | _label] <- Enum.chunk_every(arms, 2), do: atom)

  defp falsy_arms?(atoms, arms),
    do:
      atoms != [] and length(atoms) * 2 == length(arms) and
        Enum.all?(atoms, &(&1 in [false, nil]))

  # ── What a call of the program's answered ───────────────────────────

  defp answered(program, call, answer) when is_atom(answer),
    do: answered(program, call, Terms.spell(answer))

  defp answered(program, call, answer) when is_binary(answer),
    do: {:answered, func_id(Map.fetch!(program, call)), answer}

  # A call's answer compared with a term: the edge on which they are
  # equal says the answer (an atom, or a tuple by its tag), and the
  # other that the answer is any but that term (`not` and the term: a
  # `case` whose refusing clause the compiler tests for, leaving the
  # admitting one to what remains).
  defp answer_gate(instrs, at, op, left, right, program) do
    {equal, unequal} =
      if op in [:is_eq_exact, :is_eq],
        do: {:branch_pass, :branch_fail},
        else: {:branch_fail, :branch_pass}

    left_id = SecurityValues.identity_at(instrs, at, left)
    right_id = SecurityValues.identity_at(instrs, at, right)

    case {left_id, right_id} do
      {{:call, call}, {:literal, term}} when is_map_key(program, call) ->
        answer_edges(at, equal, unequal, program, call, term)

      {{:literal, term}, {:call, call}} when is_map_key(program, call) ->
        answer_edges(at, equal, unequal, program, call, term)

      # The tag read out of the answer and compared: what the compiler
      # writes where it knows the answer is a tuple.
      {{:field, {:call, call}, :tuple, 0}, {:literal, tag}}
      when is_map_key(program, call) and is_atom(tag) ->
        [{at, equal, answered(program, call, tag)}]

      {{:literal, tag}, {:field, {:call, call}, :tuple, 0}}
      when is_map_key(program, call) and is_atom(tag) ->
        [{at, equal, answered(program, call, tag)}]

      _other ->
        []
    end
  end

  defp answer_edges(at, equal, unequal, program, call, term) do
    said =
      case term do
        atom when is_atom(atom) ->
          [{at, equal, answered(program, call, atom)}]

        tuple when is_tuple(tuple) and tuple_size(tuple) > 0 ->
          tagged(at, equal, program, call, tuple)

        _other ->
          []
      end

    [{at, unequal, answered(program, call, "not " <> Terms.spell(term))} | said]
  end

  defp tagged(at, edge, program, call, tuple) do
    case elem(tuple, 0) do
      tag when is_atom(tag) -> [{at, edge, answered(program, call, tag)}]
      _other -> []
    end
  end

  # A call's answer selected on: each atom's arm; the default, which no
  # arm's atom takes; and, for an `if`, the default as any answer but
  # `false` and `nil` (`truthy`).
  defp answer_select(instrs, at, src, arms, program) do
    case SecurityValues.identity_at(instrs, at, src) do
      {:call, call} when is_map_key(program, call) ->
        atoms = arm_atoms(arms)

        by_arm =
          for atom <- atoms,
              do: {at, {:select_arm, Terms.spell(atom)}, answered(program, call, atom)}

        refused =
          for atom <- atoms,
              length(atoms) * 2 == length(arms),
              do: {at, :select_fail, answered(program, call, "not " <> Terms.spell(atom))}

        by_arm ++
          refused ++
          if(falsy_arms?(atoms, arms),
            do: [{at, :select_fail, answered(program, call, "truthy")}],
            else: []
          )

      # The answer's tag selected on.
      {:field, {:call, call}, :tuple, 0} when is_map_key(program, call) ->
        for atom <- arm_atoms(arms),
            do: {at, {:select_arm, Terms.spell(atom)}, answered(program, call, atom)}

      _other ->
        []
    end
  end

  # ── What the function answers only where a control admits ───────────

  # Each answer every place that makes it is admitted by a control of
  # the function's own, when every return's answer is read: an answer
  # the function may also hand back from a call, a parameter or a join
  # the walk cannot read is no evidence of anything. And, where the
  # places no control admits all make one term the walk reads whole,
  # every answer but that term (`not` and the term).
  defp answers(facts, func, instrs, cfg, gates, reads) do
    own = Enum.filter(gates, fn {_at, _edge, control} -> is_binary(control) end)
    returns = for {:return, idx} <- Enum.with_index(instrs), do: idx
    made = Enum.map(returns, &answer_sites(instrs, &1, {:x, 0}, reads, %{}))

    if returns == [] or :unread in made or Enum.any?(instrs, &Instr.tail_call?/1) do
      facts
    else
      sites =
        for {at, answer, whole, control} <- made |> List.flatten() |> Enum.uniq() do
          control =
            if control == :by_edge,
              do: Enum.find(controls(cfg, own, at), &is_binary/1),
              else: control

          {answer, whole, control}
        end

      by_answer = Enum.group_by(sites, &elem(&1, 0), &elem(&1, 2))
      truthy = for {answer, _whole, control} <- sites, answer not in ["false", "nil"], do: control
      {admitting, refusing} = Enum.split_with(sites, &elem(&1, 2))

      but_one =
        case Enum.uniq(Enum.map(refusing, &elem(&1, 1))) do
          [whole] when is_binary(whole) -> [{"not " <> whole, Enum.map(admitting, &elem(&1, 2))}]
          _none_or_several_or_unread -> []
        end

      Enum.reduce([{"truthy", truthy} | Map.to_list(by_answer)] ++ but_one, facts, fn
        {answer, controls}, acc ->
          if controls != [] and Enum.all?(controls),
            do: add_fact(acc, :admits_by_answer, [func, answer, hd(controls)]),
            else: acc
      end)
    end
  end

  # The places that make the value in `reg` at `idx`, each with the
  # answer it makes (an atom, or the tag of a tuple), the whole term
  # where it is a literal, and the control it is under: `:by_edge`, to
  # be asked of the gates, or the control a comparison that is itself
  # the answer applies (`def admit?, do: count() < @limit`: `true` under
  # the count, `false` not). `:unread` when any of them is something
  # else.
  defp answer_sites(instrs, idx, reg, reads, seen) do
    if is_map_key(seen, {idx, reg}) or map_size(seen) > @walk do
      :unread
    else
      seen = Map.put(seen, {idx, reg}, true)

      instrs
      |> Reaching.sources(idx, reg)
      |> Enum.reduce_while([], fn
        {:param, _pos}, _acc ->
          {:halt, :unread}

        at, acc ->
          case answer_made(instrs, at, reg, reads, seen) do
            :unread -> {:halt, :unread}
            sites -> {:cont, sites ++ acc}
          end
      end)
    end
  end

  # Each comparison as the test it is, and whether its operands swap:
  # `a > b` is `b < a`.
  @comparisons %{
    :< => {:is_lt, false},
    :>= => {:is_ge, false},
    :> => {:is_lt, true},
    :"=<" => {:is_ge, true}
  }

  defp answer_made(instrs, at, reg, reads, seen) do
    instr = Reaching.at(instrs, at)

    case {Instr.copy_source(instr, reg), instr} do
      {{kind, _n} = source, _instr} when kind in [:x, :y] ->
        answer_sites(instrs, at, source, reads, seen)

      {{:atom, atom}, _instr} ->
        [{at, Terms.spell(atom), Terms.spell(atom), :by_edge}]

      {{:literal, tuple}, _instr} when is_tuple(tuple) and tuple_size(tuple) > 0 ->
        if is_atom(elem(tuple, 0)),
          do: [{at, Terms.spell(elem(tuple, 0)), Terms.spell(tuple), :by_edge}],
          else: :unread

      {nil, {:put_tuple2, _dst, {:list, [{:atom, tag} | _rest]}}} ->
        [{at, Terms.spell(tag), nil, :by_edge}]

      # A comparison's own answer: true on the side its test would pass.
      {nil, {:bif, op, _fail, [left, right], _dst}} when is_map_key(@comparisons, op) ->
        {test, swapped?} = Map.fetch!(@comparisons, op)
        {left, right} = if swapped?, do: {right, left}, else: {left, right}

        case count_gate(instrs, at, test, left, right, reads) do
          [{^at, :branch_pass, control}] ->
            [{at, "true", "true", control}, {at, "false", "false", nil}]

          _above_or_no_count ->
            :unread
        end

      _other ->
        :unread
    end
  end

  # ── Funs run under a pool's worker ──────────────────────────────────

  # The funs the function builds and hands to a pool call, and to
  # nothing else: no other call is handed the fun, and the function
  # does not call it itself.
  defp pooled_funs(calls, instrs) do
    if Enum.any?(calls, &is_map_key(@pool_calls, &1.mfa)) do
      handed =
        for %{mfa: mfa, idx: idx} <- calls,
            pos <- 0..(elem(mfa, 2) - 1)//1,
            {:closure, fun} <- [Resolve.fun_origin(instrs, idx, {:x, pos})],
            do: {fun, Map.get(@pool_calls, mfa) == pos}

      # A fun the function calls itself: through the fun's value, or by
      # the call of the lifted function the compiler writes for a fun
      # it knows.
      called =
        for(
          {instr, idx} <- Enum.with_index(instrs),
          reg <- called_fun(instr),
          {:closure, fun} <- [Resolve.fun_origin(instrs, idx, reg)],
          do: fun
        ) ++ Enum.map(calls, & &1.mfa)

      called = MapSet.new(called)

      handed
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.filter(fn {fun, pooled} ->
        Enum.all?(pooled) and not MapSet.member?(called, fun)
      end)
      |> Map.new(fn {fun, _pooled} -> {fun, "pool"} end)
    else
      %{}
    end
  end

  # The register a call of a fun reads the fun from.
  defp called_fun({:call_fun, arity}), do: [{:x, arity}]
  defp called_fun({:call_fun2, _tag, _arity, fun}), do: [fun]
  defp called_fun(_instr), do: []
end
