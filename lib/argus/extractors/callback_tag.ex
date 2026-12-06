defmodule Argus.Extractors.CallbackTag do
  @moduledoc false

  # The message tags a `handle_call/3`, `handle_cast/2` or `handle_info/2`
  # discriminates on, and whether it has a catch-all.
  #
  # The server half of a GenServer's contract. The client half — which tag a
  # wrapper actually sends — is not extracted here: it is a join over
  # `tuple_literal`/`literal_value`, `def_use` and `remote_call`, which is
  # what makes it sound. An earlier version scanned backwards from the call
  # for the last write to `{x,1}` and attributed a stale one, reporting
  # `:amqp_channel` as casting `:ok` when the write was really
  # `gen_server:reply(From, ok)`.
  #
  # Tags are over-approximated: every atom compared anywhere in the body
  # counts, without tracking which register held it. Consumers ask whether a
  # tag is NOT handled, so over-approximating suppresses findings rather than
  # inventing them.
  #
  # ## Emitted facts
  #
  # - `callback_tag(func, callback, tag)` — an atom the callback discriminates on
  # - `callback_tag_shape(func, callback, tag, arity)` — a clause head takes
  #   the message as the atom `tag` (`arity` 0) or as a tuple of `arity`
  #   elements tagged `tag` (`any_arity()`: of no tested arity)
  #   (`MessageClauses.tag_shapes/2`)
  # - `callback_ref_head(func, callback)` — a clause matches `{ref, _} when
  #   is_reference(ref)`, an async_nolink task's reply, or `{ref, _}` with
  #   `ref` a value the function holds (`%{ref: ref} = state`), as the
  #   documentation of `Task.Supervisor.async_nolink/3` spells it
  # - `callback_takes_down(func, callback, type)` — some clause takes every
  #   `:DOWN` of a monitor of `type` (`process`, `port`, or `any` for a
  #   clause that leaves the type alone), whatever reason the runtime gives
  #   it (`MessageClauses.takes_down/2`): a clause pinning the ref takes
  #   its monitor's, one guarding the reason does not
  # - `callback_total(func, callback)` — some clause accepts every message,
  #   whatever it demands of the state (`handle_info(msg, {stack, cont})`
  #   is a catch-all for messages), so no tag can fail
  # - `callback_takes_exit(func, callback)` — some clause takes every
  #   trapped `{:EXIT, from, reason}` whatever its reason
  #   (`MessageClauses.takes_exit?/2`)
  # - `callback_drops(func, callback)` — the catch-all only logs or ignores
  #   the message (`MessageClauses.catch_all_drops?/2`)
  # - `callback_open(func, callback, shape, arity)` — a clause takes the
  #   message by its shape alone, a tuple's arity where the head tests it
  #   (`MessageClauses.open_clauses/2`)

  @behaviour Argus.Extractor

  alias Argus.Extractor.Dispatch
  alias Argus.Extractors.CallbackTag.MessageClauses
  alias Argus.InstrId

  import Argus.Instr, only: [slot: 1]
  import Argus.Extractor.Facts, only: [add_fact: 3]

  @callbacks Map.new(Argus.CallbackTable.callbacks(:callback_tag), fn {{name, _arity} = callback,
                                                                       _state} ->
               {callback, Atom.to_string(name)}
             end)

  @impl true
  def relations,
    do: [
      :callback_drops,
      :callback_open,
      :callback_ref_head,
      :callback_tag,
      :callback_tag_shape,
      :callback_takes_down,
      :callback_takes_exit,
      :callback_total
    ]

  @impl true
  def candidate?(key), do: is_map_key(@callbacks, key)

  @impl true
  def extract(%{module: mod, functions: functions}) do
    Enum.reduce(functions, %{}, fn {:function, name, arity, _entry, instrs}, acc ->
      case Map.fetch(@callbacks, {name, arity}) do
        :error ->
          acc

        {:ok, callback} ->
          func_id = InstrId.func_id(mod, name, arity)

          acc
          |> emit_tags(func_id, callback, instrs)
          |> emit_total(func_id, callback, instrs)
          |> emit_ref_head(func_id, callback, instrs)
          |> emit_clauses(func_id, callback, instrs)
      end
    end)
  end

  defp emit_clauses(facts, func_id, callback, instrs) do
    facts =
      for {shape, arity} <- MessageClauses.open_clauses(instrs, {:x, 0}), reduce: facts do
        acc ->
          add_fact(acc, :callback_open, [func_id, callback, to_string(shape), arity])
      end

    facts =
      for {tag, arity} <- MessageClauses.tag_shapes(instrs, {:x, 0}), reduce: facts do
        acc ->
          add_fact(acc, :callback_tag_shape, [func_id, callback, inspect(tag), arity])
      end

    facts =
      for type <- MessageClauses.takes_down(instrs, {:x, 0}), reduce: facts do
        acc -> add_fact(acc, :callback_takes_down, [func_id, callback, to_string(type)])
      end

    facts =
      if MessageClauses.takes_exit?(instrs, {:x, 0}),
        do: add_fact(facts, :callback_takes_exit, [func_id, callback]),
        else: facts

    if MessageClauses.catch_all_drops?(instrs, {:x, 0}),
      do: add_fact(facts, :callback_drops, [func_id, callback]),
      else: facts
  end

  defp emit_tags(facts, func_id, callback, instrs) do
    instrs
    |> Dispatch.compared_atoms(:any)
    |> Enum.reduce(facts, &add_fact(&2, :callback_tag, [func_id, callback, inspect(&1)]))
  end

  # `{ref, result} when is_reference(ref)`: element 0 of the message is
  # pulled into a register and tested with is_reference. The scan is
  # linear; a projection from {x,0} is tracked until something else is
  # written to its register.
  #
  # `{ref, result}` beside `%{ref: ref} = state` tests nothing: the
  # element is compared with a value read out of the state, at any
  # depth (`held`). A receive in the callback's body compares its own
  # message's elements the same way, and puts that message where the
  # callback's was, so nothing after a receive is read as the head.
  defp emit_ref_head(facts, func_id, callback, instrs) do
    state = state_register(callback)
    start = %{refs: MapSet.new(), held: MapSet.new(), head?: true}

    found? =
      Enum.reduce_while(instrs, start, fn instr, acc ->
        case ref_step(instr, acc, state) do
          :found -> {:halt, :found}
          acc -> {:cont, acc}
        end
      end) == :found

    if found?, do: add_fact(facts, :callback_ref_head, [func_id, callback]), else: facts
  end

  defp ref_step({:get_tuple_element, src, 0, dst}, acc, _state) do
    if slot(src) == {:x, 0},
      do: %{acc | refs: MapSet.put(acc.refs, slot(dst)), held: MapSet.delete(acc.held, slot(dst))},
      else: forget(acc, dst)
  end

  defp ref_step({:test, :is_reference, _f, [r]}, acc, _state),
    do: if(MapSet.member?(acc.refs, slot(r)), do: :found, else: acc)

  defp ref_step({:test, :is_eq_exact, _f, [a, b]}, %{head?: true} = acc, _state),
    do: if(held_ref?(acc, a, b) or held_ref?(acc, b, a), do: :found, else: acc)

  defp ref_step({:get_map_elements, _f, src, {:list, pairs}}, acc, state) do
    read = pairs |> Enum.drop_every(2) |> Enum.map(&slot/1)
    acc = %{acc | refs: Enum.reduce(read, acc.refs, &MapSet.delete(&2, &1))}

    if slot(src) == state or MapSet.member?(acc.held, slot(src)),
      do: %{acc | held: Enum.reduce(read, acc.held, &MapSet.put(&2, &1))},
      else: %{acc | held: Enum.reduce(read, acc.held, &MapSet.delete(&2, &1))}
  end

  defp ref_step({:loop_rec, _f, _dst}, acc, _state), do: %{acc | head?: false}
  defp ref_step({:move, _src, dst}, acc, _state), do: forget(acc, dst)
  defp ref_step(_instr, acc, _state), do: acc

  defp forget(acc, dst),
    do: %{
      acc
      | refs: MapSet.delete(acc.refs, slot(dst)),
        held: MapSet.delete(acc.held, slot(dst))
    }

  # Whether `element` is the message's first element and `other` a value
  # read out of the state.
  defp held_ref?(acc, element, other),
    do: MapSet.member?(acc.refs, slot(element)) and MapSet.member?(acc.held, slot(other))

  # Where a callback takes its state.
  defp state_register("handle_call"), do: {:x, 2}
  defp state_register(_cast_or_info), do: {:x, 1}

  defp emit_total(facts, func_id, callback, instrs) do
    if Dispatch.total_on?(instrs, {:x, 0}),
      do: add_fact(facts, :callback_total, [func_id, callback]),
      else: facts
  end
end
