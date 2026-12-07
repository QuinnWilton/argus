defmodule Argus.Extractors.GenStatem.CallClauses do
  @moduledoc false

  # `{:call, from}` clauses that return without answering the caller.
  #
  # A gen_statem answers a call with a `{:reply, from, value}` action, by
  # postponing the event, or by keeping `from` in its data to reply later.
  # A clause that does none of those and returns `:keep_state_and_data` (or
  # a state tuple without actions) leaves the caller blocked — for the
  # default `:infinity` of `:gen_statem.call/2`, forever. Finch's HTTP/2
  # pool did exactly that for a cancel while disconnected (sneako/finch#213).
  #
  # ## Reading the bytecode
  #
  # The event type is `{x, 0}`; a call clause's head tests
  # `is_tagged_tuple {x,0} 2 :call`. From the success edge of that test the
  # walk follows every path to a return, path-sensitively: it carries
  # whether the path has replied (a `:reply` action built, `:postpone`
  # named, `:gen_statem.reply/2` called) and whether `from` — read with
  # `get_tuple_element {x,0} 1` — has been handed to anything else (put
  # into a map, tuple, list or record, captured by a fun, passed to a
  # call), which counts as kept. A test on `{x,0}` other than the call
  # tag, while it still holds the event type, is another event type's
  # clause and ends the path. A return of the bare atom `:keep_state_and_data`, or
  # of a `{:keep_state, data}` / `{:next_state, state, data}` /
  # `{:repeat_state, data}` tuple with no actions element, on a path that
  # neither replied nor kept `from`, is an unreplied call.
  #
  # The site reported is the last pattern test the path passed on its way
  # in, not the return: the compiler shares one `:keep_state_and_data`
  # return block between clauses, and its line is whatever preceded it.
  # The Line chunk cannot name the clause either — pattern tests carry the
  # previous clause's line — so the literal that test compares against
  # (`:cancel` in `{:cancel, _ref}`) rides along, for a consumer with the
  # source to find the clause head by.
  #
  # A test that fails before the clause's body begins (its first call,
  # allocation or term built: a head calls and builds nothing) sends the
  # path on to a later clause, which keeps of the tests passed only those
  # every way into it passes (the passed edge dominates it): two clauses
  # sharing `{:call, from}, {:get, k}` and parting on the data keep the
  # `:get` test, and a catch-all keeps none. A path that keeps no test, and
  # passes none of its own after that, reaches a clause taking the call by
  # `_`, such as a state's last
  # `state(_type, _event, _data)`. A line marker that clause's body passes
  # places it (a log call's, Supavisor's `handle_event(type, content, state,
  # data)`), and is its site; a body that calls nothing has none, and the
  # bytecode cannot place it: its tag is `"_"`, and its site the first such
  # return.

  alias Argus.Cfg.{Block, Function}
  alias Argus.Instr
  import Argus.Instr, only: [slot: 1]

  @x0 {:x, 0}
  # The returns that carry new data, by the size of the tuple that
  # carries it and no actions (`statem_return`).
  @stateful_tags for [tag, _form, data] <-
                       Argus.Tables.rows(Argus.Rules.Clientlib.StatemTables)["statem_return"],
                     data >= 0,
                     into: %{},
                     do: {String.to_atom(tag), data}
  @body_ops [
    :allocate,
    :allocate_heap,
    :allocate_zero,
    :allocate_heap_zero,
    :test_heap,
    :put_tuple2,
    :put_list,
    :put_map_assoc,
    :put_map_exact
  ]

  @doc """
  Each clause that leaves a call unanswered: the instruction index of its
  last pattern test and the literal that test compares against, `""`
  when it has none; or, for a clause that tests nothing of the call, the
  first return reached that way, tagged `"_"`.
  """
  @spec analyse(Function.t() | nil, [tuple()]) :: [{non_neg_integer(), String.t()}]
  def analyse(nil, _instrs), do: []

  def analyse(%Function{} = fun, instrs) do
    tuple = List.to_tuple(instrs)

    fun.blocks
    |> Map.values()
    |> Enum.flat_map(&call_heads(&1, tuple))
    |> Enum.uniq()
    |> Enum.flat_map(fn {block_id, from} ->
      walk(
        block_id,
        %{
          replied: false,
          kept: false,
          from: from,
          event: [@x0],
          x0: nil,
          head: nil,
          tag: "",
          passed: [],
          body: false,
          line: nil
        },
        fun,
        tuple,
        %{},
        []
      )
      |> elem(1)
    end)
    |> Enum.uniq()
    |> Enum.sort()
    |> one_untested()
  end

  # Every untested clause is placed at its function, so one row says it.
  defp one_untested(found) do
    {untested, tested} = Enum.split_with(found, &match?({_idx, "_"}, &1))
    tested ++ Enum.take(untested, 1)
  end

  # The block that dispatches on the event type, and where the call arm
  # continues. Two shapes: a clause head testing `is_tagged_tuple {x,0}
  # 2 :call` directly (its pass edge), and the compiler's usual dispatch —
  # `get_tuple_element {x,0} 0` into a register, then `select_val` on it
  # (the `:call` arm) or `is_eq_exact` against `:call` (the pass edge).
  # `from` is `get_tuple_element {x,0} 1`, usually read in that same
  # dispatch block, so the registers it landed in seed the path.
  defp call_heads(%Block{range: {first, last}, succs: succs}, instrs) do
    body = for idx <- first..last, do: elem(instrs, idx)
    tags = for {:get_tuple_element, src, 0, dst} <- body, slot(src) == @x0, do: slot(dst)
    from = for {:get_tuple_element, src, 1, dst} <- body, slot(src) == @x0, do: slot(dst)

    for to <- call_arm_targets(elem(instrs, last), tags, succs), do: {to, from}
  end

  defp call_arm_targets({:test, :is_tagged_tuple, _f, _args} = instr, _tags, succs) do
    if call_head?(instr), do: for({to, :branch_pass} <- succs, do: to), else: []
  end

  defp call_arm_targets({:test, :is_eq_exact, _f, [a, b]}, tags, succs) do
    if compares_tag_to_call?(a, b, tags), do: for({to, :branch_pass} <- succs, do: to), else: []
  end

  defp call_arm_targets({:select_val, src, _f, _list}, tags, succs) do
    if slot(src) in tags, do: for({to, {:select_arm, ":call"}} <- succs, do: to), else: []
  end

  defp call_arm_targets(_instr, _tags, _succs), do: []

  defp compares_tag_to_call?(a, b, tags),
    do:
      (slot(a) in tags and literal_atom(b) == :call) or
        (slot(b) in tags and literal_atom(a) == :call)

  # Depth-first over blocks with the path state; a block is revisited only
  # with a state it has not been entered with (the state is finite, so the
  # walk is).
  defp walk(block_id, path, fun, instrs, seen, found) do
    # The alias sets are part of the state: a block re-entered with
    # `from` in a different register is a different path, and pruning it
    # would lose a later "kept" observation.
    key =
      {block_id, path.replied, path.kept, path.body, Enum.sort(path.from), Enum.sort(path.event)}

    if Map.has_key?(seen, key) do
      {seen, found}
    else
      seen = Map.put(seen, key, true)
      %Block{range: {first, last}} = block = Map.fetch!(fun.blocks, block_id)

      {path, found, stop?} =
        Enum.reduce_while(first..last, {path, found, false}, fn idx, {p, f, _} ->
          instr = elem(instrs, idx)

          case step(instr, idx, %{p | body: p.body or body?(instr)}) do
            {:continue, p} -> {:cont, {p, f, false}}
            {:unreplied, p} -> {:cont, {p, [unreplied(p, idx) | f], false}}
            :stop -> {:halt, {p, f, true}}
          end
        end)

      if stop? do
        {seen, found}
      else
        Enum.reduce(block.succs, {seen, found}, fn {to, kind}, {s, f} ->
          if follow?(elem(instrs, last), kind, path.event),
            do:
              walk(to, entered(path, kind, last, elem(instrs, last), to, fun), fun, instrs, s, f),
            else: {s, f}
        end)
      end
    end
  end

  defp unreplied(%{head: nil, line: nil}, idx), do: {idx, "_"}
  defp unreplied(%{head: nil, line: line}, _idx), do: {line, ""}
  defp unreplied(path, _idx), do: {path.head, path.tag}

  defp body?(instr),
    do: Instr.call?(instr) or (is_tuple(instr) and elem(instr, 0) in @body_ops)

  # A pass edge or a select arm is a pattern test this clause passed; the
  # last one before the return is the clause's head, and the literal it
  # compares against names the clause. A fail edge before the body is a
  # later clause's way in.
  defp entered(path, :branch_pass, idx, instr, to, _fun),
    do: passed(path, to, idx, test_literal(instr) || path.tag)

  defp entered(path, {:select_arm, lit}, idx, _instr, to, _fun), do: passed(path, to, idx, lit)

  defp entered(%{body: false} = path, kind, _idx, _instr, to, fun)
       when kind in [:branch_fail, :select_fail] do
    kept = Enum.filter(path.passed, fn {at, _idx, _tag} -> Function.dominates?(fun, at, to) end)

    case kept do
      [{_at, idx, tag} | _] -> %{path | head: idx, tag: tag, passed: kept, line: nil}
      [] -> %{path | head: nil, tag: "", passed: [], line: nil}
    end
  end

  defp entered(path, _kind, _idx, _instr, _to, _fun), do: path

  defp passed(path, to, idx, tag),
    do: %{path | head: idx, tag: tag, passed: [{to, idx, tag} | path.passed]}

  defp test_literal({:test, :is_tagged_tuple, _f, [_src, _arity, {:atom, a}]}), do: inspect(a)

  defp test_literal({:test, :is_eq_exact, _f, [a, b]}) do
    case literal_atom(a) || literal_atom(b) do
      nil -> nil
      atom -> inspect(atom)
    end
  end

  defp test_literal(_instr), do: nil

  # ── One instruction along a path ────────────────────────────────────

  defp step({call, _arity, _}, _idx, _path) when call in [:call_only, :call_ext_only], do: :stop
  defp step({call, _, _, _}, _idx, _path) when call in [:call_last, :call_ext_last], do: :stop
  defp step({:apply_last, _, _}, _idx, _path), do: :stop
  defp step({:func_info, _, _, _}, _idx, _path), do: :stop

  defp step(:return, _idx, path) do
    if not path.replied and not path.kept and unreplied_return?(path),
      do: {:unreplied, path},
      else: {:continue, path}
  end

  # What the instruction says of the call, then where `from`, the event
  # and a bare state value are after it.
  defp step(instr, idx, path) do
    path = %{
      path
      | replied: path.replied or replies?(instr),
        kept: path.kept or hands_off?(instr, path),
        line: line(instr, idx, path)
    }

    {:continue, carried(instr, path)}
  end

  # A `:reply` action built, `:postpone` named, `:gen_statem.reply/2`
  # called.
  defp replies?({:move, src, _dst}), do: literal_atom(src) == :postpone

  defp replies?({:call_ext, _arity, {:extfunc, mod, :reply, 2}}),
    do: mod in [:gen_statem, GenStateMachine]

  defp replies?({:put_tuple2, _dst, {:list, [head | _rest]}}), do: literal_atom(head) == :reply
  defp replies?({:put_list, head, _tail, _dst}), do: literal_atom(head) == :postpone
  defp replies?(_instr), do: false

  # The instructions that read a register and hand its value nowhere: a
  # copy, which `carried/2` follows, a test, and what takes a term apart
  # or computes from it in a guard.
  @readers [
    :move,
    :fmove,
    :swap,
    :trim,
    :test,
    :select_val,
    :select_tuple_arity,
    :get_tuple_element,
    :get_hd,
    :get_tl,
    :get_list,
    :bif,
    :gc_bif
  ]

  # `from` handed to anything else is kept: put into a tuple, a list, a
  # map or a record (`Data#data{from = From}` is an `update_record`),
  # captured by a fun (a reply sent from a spawned process), passed to a
  # call or to a fun that is called. Whatever reads a register that
  # holds it and is none of `@readers` hands it on, so an instruction of
  # a later compiler is read as keeping, and a clause is reported only
  # where `from` is seen to go nowhere. An instruction `Argus.Instr`
  # cannot read may have taken it too.
  defp hands_off?(instr, path) do
    cond do
      path.from == [] -> false
      not Instr.known?(instr) -> true
      is_tuple(instr) and elem(instr, 0) in @readers -> false
      true -> Enum.any?(Instr.uses(instr), &(&1 in path.from))
    end
  end

  # A clause's own line, for a clause no pattern test names.
  defp line({:line, _}, idx, %{head: nil}), do: idx
  defp line(_instr, _idx, path), do: path.line

  # `from` is element 1 of the event, read from {x,0} or from a register
  # the event was saved to (a clause with a multi-line body keeps it in
  # a y register and reads `from` from there). Both are followed through
  # every copy (`Argus.Instr.carry/2`: a move, a swap, a trimmed frame)
  # and lost where their register is written or a call destroys it.
  defp carried(instr, path) do
    from = Instr.carry(instr, path.from)

    from =
      case instr do
        {:get_tuple_element, src, 1, dst} ->
          if slot(src) in path.event, do: Enum.uniq([slot(dst) | from]), else: from

        _other ->
          from
      end

    %{path | from: from, event: Instr.carry(instr, path.event), x0: x0(instr, path)}
  end

  # What {x,0} holds for a return: a bare state value once one is put
  # there, until {x,0} is written again.
  defp x0({:move, src, dst}, path) do
    cond do
      slot(dst) != @x0 -> path.x0
      literal_atom(src) == :keep_state_and_data -> :bare
      true -> nil
    end
  end

  # A state tuple of exactly the arity that carries no actions.
  defp x0({:put_tuple2, dst, {:list, [head | rest]}}, path) do
    cond do
      slot(dst) != @x0 -> path.x0
      Map.get(@stateful_tags, literal_atom(head)) == length(rest) + 1 -> :bare
      true -> nil
    end
  end

  defp x0(instr, path), do: if(Instr.clobbers?(instr, @x0), do: nil, else: path.x0)

  defp unreplied_return?(path), do: path.x0 == :bare

  # ── Edges ────────────────────────────────────────────────────────────

  # The call tag test is passed; any other test on the event type belongs
  # to another clause and is not followed on its success edge. The event
  # type is {x,0} until the clause's body writes it: a test on what a
  # call answered there is the body's own, and both its edges are.
  defp follow?(instr, :branch_pass, event), do: not event_test?(instr, event) or call_head?(instr)
  defp follow?(instr, :branch_fail, _event), do: not call_head?(instr)

  defp follow?({op, src, _, _}, {:select_arm, _}, event)
       when op in [:select_val, :select_tuple_arity],
       do: slot(src) != @x0 or @x0 not in event

  defp follow?(_instr, _kind, _event), do: true

  defp call_head?({:test, :is_tagged_tuple, _f, [src, 2, {:atom, :call}]}), do: slot(src) == @x0
  defp call_head?(_), do: false

  defp event_test?(instr, event), do: @x0 in event and x0_test?(instr)

  defp x0_test?({:test, _op, _f, args}), do: @x0 in Enum.map(args, &slot/1)
  defp x0_test?({:test, _op, _f, src, _fields}), do: slot(src) == @x0
  defp x0_test?(_), do: false

  # ── Registers and literals ──────────────────────────────────────────

  defp literal_atom({:atom, a}), do: a
  defp literal_atom(_), do: nil
end
