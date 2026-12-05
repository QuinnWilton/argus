defmodule Argus.Extractors.Reply do
  @moduledoc false

  # OTP callback returns and whether a deferred reply keeps `from`.
  #
  # A `handle_call/3` returning `{:noreply, state}` must retain or use its
  # `from` argument so someone can reply later. This extractor records a dropped
  # `from` when a path returns that tuple without referencing the argument.
  # Checks are per return construction and per path, so a correct clause or
  # branch cannot hide a broken sibling. References after tuple construction
  # count too.
  #
  # Return tuples come from `Argus.Extractor.Shapes`, which follows copies and
  # control-flow joins. The `from` check walks the paths on which no register
  # holding `from` is used, implicit reads by calls and sends included. A copy
  # of `from` (the move to the stack before a call) is no use of it, so a
  # branch that keeps `from` does not vouch for a sibling that returns without
  # it, and an overwrite of one register holding it leaves the others. Tail
  # calls have no visible tuple shape.
  #
  # ## Emitted facts
  #
  # - `callback_return(id, func, callback, tag)` — a literal return tag
  # - `callback_return_opaque(id, func, callback)` — a return whose value
  #   the callback did not build with a literal tag: a parameter, a term
  #   read from the state, a fun's answer
  # - `callback_stop_reason(id, func, reason)` — a literal atom or
  #   `{:shutdown, term}` reason in a `{:stop, reason, ...}` return
  # - `callback_timeout(id, func, callback, timeout_ms)` — an integer timeout in
  #   an `:ok`, `:noreply`, or `:reply` return
  # - `callback_drops_from(id, func)` — a returned `:noreply` tuple reached on a
  #   path that never references `from`

  @behaviour Argus.Extractor

  alias Argus.Cfg
  alias Argus.Cfg.Walk
  alias Argus.Extractor.Dispatch
  alias Argus.Extractor.Terms
  alias Argus.Instr
  alias Argus.InstrId

  import Argus.Extractor.Helpers, only: [cfg: 3]
  import Argus.Extractor.Facts, only: [add_fact: 3, is_int64: 1]
  import Argus.Extractor.Shapes, only: [opaque_returns: 1, return_shapes: 1]

  # Callbacks whose return shape is a contract worth recording. Bounded on
  # purpose: return tags are only meaningful where a behaviour ascribes
  # meaning to them, and emitting one per function in the program would be
  # a large relation that no rule could interpret.
  @callbacks Map.new(Argus.CallbackTable.callbacks(:reply), fn {{name, _arity} = callback, _state} ->
               {callback, Atom.to_string(name)}
             end)

  # `from` is handle_call/3's second argument, so it arrives in {x, 1}.
  @from_register {:x, 1}

  @impl true
  def relations,
    do: [
      :callback_drops_from,
      :callback_return,
      :callback_return_opaque,
      :callback_stop_reason,
      :callback_timeout
    ]

  @impl true
  def candidate?(key), do: is_map_key(@callbacks, key)

  @impl true
  def extract(%{module: mod, functions: functions} = module_data) do
    Enum.reduce(functions, %{}, fn {:function, name, arity, _entry, instrs}, acc ->
      case Map.fetch(@callbacks, {name, arity}) do
        {:ok, callback} ->
          func_id = InstrId.func_id(mod, name, arity)
          shapes = return_shapes(instrs)

          acc
          |> emit_returns(func_id, callback, shapes)
          |> emit_opaque_returns(func_id, callback, instrs)
          |> emit_dropped_from(func_id, callback, instrs, cfg(module_data, name, arity), shapes)

        :error ->
          acc
      end
    end)
  end

  defp emit_returns(facts, func_id, callback, shapes) do
    Enum.reduce(shapes, facts, fn
      {idx, [{:atom, tag} | rest]}, acc ->
        id = InstrId.mint(func_id, idx)

        acc
        |> add_fact(:callback_return, [id, func_id, callback, inspect(tag)])
        |> emit_stop_reason(id, func_id, tag, rest)
        |> emit_timeout(id, func_id, callback, tag, rest)

      _other, acc ->
        acc
    end)
  end

  # A return no `callback_return` row can speak for: what comes back is
  # not a tuple the callback built with a literal tag.
  defp emit_opaque_returns(facts, func_id, callback, instrs) do
    Enum.reduce(opaque_returns(instrs), facts, fn idx, acc ->
      add_fact(acc, :callback_return_opaque, [InstrId.mint(func_id, idx), func_id, callback])
    end)
  end

  # {:stop, reason, state} and {:stop, reason, reply, state}: the reason
  # is the second element either way. Only a literal reason is recorded —
  # a computed one says nothing about whether the stop is normal.
  defp emit_stop_reason(facts, id, func_id, :stop, [reason | _rest]) do
    case stop_reason(reason) do
      nil -> facts
      reason -> add_fact(facts, :callback_stop_reason, [id, func_id, reason])
    end
  end

  defp emit_stop_reason(facts, _id, _func_id, _tag, _rest), do: facts

  defp stop_reason({:atom, reason}), do: inspect(reason)
  defp stop_reason({:literal, {:shutdown, _term}}), do: ":shutdown"
  defp stop_reason(_element), do: nil

  # A trailing integer is a timeout: `{:ok, state, ms}` and
  # `{:noreply, state, ms}` carry it third, `{:reply, reply, state, ms}`
  # fourth. `:hibernate` and `{:continue, _}` sit in the same slot and
  # are not integers.
  defp emit_timeout(facts, id, func_id, callback, tag, [_state, {:integer, ms}])
       when tag in [:ok, :noreply] and is_int64(ms) do
    add_fact(facts, :callback_timeout, [id, func_id, callback, to_string(ms)])
  end

  defp emit_timeout(facts, id, func_id, callback, :reply, [_reply, _state, {:integer, ms}])
       when is_int64(ms) do
    add_fact(facts, :callback_timeout, [id, func_id, callback, to_string(ms)])
  end

  defp emit_timeout(facts, _id, _func_id, _callback, _tag, _rest), do: facts

  # A `{:noreply, ...}` built and returned on a path that never uses
  # `from`: from the entry to the construction, and from there to the
  # return of that tuple.
  #
  # `from` is followed through the registers that hold it. A copy is no
  # use: the compiler moves `from` to the stack before the clause's
  # first call whenever a later branch needs it, and a walk that took
  # that move for a use let a branch that keeps `from` vouch for a
  # sibling that returns without it. Any other instruction that reads
  # a register holding `from` uses it (a call or a send that takes it,
  # a term built of it, a test of it), and ends the path. A path on
  # which every copy was overwritten unread goes on with none, and can
  # no longer use it.
  defp emit_dropped_from(facts, func_id, "handle_call", instrs, %Cfg.Function{} = fun, shapes) do
    # A map and not a set, which dialyzer cannot see into.
    built = for {idx, [{:atom, :noreply} | _]} <- shapes, into: %{}, do: {idx, true}

    if built == %{} do
      facts
    else
      code = List.to_tuple(instrs)
      arrivals = unused_arrivals(fun, code, built)

      built
      |> Map.keys()
      |> Enum.sort()
      |> Enum.filter(fn idx ->
        Enum.any?(Map.get(arrivals, idx, []), &returned_unused?(fun, code, idx, &1))
      end)
      |> Enum.reduce(facts, fn idx, acc ->
        add_fact(acc, :callback_drops_from, [InstrId.mint(func_id, idx), func_id])
      end)
    end
  end

  defp emit_dropped_from(facts, _func_id, _callback, _instrs, _fun, _shapes), do: facts

  # For each construction in `built`, the sets of registers holding
  # `from` with which a path from the entry reaches it unused.
  defp unused_arrivals(fun, code, built) do
    start = {Dispatch.entry_index(Tuple.to_list(code)), [@from_register]}
    arrive([start], fun, code, built, %{}, %{})
  end

  defp arrive([], _fun, _code, _built, _seen, arrivals), do: arrivals

  defp arrive([{idx, holding} = point | rest], fun, code, built, seen, arrivals) do
    if idx == nil or idx >= tuple_size(code) or is_map_key(seen, point) do
      arrive(rest, fun, code, built, seen, arrivals)
    else
      seen = Map.put(seen, point, true)
      instr = elem(code, idx)

      arrivals =
        if is_map_key(built, idx),
          do: Map.update(arrivals, idx, [holding], &[holding | &1]),
          else: arrivals

      if uses_from?(instr, holding) do
        arrive(rest, fun, code, built, seen, arrivals)
      else
        held = Enum.sort(Instr.carry(instr, holding))
        following = for at <- Walk.successors(fun, idx), do: {at, held}
        arrive(following ++ rest, fun, code, built, seen, arrivals)
      end
    end
  end

  # Whether the tuple built at `idx`, reached with `from` in `holding`,
  # comes back as the function's result with `from` still unused.
  defp returned_unused?(fun, code, idx, holding) do
    instr = elem(code, idx)

    reg =
      case instr do
        {:put_tuple2, dst, _elements} -> Instr.register(dst)
        {:move, _literal, dst} -> Instr.register(dst)
        {:put_tuple, _size, dst} -> Instr.register(dst)
      end

    if uses_from?(instr, holding) do
      false
    else
      held = Enum.sort(Instr.carry(instr, holding))
      starts = for at <- Walk.successors(fun, idx), do: {at, reg, held}
      returns?(starts, fun, code, %{})
    end
  end

  defp returns?([], _fun, _code, _seen), do: false

  defp returns?([{idx, reg, holding} = point | rest], fun, code, seen) do
    if idx >= tuple_size(code) or is_map_key(seen, point) do
      returns?(rest, fun, code, seen)
    else
      seen = Map.put(seen, point, true)
      instr = elem(code, idx)

      cond do
        uses_from?(instr, holding) ->
          returns?(rest, fun, code, seen)

        instr == :return and reg == {:x, 0} ->
          true

        true ->
          held = Enum.sort(Instr.carry(instr, holding))

          following =
            for at <- Walk.successors(fun, idx),
                dst <- Instr.carry(instr, [reg]),
                do: {at, dst, held}

          returns?(following ++ rest, fun, code, seen)
      end
    end
  end

  # An instruction that reads a register holding `from`, other than to
  # copy it. Calls and sends read their argument registers without
  # naming them. One that names the register and neither reads nor
  # writes it by the table is taken to read it; one that only writes it
  # (the next call's argument moved into `x1` once `from` is on the
  # stack) drops that copy and uses nothing.
  defp uses_from?(instr, holding) do
    Enum.any?(holding, fn reg ->
      read? =
        reg in Instr.uses(instr) or
          (Terms.mentions?(instr, &(&1 == reg)) and reg not in Instr.defs(instr))

      read? and not copies?(instr, reg)
    end)
  end

  defp copies?(instr, reg),
    do: Enum.any?(Instr.defs(instr), &(Instr.copy_source(instr, &1) == reg))
end
