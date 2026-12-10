defmodule Argus.Extractors.Options do
  @moduledoc false

  # Which keyword options a function reads, and which a call hands it.
  #
  # ## Emitted facts
  #
  # - `option_read(func, pos, key)` — `func` reads `key` from the keyword
  #   list its parameter `pos` holds (`Keyword.get/2,3`, `fetch/2`,
  #   `pop/2,3`, `opts[:key]`, `:proplists.get_value/2,3`, ...), or names
  #   it among the keys it takes, drops or validates.
  # - `option_handed(func, pos, callee, callee_pos)` — `func` hands the
  #   list whole to `callee`'s parameter `callee_pos`: a function of the
  #   project reads it on, any other may read any key.
  # - `option_open(func, pos)` — `func` uses the list some other way: it
  #   returns it, stores it, captures it in a closure, walks it, or reads a
  #   key it computes. Any key may matter there.
  # - `option_given(id, caller, callee, pos, key)` — the call at `id`
  #   hands `callee`'s parameter `pos` a keyword list holding `key`, written
  #   in the code (`f(x, timeout: 5)`, `[timeout: t | opts]`).
  # - `option_shared(id, pos)` — the list the call at `id` hands as `pos`
  #   is read elsewhere too: a bag of options for every function it
  #   reaches, whose keys are not all the callee's.
  # - `option_listed(id, pos)` — the call at `id` hands as `pos` a list
  #   whose every key the code writes (`[]`, `[timeout: 5]`), over the
  #   caller's parameters named by `option_tail`.
  # - `option_tail(id, pos, param)` — the list the call at `id` hands as
  #   `pos` is the caller's parameter `param`, or one the code writes keys
  #   over (`[timeout: t | opts]`), on some path.
  # - `param_tested(func, pos)` — `func` matches its parameter `pos`
  #   against a pattern or a guard, or takes an element of it: a read of
  #   no key, but a read.
  #
  # A list is followed through the functions that answer it changed
  # (`Keyword.merge/2`, `put/3`, `delete/2`, `validate!/2`, `++`, the
  # rest `Keyword.pop/2` answers), over a function's reaching
  # definitions. A parameter a function only hands to `apply/3` has an
  # `option_open` row though no key of it is read: a list a caller hands
  # it may have any key read.

  @behaviour Argus.Extractor

  alias Argus.Extractor.Facts
  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Origins
  alias Argus.Extractor.ValueFlow
  alias Argus.Instr
  alias Argus.InstrId

  # The calls reading a key of a list: the list's position, the key's,
  # and whether the key is one key (`:key`) or a list of them (`:keys`).
  @reads %{
    {Keyword, :get, 2} => {0, 1, :key},
    {Keyword, :get, 3} => {0, 1, :key},
    {Keyword, :get_lazy, 3} => {0, 1, :key},
    {Keyword, :get_values, 2} => {0, 1, :key},
    {Keyword, :fetch, 2} => {0, 1, :key},
    {Keyword, :fetch!, 2} => {0, 1, :key},
    {Keyword, :has_key?, 2} => {0, 1, :key},
    {Keyword, :take, 2} => {0, 1, :keys},
    {Access, :get, 2} => {0, 1, :key},
    {Access, :get, 3} => {0, 1, :key},
    {Access, :fetch, 2} => {0, 1, :key},
    {:proplists, :get_value, 2} => {1, 0, :key},
    {:proplists, :get_value, 3} => {1, 0, :key},
    {:proplists, :get_bool, 2} => {1, 0, :key},
    {:proplists, :get_all_values, 2} => {1, 0, :key},
    {:proplists, :lookup, 2} => {1, 0, :key},
    {:proplists, :is_defined, 2} => {1, 0, :key},
    {:lists, :keyfind, 3} => {2, 0, :key},
    {:lists, :keymember, 3} => {2, 0, :key}
  }

  # The calls answering the list changed: the list's positions, and where
  # the keys they read or drop are named (nil for one that writes a key,
  # which a later read reads).
  @changes %{
    {Keyword, :merge, 2} => {[0, 1], nil},
    {Keyword, :put, 3} => {[0], nil},
    {Keyword, :put_new, 3} => {[0], nil},
    {Keyword, :put_new_lazy, 3} => {[0], nil},
    {Keyword, :update, 4} => {[0], {1, :key}},
    {Keyword, :update!, 3} => {[0], {1, :key}},
    {Keyword, :delete, 2} => {[0], {1, :key}},
    {Keyword, :drop, 2} => {[0], {1, :keys}},
    {Keyword, :validate!, 2} => {[0], {1, :keys}},
    {:erlang, :++, 2} => {[0, 1], nil},
    {:lists, :append, 2} => {[0, 1], nil}
  }

  # The calls answering a tuple whose second element is the list changed:
  # what is left once a key is popped, a validated list.
  @pops %{
    {Keyword, :pop, 2} => {1, :key},
    {Keyword, :pop, 3} => {1, :key},
    {Keyword, :pop!, 2} => {1, :key},
    {Keyword, :pop_lazy, 3} => {1, :key},
    {Keyword, :pop_values, 2} => {1, :key},
    {Keyword, :validate, 2} => {1, :keys}
  }

  @impl true
  def relations,
    do: [
      :option_read,
      :option_handed,
      :option_open,
      :option_given,
      :option_shared,
      :option_listed,
      :option_tail,
      :param_tested
    ]

  @impl true
  @spec extract(Argus.Extractor.module_data()) :: Argus.Facts.raw()
  def extract(%{module: mod, functions: functions} = module_data) do
    case Helpers.reaching(module_data) do
      nil ->
        %{}

      reaching ->
        reads = ValueFlow.reads_by_function(reaching)

        for {:function, name, arity, _entry, instrs} <- functions,
            func_id = InstrId.func_id(mod, name, arity),
            code = List.to_tuple(instrs),
            func_reads = Map.get(reads, func_id, %{}),
            fact <- uses(func_id, code, func_reads) ++ given(name, func_id, code, func_reads),
            reduce: %{} do
          acc -> add(acc, fact)
        end
    end
  end

  # ── What a function does with a list it is handed ──────────────────────

  defp uses(func_id, code, reads) do
    outs = derive(code, reads)
    input = fn idx, reg -> ValueFlow.input(reads, outs, idx, reg, & &1) end

    found =
      for {idx, regs} <- reads,
          {reg, _froms} <- regs,
          held <- input.(idx, reg),
          use <- use(code, reads, idx, reg, held),
          uniq: true,
          do: use

    for use <- found, uniq: true, do: row(func_id, use)
  end

  defp row(func_id, {:read, p, key}), do: {:read, [func_id, p, key]}
  defp row(func_id, {:handed, p, {callee, q}}), do: {:handed, [func_id, p, callee, q]}
  defp row(func_id, {:open, p, _}), do: {:open, [func_id, p]}
  defp row(func_id, {:tested, p}), do: {:tested, [func_id, p]}

  defp add(facts, {:read, row}), do: Facts.add_fact(facts, :option_read, row)
  defp add(facts, {:handed, row}), do: Facts.add_fact(facts, :option_handed, row)
  defp add(facts, {:open, row}), do: Facts.add_fact(facts, :option_open, row)
  defp add(facts, {:given, row}), do: Facts.add_fact(facts, :option_given, row)
  defp add(facts, {:shared, row}), do: Facts.add_fact(facts, :option_shared, row)
  defp add(facts, {:listed, row}), do: Facts.add_fact(facts, :option_listed, row)
  defp add(facts, {:tail, row}), do: Facts.add_fact(facts, :option_tail, row)
  defp add(facts, {:tested, row}), do: Facts.add_fact(facts, :param_tested, row)

  # A function the compiler or a macro writes (`module_info/1`,
  # `__info__/1`, `__using__/1`, a DSL's `__verify_spark_dsl__/1`) holds no
  # options a caller wrote, and hands on what a `use` was given for others.
  defp generated?(name) do
    text = Atom.to_string(name)
    name == :module_info or (String.starts_with?(text, "__") and String.ends_with?(text, "__"))
  end

  # What each register holds, as the parameters whose list it is: `p`
  # for the list itself (or one changed from it), `{:pop, p}` for a tuple
  # whose second element is.
  defp derive(code, reads) do
    idxs = Enum.to_list(0..(tuple_size(code) - 1)//1)

    {outs, nil} =
      ValueFlow.solve(idxs, reads, nil, fn idx, outs, nil ->
        input = fn reg -> MapSet.new(ValueFlow.input(reads, outs, idx, reg, & &1)) end
        {writes(elem(code, idx), input), nil, []}
      end)

    outs
  end

  defp writes(instr, input) do
    copies =
      for dst <- Instr.defs(instr),
          src = Instr.copy_source(instr, dst),
          match?({kind, _} when kind in [:x, :y], src),
          held = input.(spell(src)),
          MapSet.size(held) > 0,
          do: {spell(dst), held}

    copies ++ made(instr, input)
  end

  defp made({:get_tuple_element, src, 1, dst}, input) do
    held = for {:pop, p} <- input.(Instr.spell_slot(src) || ""), into: MapSet.new(), do: p
    if MapSet.size(held) > 0, do: [{Instr.spell_slot(dst), held}], else: []
  end

  defp made(instr, input) do
    case Helpers.match_remote_call(instr) do
      {:ok, m, f, a} -> changed({m, f, a}, input)
      :none -> []
    end
  end

  defp changed(mfa, input) do
    cond do
      Map.has_key?(@changes, mfa) ->
        {positions, _keys} = Map.fetch!(@changes, mfa)
        held = lists(positions, input)
        if MapSet.size(held) > 0, do: [{"x0", held}], else: []

      Map.has_key?(@pops, mfa) ->
        held = for p <- lists([0], input), into: MapSet.new(), do: {:pop, p}
        if MapSet.size(held) > 0, do: [{"x0", held}], else: []

      true ->
        []
    end
  end

  defp lists(positions, input) do
    for j <- positions, p <- input.("x#{j}"), is_integer(p), into: MapSet.new(), do: p
  end

  # A read of `reg` at `idx` while it holds `held`: what it says of the
  # parameter's list.
  defp use(code, _reads, idx, _reg, {:pop, p}) do
    case elem(code, idx) do
      instr -> if harmless?(instr), do: [], else: [{:open, p, nil}]
    end
  end

  defp use(code, reads, idx, reg, p) when is_integer(p) do
    instr = elem(code, idx)

    cond do
      copy?(instr) ->
        []

      harmless?(instr) ->
        [{:tested, p}]

      match?({:ok, _, _, _}, Helpers.match_remote_call(instr)) ->
        {:ok, m, f, a} = Helpers.match_remote_call(instr)
        remote({m, f, a}, code, reads, idx, reg, p)

      match?({:ok, _, _, _}, Helpers.match_local_call(instr)) ->
        {:ok, m, f, a} = Helpers.match_local_call(instr)
        [{:handed, p, {InstrId.func_id(m, f, a), arg(reg)}}]

      true ->
        [{:open, p, nil}]
    end
  end

  defp remote(mfa, code, reads, idx, reg, p) do
    pos = arg(reg)

    # A list changed in a tail call is the function's result: whoever
    # gets it may read any key.
    returned = if Instr.tail_call?(elem(code, idx)), do: [{:open, p, nil}], else: []

    case {Map.fetch(@reads, mfa), Map.fetch(@changes, mfa), Map.fetch(@pops, mfa)} do
      {{:ok, {^pos, key_pos, form}}, _, _} ->
        keys(code, reads, idx, key_pos, form, p)

      {_, {:ok, {positions, named}}, _} ->
        if pos in positions,
          do: returned ++ named(code, reads, idx, named, p),
          else: [{:open, p, nil}]

      {_, _, {:ok, {key_pos, form}}} when pos == 0 ->
        returned ++ keys(code, reads, idx, key_pos, form, p)

      _other ->
        {m, f, a} = mfa
        [{:handed, p, {InstrId.func_id(m, f, a), pos}}]
    end
  end

  defp named(_code, _reads, _idx, nil, _p), do: []
  defp named(code, reads, idx, {key_pos, form}, p), do: keys(code, reads, idx, key_pos, form, p)

  # The keys the argument at `key_pos` names, as reads of `p`'s list; a
  # key the code computes reads any.
  defp keys(code, reads, idx, key_pos, form, p) do
    case key_literals(code, reads, idx, "x#{key_pos}", form) do
      {:ok, keys} -> for key <- keys, do: {:read, p, Atom.to_string(key)}
      :error -> [{:open, p, nil}]
    end
  end

  defp key_literals(code, reads, idx, reg, form) do
    origins = Origins.origins(code, reads, idx, reg)

    literals =
      for origin <- origins do
        with {:def, d} <- origin,
             {:move, operand, _dst} <- elem(code, d),
             {:ok, keys} <- key_operand(operand, form) do
          keys
        else
          _other -> :error
        end
      end

    if origins != [] and :error not in literals,
      do: {:ok, literals |> List.flatten() |> Enum.uniq()},
      else: :error
  end

  defp key_operand({:atom, key}, :key), do: {:ok, [key]}

  defp key_operand({:literal, keys}, :keys) when is_list(keys) do
    named =
      for key <- keys do
        case key do
          key when is_atom(key) -> key
          {key, _default} when is_atom(key) -> key
          _other -> nil
        end
      end

    if nil in named, do: :error, else: {:ok, named}
  end

  defp key_operand(nil, :keys), do: {:ok, []}
  defp key_operand(_operand, _form), do: :error

  defp copy?(instr), do: Enum.any?(Instr.defs(instr), &(Instr.copy_source(instr, &1) != nil))

  # Reads that use no key of the list: a test of its type, a comparison,
  # its length, a failed match raising with it.
  defp harmless?(instr)
       when is_tuple(instr) and
              elem(instr, 0) in [:test, :select_val, :select_tuple_arity, :get_tuple_element],
       do: true

  defp harmless?({op, _value}) when op in [:badmatch, :case_end, :try_case_end], do: true
  defp harmless?({:gc_bif, :length, _fail, _live, _args, _dst}), do: true
  defp harmless?(_instr), do: false

  defp arg("x" <> n), do: String.to_integer(n)
  defp arg(_reg), do: -1

  defp spell(reg), do: Instr.spell_slot(reg)

  # ── The keyword lists calls hand ───────────────────────────────────────

  # A call made in a function the compiler or a macro writes hands on
  # what a `use` was given, for others to read: no list of its own.
  defp given(name, func_id, code, reads) do
    if generated?(name), do: [], else: given(func_id, code, reads)
  end

  defp given(func_id, code, reads) do
    for idx <- 0..(tuple_size(code) - 1)//1,
        {callee, arity} <- callee(elem(code, idx)),
        j <- 0..(arity - 1)//1,
        reg = "x#{j}",
        {:ok, keys, params} <- [list_keys(code, reads, idx, reg, 0)],
        id = InstrId.mint(func_id, idx),
        fact <- site({id, func_id, callee, j}, keys, params, {code, reads, idx, reg}),
        uniq: true,
        do: fact
  end

  # A list only parameters reach is the caller's own, which `arg_param`
  # says it hands on; one the code writes is listed, with its keys.
  defp site({id, func_id, callee, j}, keys, params, {code, reads, idx, reg}) do
    listed? = Enum.any?(Origins.origins(code, reads, idx, reg), &match?({:def, _}, &1))
    keys = keys |> Enum.uniq() |> Enum.map(&Atom.to_string/1)

    if listed? do
      shared =
        if keys != [] and not only_reader?(code, reads, idx, reg),
          do: [{:shared, [id, j]}],
          else: []

      [{:listed, [id, j]}] ++
        shared ++
        for(key <- keys, do: {:given, [id, func_id, callee, j, key]}) ++
        for(q <- Enum.uniq(params), do: {:tail, [id, j, q]})
    else
      []
    end
  end

  # Whether the call at `idx` is all that reads the lists `reg` holds
  # there: a list the code hands elsewhere too is a bag of options for
  # them all, and the call reads what is its own.
  defp only_reader?(code, reads, idx, reg) do
    made = for {:def, d} <- Origins.origins(code, reads, idx, reg), into: MapSet.new(), do: d

    Enum.all?(reads, fn {other, regs} ->
      other == idx or copy?(elem(code, other)) or
        Enum.all?(regs, fn {other_reg, _froms} ->
          code
          |> Origins.origins(reads, other, other_reg)
          |> Enum.all?(fn
            {:def, d} -> not MapSet.member?(made, d)
            {:param, _k} -> true
          end)
        end)
    end)
  end

  defp callee(instr) do
    case {Helpers.match_local_call(instr), Helpers.match_remote_call(instr)} do
      {{:ok, m, f, a}, _} -> [{InstrId.func_id(m, f, a), a}]
      {_, {:ok, m, f, a}} -> [{InstrId.func_id(m, f, a), a}]
      _none -> []
    end
  end

  # A list is followed down its tail no deeper than this.
  @depth 64

  # The keys of the keyword list `reg` holds at `idx` that the code
  # writes, and the caller's parameters it writes them over, where every
  # list that reaches it is one: `:error` where any is something else.
  defp list_keys(_code, _reads, _idx, _reg, depth) when depth > @depth, do: :error

  defp list_keys(code, reads, idx, reg, depth) do
    case Origins.origins(code, reads, idx, reg) do
      [] ->
        :error

      origins ->
        Enum.reduce_while(origins, {:ok, [], []}, fn origin, {:ok, keys, params} ->
          case origin_keys(code, reads, origin, depth) do
            {:ok, more, over} -> {:cont, {:ok, more ++ keys, over ++ params}}
            :error -> {:halt, :error}
          end
        end)
    end
  end

  # A parameter adds no key of the code's: what the code wrote beside it
  # is still handed, over what the caller was handed.
  defp origin_keys(_code, _reads, {:param, k}, _depth), do: {:ok, [], [k]}

  defp origin_keys(code, reads, {:def, d}, depth) do
    case elem(code, d) do
      {:move, nil, _dst} ->
        {:ok, [], []}

      {:move, {:literal, list}, _dst} when is_list(list) ->
        if Keyword.keyword?(list), do: {:ok, Keyword.keys(list), []}, else: :error

      {:put_list, head, tail, _dst} ->
        with {:ok, key} <- head_key(code, reads, d, head),
             {:ok, keys, params} <- tail_keys(code, reads, d, tail, depth) do
          {:ok, [key | keys], params}
        end

      _other ->
        :error
    end
  end

  defp head_key(_code, _reads, _d, {:literal, {key, _value}}) when is_atom(key), do: {:ok, key}

  defp head_key(code, reads, d, head) do
    with reg when is_binary(reg) <- Instr.spell_slot(head),
         [{:def, t}] <- Origins.origins(code, reads, d, reg),
         {:put_tuple2, _dst, {:list, [{:atom, key}, _value]}} <- elem(code, t) do
      {:ok, key}
    else
      _other -> :error
    end
  end

  defp tail_keys(_code, _reads, _d, nil, _depth), do: {:ok, [], []}

  defp tail_keys(_code, _reads, _d, {:literal, list}, _depth) when is_list(list) do
    if Keyword.keyword?(list), do: {:ok, Keyword.keys(list), []}, else: :error
  end

  defp tail_keys(code, reads, d, tail, depth) do
    case Instr.spell_slot(tail) do
      nil -> :error
      reg -> list_keys(code, reads, d, reg, depth + 1)
    end
  end
end
