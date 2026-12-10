defmodule Argus.Extractors.Performance do
  @moduledoc false

  # Which appends a loop carries: term flow reads `acc ++ [x]` as handing
  # `acc` on, so no other fact ties an append's result to the loop's next
  # step.
  #
  # ## Emitted facts
  #
  # - `loop_append(id, func, pos, how)` — an append (`++`,
  #   `:lists.append/2`) whose left operand a loop carries: parameter `pos`
  #   appended to and handed back to the function's own call in that
  #   position (`recursion`), or answered (`answer`, a fold's fun), or the
  #   function's own call's answer appended to (`body`, `pos` -1).
  #
  # The append's operand and result are followed through the copies of a
  # register (a `move`, a `swap`, a `trim`) over the function's reaching
  # definitions, back from each call of the function itself and each
  # return. Two shapes are no loop, and have no row: a call of itself
  # handed a literal (`f(source, [])`), which picks a clause that answers
  # without calling again, and a list the function takes apart by its
  # shape (`set([_, k, v] = as)` calling `set(as ++ [0])`), which lands on
  # a clause for the longer list.

  @behaviour Argus.Extractor

  alias Argus.Extractor.Facts
  alias Argus.Extractor.Helpers
  alias Argus.Extractor.ValueFlow
  alias Argus.Instr
  alias Argus.InstrId

  @impl true
  def relations, do: [:loop_append, :fixed_list, :list_from, :fixed_answer]

  @impl true
  @spec extract(Argus.Extractor.module_data()) :: Argus.Facts.raw()
  def extract(%{module: mod, functions: functions} = module_data) do
    case reads(module_data) do
      nil ->
        %{}

      reads ->
        mod
        |> loop_appends(functions, reads)
        |> Enum.reduce(%{}, &Facts.add_fact(&2, :loop_append, &1))
        |> fixed_lists(mod, functions, reads)
    end
  end

  def extract(_module_data), do: %{}

  # What reaches each read of each function, by function ID; `nil` when
  # the reaching definitions could not be computed.
  defp reads(module_data) do
    case Helpers.reaching(module_data) do
      nil -> nil
      reaching -> ValueFlow.reads_by_function(reaching)
    end
  end

  # ── Appends a loop carries ───────────────────────────────────────────

  @appends [{:erlang, :++, 2}, {:lists, :append, 2}]

  defp loop_appends(mod, functions, reads) do
    for {:function, name, arity, _entry, instrs} <- functions,
        Enum.any?(instrs, &append?/1),
        func_id = InstrId.func_id(mod, name, arity),
        row <-
          function_appends(
            func_id,
            {mod, name, arity},
            List.to_tuple(instrs),
            Map.get(reads, func_id, %{})
          ),
        uniq: true,
        do: row
  end

  defp append?(instr) do
    case Helpers.match_remote_call(instr) do
      {:ok, m, f, a} -> {m, f, a} in @appends
      :none -> false
    end
  end

  defp function_appends(func_id, self, instrs, reads) do
    last = tuple_size(instrs) - 1
    origin = &origins(instrs, reads, &1, &2)
    appended_at = fn d -> d >= 0 and d <= last and append?(elem(instrs, d)) end
    lefts = fn d -> for {:param, k} <- origin.(d, "x0"), do: k end
    row = fn d, pos, how -> [InstrId.mint(func_id, d), func_id, pos, how] end
    split = split_params(instrs, origin)

    Enum.flat_map(0..last//1, fn idx ->
      instr = elem(instrs, idx)

      cond do
        # A call of the function itself, handed in position k what an
        # append to its parameter k answered.
        self_call?(instr, self) ->
          {_m, _f, arity} = self

          for k <- 0..(arity - 1)//1,
              {:def, d} <- origin.(idx, "x#{k}"),
              appended_at.(d),
              k in lefts.(d),
              k not in split,
              do: row.(d, k, "recursion")

        # The answer: what an append answered, in x0 at a return, or an
        # append made last.
        instr == :return ->
          for {:def, d} <- origin.(idx, "x0"),
              appended_at.(d),
              k <- lefts.(d),
              do: row.(d, k, "answer")

        Instr.tail_call?(instr) and append?(instr) ->
          for k <- lefts.(idx), do: row.(idx, k, "answer")

        true ->
          []
      end ++ body_appends(instr, idx, self, instrs, origin, row)
    end)
  end

  # An append to what the function's own call answered (`f(t) ++ [h]`).
  # A call of itself handed a literal (`f(source, [])`) picks a clause
  # that answers without calling again: the append runs once, no loop.
  defp body_appends(instr, idx, self, instrs, origin, row) do
    if append?(instr) do
      {_m, _f, arity} = self

      for {:def, d} <- origin.(idx, "x0"),
          self_call?(elem(instrs, d), self),
          not Enum.any?(0..(arity - 1)//1, &literal_argument?(instrs, origin, d, &1)),
          do: row.(idx, -1, "body")
    else
      []
    end
  end

  # The parameters the function takes apart as lists (`[a, b] = as`,
  # `[h | _]`): a list the function appends to and matches by its shape
  # is not a loop's accumulator. `set([_, k, v] = as)` calling
  # `set(as ++ [0])` lands on a clause for four elements, which does not
  # call again.
  defp split_params(instrs, origin) do
    for idx <- 0..(tuple_size(instrs) - 1)//1,
        src <- list_source(elem(instrs, idx)),
        reg = Instr.spell_slot(src),
        reg != nil,
        {:param, k} <- origin.(idx, reg),
        into: MapSet.new(),
        do: k
  end

  defp list_source({:get_list, src, _h, _t}), do: [src]
  defp list_source({:get_hd, src, _dst}), do: [src]
  defp list_source({:get_tl, src, _dst}), do: [src]
  defp list_source(_instr), do: []

  # Whether the call at `idx` is handed a literal in argument `k`.
  defp literal_argument?(instrs, origin, idx, k) do
    Enum.any?(origin.(idx, "x#{k}"), fn
      {:def, d} -> literal_move?(elem(instrs, d))
      {:param, _} -> false
    end)
  end

  defp literal_move?({:move, src, _dst}), do: Instr.slot(src) == nil
  defp literal_move?(_instr), do: false

  defp self_call?({op, _arity, mfa}, mfa) when op in [:call, :call_only], do: true
  defp self_call?({:call_last, _arity, mfa, _dealloc}, mfa), do: true
  defp self_call?(_instr, _self), do: false

  # Where the value register `reg` holds at instruction `idx` comes from:
  # a parameter, or the instruction that wrote it, through copies.
  defp origins(instrs, reads, idx, reg), do: origins(instrs, reads, idx, reg, %{})

  defp origins(instrs, reads, idx, reg, seen) do
    if Map.has_key?(seen, {idx, reg}) do
      []
    else
      seen = Map.put(seen, {idx, reg}, true)

      reads
      |> Map.get(idx, %{})
      |> Map.get(reg, [])
      |> Enum.flat_map(fn
        {:param, k} ->
          [{:param, k}]

        {:def, d} ->
          case copied_from(elem(instrs, d), reg) do
            nil -> [{:def, d}]
            src -> origins(instrs, reads, d, src, seen)
          end
      end)
      |> Enum.uniq()
    end
  end

  # ── Lists whose length the code fixes ────────────────────────────────

  # The folds, by the position of the list they run over.
  @folds %{
    {Enum, :reduce, 2} => 0,
    {Enum, :reduce, 3} => 0,
    {List, :foldl, 3} => 0,
    {List, :foldr, 3} => 0,
    {:lists, :foldl, 3} => 2,
    {:lists, :foldr, 3} => 2
  }

  # Calls answering a list as long as a struct has fields.
  @fixed_calls [{Map, :from_struct, 1}]

  defp fixed_lists(facts, mod, functions, reads) do
    bodies =
      for {:function, name, arity, _entry, instrs} <- functions,
          func_id = InstrId.func_id(mod, name, arity),
          do: {{name, arity}, func_id, List.to_tuple(instrs), Map.get(reads, func_id, %{})}

    fixed = fixed_functions(bodies, %{})

    rows =
      for {_na, func_id, instrs, func_reads} <- bodies,
          idx <- 0..(tuple_size(instrs) - 1)//1,
          {:ok, m, f, a} <- [Helpers.match_remote_call(elem(instrs, idx))],
          {:ok, pos} <- [Map.fetch(@folds, {m, f, a})],
          origins = origins(instrs, func_reads, idx, "x#{pos}"),
          row <- fold_rows(func_id, idx, instrs, origins, fixed),
          do: row

    facts =
      Enum.reduce(rows, facts, fn
        {:fixed, row}, acc -> Facts.add_fact(acc, :fixed_list, row)
        {:from, row}, acc -> Facts.add_fact(acc, :list_from, row)
      end)

    for {na, func_id, _instrs, _reads} <- bodies, Map.has_key?(fixed, na), reduce: facts do
      acc -> Facts.add_fact(acc, :fixed_answer, [func_id])
    end
  end

  defp fold_rows(func_id, idx, instrs, origins, fixed) do
    site = InstrId.mint(func_id, idx)

    cond do
      origins != [] and Enum.all?(origins, &fixed?(instrs, &1, fixed)) ->
        [{:fixed, [site, func_id]}]

      match?([{:def, _}], origins) ->
        [{:def, d}] = origins

        case Helpers.match_remote_call(elem(instrs, d)) do
          {:ok, m, f, a} -> [{:from, [site, func_id, InstrId.func_id(m, f, a)]}]
          :none -> []
        end

      true ->
        []
    end
  end

  # The module's functions answering a list the code fixes, grown until
  # no more join: one answering what another answers joins once that one
  # has.
  defp fixed_functions(bodies, fixed) do
    joining =
      for {na, _func_id, instrs, reads} <- bodies,
          not Map.has_key?(fixed, na),
          answers_fixed?(instrs, reads, fixed),
          do: na

    if joining == [],
      do: fixed,
      else: fixed_functions(bodies, Enum.into(joining, fixed, &{&1, true}))
  end

  defp answers_fixed?(instrs, reads, fixed) do
    exits =
      for idx <- 0..(tuple_size(instrs) - 1)//1,
          instr = elem(instrs, idx),
          instr == :return or (Instr.tail_call?(instr) and not Instr.raising_tail_call?(instr)),
          do: {idx, instr}

    exits != [] and
      Enum.all?(exits, fn
        {idx, :return} ->
          origins = origins(instrs, reads, idx, "x0")
          origins != [] and Enum.all?(origins, &fixed?(instrs, &1, fixed))

        {_idx, call} ->
          fixed_call?(call, fixed)
      end)
  end

  defp fixed?(_instrs, {:param, _k}, _fixed), do: false

  defp fixed?(instrs, {:def, d}, fixed) do
    instr = elem(instrs, d)
    list_literal?(instr) or fixed_call?(instr, fixed)
  end

  # A literal list, `[]` among them (a module attribute's, too).
  defp list_literal?({:move, nil, _dst}), do: true
  defp list_literal?({:move, {:literal, list}, _dst}) when is_list(list), do: true
  defp list_literal?(_instr), do: false

  defp fixed_call?(instr, fixed) do
    case {Helpers.match_local_call(instr), Helpers.match_remote_call(instr)} do
      {{:ok, _m, f, a}, _} -> Map.has_key?(fixed, {f, a})
      {_, {:ok, m, f, a}} -> {m, f, a} in @fixed_calls
      _none -> false
    end
  end

  # The register a copy instruction read what it wrote into `reg` from.
  defp copied_from(instr, reg) do
    case Instr.copy_source(instr, parse_reg(reg)) do
      {kind, n} when kind in [:x, :y] -> "#{kind}#{n}"
      _other -> nil
    end
  end

  defp parse_reg("x" <> n), do: {:x, String.to_integer(n)}
  defp parse_reg("y" <> n), do: {:y, String.to_integer(n)}
  defp parse_reg(other), do: other
end
