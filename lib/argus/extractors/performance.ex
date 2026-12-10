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
  alias Argus.Extractor.Origins
  alias Argus.Extractor.ValueFlow
  alias Argus.Instr
  alias Argus.InstrId

  @impl true
  def relations, do: [:loop_append, :fixed_list, :list_from, :fixed_answer, :loop_index]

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
        |> loop_indexes(mod, functions, reads)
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
    origin = &Origins.origins(instrs, reads, &1, &2)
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
          origins = Origins.origins(instrs, func_reads, idx, "x#{pos}"),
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
          origins = Origins.origins(instrs, reads, idx, "x0")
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

  # ── Lists read by position in a loop ─────────────────────────────────

  # The calls that walk a list from its head to a position: the list's
  # argument and the position's. A position the code writes costs the
  # same on every step, and is left out (`Enum.at(list, 0)`).
  @walks %{
    {Enum, :at, 2} => {0, 1},
    {Enum, :at, 3} => {0, 1},
    {Enum, :fetch, 2} => {0, 1},
    {Enum, :fetch!, 2} => {0, 1},
    {Enum, :drop, 2} => {0, 1},
    {Enum, :slice, 2} => {0, 1},
    {Enum, :slice, 3} => {0, 1},
    {:lists, :nth, 2} => {1, 0},
    {:lists, :nthtail, 2} => {1, 0}
  }

  defp loop_indexes(facts, mod, functions, reads) do
    captured = captured_counts(functions)

    for {:function, name, arity, _entry, instrs} <- functions,
        func_id = InstrId.func_id(mod, name, arity),
        code = List.to_tuple(instrs),
        func_reads = Map.get(reads, func_id, %{}),
        kept = kept_params({mod, name, arity}, code, func_reads, Map.get(captured, {name, arity})),
        map_size(kept) > 0,
        idx <- 0..(tuple_size(code) - 1)//1,
        reg <- walked(elem(code, idx), code, func_reads, idx),
        [{:param, k}] <- [Origins.origins(code, func_reads, idx, reg)],
        {:ok, how} <- [Map.fetch(kept, k)],
        uniq: true do
      [InstrId.mint(func_id, idx), func_id, how]
    end
    |> Enum.reduce(facts, &Facts.add_fact(&2, :loop_index, &1))
  end

  # How many values each closure of the module captures, by its
  # function: the parameters after the fun's own arguments.
  defp captured_counts(functions) do
    for {:function, _name, _arity, _entry, instrs} <- functions,
        {:make_fun3, {_mod, f, a}, _index, _uniq, _dst, {:list, env}} <- instrs,
        env != [],
        into: %{},
        do: {{f, a}, length(env)}
  end

  # The parameters a loop keeps unchanged: those every call of the
  # function itself hands back as they were, where it makes one, and
  # those a closure captured.
  defp kept_params({_mod, _name, arity} = self, code, reads, captured) do
    self_calls =
      for idx <- 0..(tuple_size(code) - 1)//1, self_call?(elem(code, idx), self), do: idx

    recursion =
      if self_calls == [] do
        %{}
      else
        for k <- 0..(arity - 1)//1,
            Enum.all?(self_calls, &(Origins.origins(code, reads, &1, "x#{k}") == [{:param, k}])),
            into: %{},
            do: {k, "recursion"}
      end

    closure =
      if captured,
        do: for(k <- (arity - captured)..(arity - 1)//1, into: %{}, do: {k, "captured"}),
        else: %{}

    Map.merge(closure, recursion)
  end

  defp walked(instr, code, reads, idx) do
    with {:ok, m, f, a} <- Helpers.match_remote_call(instr),
         {:ok, {list, at}} <- Map.fetch(@walks, {m, f, a}),
         false <- literal?(code, reads, idx, "x#{at}") do
      ["x#{list}"]
    else
      _other -> []
    end
  end

  defp literal?(code, reads, idx, reg) do
    origins = Origins.origins(code, reads, idx, reg)

    origins != [] and
      Enum.all?(origins, fn
        {:def, d} -> literal_move?(elem(code, d))
        {:param, _k} -> false
      end)
  end
end
