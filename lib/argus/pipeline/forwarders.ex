defmodule Argus.Pipeline.Forwarders do
  @moduledoc false

  # A helper that only forwards, or only answers, read where it is called:
  # the module as the analyses read it.
  #
  # A private function that places its arguments and makes one tail call
  # of another module's function does nothing of its own, and neither
  # does one whose body is one straight line that ends by returning (no
  # branch, no frame, no call):
  #
  #     defp ask(server, request), do: GenServer.call(server, request, 5_000)
  #     defp row(key), do: :ets.lookup(:rows, key)
  #     defp options, do: [verify: :verify_none]
  #     defp timer(state), do: Map.fetch!(state, :timer)
  #
  # What it is handed goes to that code, in the caller's process, at the
  # caller's place under a `try`, before or after the caller's other
  # calls, and what it answers is what the caller gets. Every reader of a
  # call site (an extractor following a start's answer to its monitor, a
  # rule ordering a read against the acknowledgement, a guard covering the
  # calls written under it, a reader of the options a connect is handed)
  # reads code where it is spelled. Rather than teach each of them a
  # helper, `present/1` gives the module to all of them as the compiler
  # would have left it with the helper inlined: each local call of such a
  # helper becomes the helper's body, and the helper is left out, since
  # nothing calls it any longer.
  #
  # ## Two readings of a module, kept apart
  #
  # The module as compiled is what `Argus.Pipeline.Disassemble` answers
  # and what `Argus.Pipeline.extract/2` extracts by default: its functions
  # are the BEAM file's, and an instruction's index is its place in the
  # file's own function. A reader that shows bytecode, or joins facts to a
  # disassembly of its own, reads that.
  #
  # The module as presented is what the analyses read (the query graph,
  # and `inline_helpers: true` elsewhere). Nothing of the difference is
  # silent: every instruction that stands in a caller for a helper's body
  # is a row of the relation `inlined`, with the helper it is of, the
  # index it has there, and the index its caller's call has in the file
  # (`t:origin/0`). So a reader of the analyses' facts can tell a caller's
  # own instructions from a helper's, name each function the presentation
  # left out and each instruction of it, and count its way back to the
  # file's indexes.
  #
  # ## Which functions
  #
  # What a helper does for its caller is its summary (`summary/1`), read
  # from the helper alone. A function is such a helper only when:
  #
  # - no code out of the module's own local calls can reach it, and one
  #   does: it is not exported and no fun is made of it (`closed/1`), so
  #   every use of it is a call this rewrites;
  # - its body is one block with no frame, of one of two shapes. It
  #   forwards: moves of its arguments and of constants among the
  #   argument registers, then a tail call of another module's function.
  #   Or it answers: instructions that fall through to the next, branch
  #   nowhere, call nothing and touch no stack slot (`Argus.Instr` says
  #   which), then a return;
  # - it does something: a function that hands its argument straight back
  #   leaves no instruction at its callers to say it was there, and stays
  #   a function.
  #
  # A guard that can fail, a second clause, a `case`, a call whose answer
  # is used, a loop: each makes a function of its own, read as before. So
  # does a helper that computes what it hands its call (`defp arm(ms), do:
  # Process.send_after(self(), :tick, ms)`), and one that ends by calling
  # a function of its own module (the wrappers of a default argument).
  # Both were tried read in place and are left functions on purpose: the
  # rules that read a timer read the function that arms it, by what it is
  # handed and what it answers, and the rules that read what a function
  # hands a callee read it by caller and callee, so two calls of one
  # function from one caller, which wrappers keep apart, would be read as
  # one.
  #
  # A finding at such a helper's code is its caller's, at the caller's
  # line: the caller is where the place decides it.

  alias Argus.Instr

  @typedoc "A function as the disassembly holds it."
  @type function_form :: {:function, atom(), arity(), non_neg_integer(), [term()]}

  @typedoc """
  What a helper does for its caller: the instructions of its body, in
  order, and how it ends: by returning, or with a tail call of another
  module's function.
  """
  @type summary :: %{
          body: [Instr.instr()],
          ending: :return | {:call, arity(), {:extfunc, module(), atom(), arity()}}
        }

  @typedoc """
  Where an instruction of a presented function came from: its index in
  the presented function, a helper it stands in and the index there, as
  the file holds the helper, of what it stands for, how deep, and the
  index, in the caller as the file holds it, of the call it is read at.

  At depth 0 the helper is the function the instruction is written in,
  and the index is the instruction's own. A helper that ends by calling
  a second helper is read with the second's instructions in place of
  that call, so each of those has an origin at depth 1 too: the first
  helper, and the index of its call.
  """
  @type origin ::
          {index :: non_neg_integer(), helper :: {atom(), arity()},
           helper_index :: non_neg_integer(), depth :: non_neg_integer(), at :: non_neg_integer()}

  # An instruction on its way through the presentation: a function's
  # own, with its index in the file's function, or a helper's, with the
  # helpers it stands in (innermost first, each with the index it has
  # there) and the index of the caller's call.
  @typep chain :: [{{atom(), arity()}, non_neg_integer()}]
  @typep tagged :: {term(), non_neg_integer() | {chain(), non_neg_integer()}}

  @doc """
  The module's data with each call of a helper replaced by the helper's
  body, the helpers left out, and under `:inlined` the origins of each
  function's instructions that are a helper's (`t:origin/0`), by name
  and arity. A function with none has no entry.
  """
  @spec present(map()) :: map()
  def present(%{functions: functions} = data) do
    tagged =
      for {:function, name, arity, entry, instrs} <- functions do
        {name, arity, entry, Enum.with_index(instrs)}
      end

    presented = rounds(data, tagged)

    inlined =
      for {name, arity, _entry, instrs} <- presented,
          origins = origins(instrs),
          origins != [],
          into: %{},
          do: {{name, arity}, origins}

    functions =
      for {name, arity, entry, instrs} <- presented, do: plain(name, arity, entry, instrs)

    data |> Map.put(:functions, functions) |> Map.put(:inlined, inlined)
  end

  defp plain(name, arity, entry, instrs),
    do: {:function, name, arity, entry, Enum.map(instrs, &elem(&1, 0))}

  # A helper that called another in tail position is one itself once the
  # other is read in place. Each round leaves functions out, so the
  # rounds end.
  defp rounds(data, tagged) do
    case tagged_summaries(data, tagged) do
      summaries when map_size(summaries) == 0 ->
        tagged

      summaries ->
        kept =
          for {name, arity, entry, instrs} <- tagged,
              not is_map_key(summaries, {name, arity}) do
            {name, arity, entry, Enum.flat_map(instrs, &presented(&1, summaries))}
          end

        rounds(data, kept)
    end
  end

  defp origins(instrs) do
    for {{_instr, {chain, at}}, index} <- Enum.with_index(instrs),
        {{helper, helper_index}, depth} <- Enum.with_index(chain),
        do: {index, helper, helper_index, depth, at}
  end

  @doc """
  The summary of each helper of the module that is read at its callers,
  by name and arity.
  """
  @spec summaries(map()) :: %{{atom(), arity()} => summary()}
  def summaries(%{functions: functions} = data) do
    tagged =
      for {:function, name, arity, entry, instrs} <- functions,
          do: {name, arity, entry, Enum.with_index(instrs)}

    Map.new(tagged_summaries(data, tagged), fn {key, %{body: body, ending: {ending, _chain}}} ->
      {key, %{body: Enum.map(body, &elem(&1, 0)), ending: ending}}
    end)
  end

  defp tagged_summaries(%{module: module} = data, tagged) do
    functions = for {name, arity, entry, instrs} <- tagged, do: plain(name, arity, entry, instrs)
    closed = closed(%{data | functions: functions})
    called = called(functions)

    for {name, arity, _entry, instrs} <- tagged,
        MapSet.member?(closed, {name, arity}),
        # A function no call reaches would be left out and named by
        # nothing: it stays.
        MapSet.member?(called, {name, arity}),
        {:ok, summary} <- [tagged_summary({name, arity}, instrs)],
        # A helper that calls its own module's export of its own name is
        # a loop, not a forward.
        not match?({{:call, _, {:extfunc, ^module, ^name, _}}, _}, summary.ending),
        into: %{},
        do: {{name, arity}, summary}
  end

  defp called(functions) do
    for {:function, _, _, _, instrs} <- functions,
        instr <- instrs,
        local_call?(instr),
        into: MapSet.new() do
      {_module, name, arity} = elem(instr, 2)
      {name, arity}
    end
  end

  @doc """
  The functions of the module that only its own local calls reach: not
  exported, and referred to by nothing but a call.
  """
  @spec closed(map()) :: MapSet.t({atom(), arity()})
  def closed(%{module: module, functions: functions} = data) do
    exported = MapSet.new(Map.get(data, :exports, []), &export_key/1)

    referred =
      for {:function, _, _, _, instrs} <- functions,
          instr <- instrs,
          not local_call?(instr),
          {^module, name, arity} <- mentions(instr),
          into: MapSet.new(),
          do: {name, arity}

    for {:function, name, arity, _, _} <- functions,
        not MapSet.member?(exported, {name, arity}),
        not MapSet.member?(referred, {name, arity}),
        into: MapSet.new(),
        do: {name, arity}
  end

  @doc """
  What a function's body does for its caller, when it is one straight
  line: `{:ok, summary}`, or `:error` for a function of its own.
  """
  @spec summary([term()]) :: {:ok, summary()} | :error
  def summary(instrs) do
    with {:ok, %{body: body, ending: {ending, _chain}}} <-
           tagged_summary(nil, Enum.with_index(instrs)) do
      {:ok, %{body: Enum.map(body, &elem(&1, 0)), ending: ending}}
    end
  end

  # The summary with, beside each instruction, the helpers it stands in
  # once it is read at a caller of `helper`: this helper for its own,
  # and for one read into it from another, that one's and then this
  # one's, at the call it took the place of.
  @spec tagged_summary({atom(), arity()} | nil, [tagged()]) ::
          {:ok, %{body: [{term(), chain()}], ending: {term(), chain()}}} | :error
  defp tagged_summary(helper, instrs) do
    case Enum.drop_while(instrs, &(not match?({{:func_info, _, _, _}, _}, &1))) do
      [{{:func_info, _, _, _}, _}, {{:label, _}, _} | body] ->
        straight(for({instr, origin} <- body, do: {instr, chain(helper, origin)}), [])

      _other ->
        :error
    end
  end

  defp chain(helper, index) when is_integer(index), do: [{helper, index}]
  defp chain(helper, {chain, at}), do: chain ++ [{helper, at}]

  # Before a call a helper only places: one that computes what it hands
  # the call is a function, as an arming helper that builds its message
  # is, which the rules read by what it is handed and what it answers.
  defp straight([{{:call_ext_only, arity, {:extfunc, _, _, _} = target}, chain}], body) do
    if Enum.all?(body, fn {instr, _chain} -> places?(instr) end),
      do: {:ok, %{body: Enum.reverse(body), ending: {{:call, arity, target}, chain}}},
      else: :error
  end

  # A helper that only hands back what it was handed leaves nothing at
  # its callers to say it was there.
  defp straight([{:return, _chain}], []), do: :error

  defp straight([{:return, chain}], body),
    do: {:ok, %{body: Enum.reverse(body), ending: {:return, chain}}}

  # The helper's own line is not its caller's: its code is read at the
  # line of the call.
  defp straight([{{marker, _}, _} | rest], body)
       when marker in [:line, :executable_line, :debug_line],
       do: straight(rest, body)

  defp straight([{{:executable_line, _, _}, _} | rest], body), do: straight(rest, body)
  defp straight([{{:debug_line, _, _, _, _}, _} | rest], body), do: straight(rest, body)

  defp straight([{instr, _chain} = placed | rest], body) do
    if straight?(instr), do: straight(rest, [placed | body]), else: :error
  end

  defp straight([], _body), do: :error

  # An instruction a caller can hold in the helper's place: the next one
  # runs after it and nothing else can, it calls nothing, and it reads
  # and writes no stack slot, since the caller's frame is not the
  # helper's.
  defp straight?(instr) do
    Instr.known?(instr) and Instr.falls_through?(instr) and Instr.targets(instr) == [] and
      not Instr.call?(instr) and not frame?(instr) and
      Enum.all?(
        Instr.defs(instr) ++ Instr.uses(instr),
        &(not match?({:y, _}, Instr.register(&1)))
      )
  end

  # A move of an argument register or a constant among the argument
  # registers.
  defp places?({:move, source, {:x, _}}), do: placed?(source)
  defp places?({:swap, {:x, _}, {:x, _}}), do: true
  defp places?(_instr), do: false

  defp placed?({:x, _}), do: true
  defp placed?({:tr, {:x, _}, _type}), do: true
  defp placed?({kind, _}) when kind in [:atom, :integer, :literal, :float], do: true
  defp placed?(nil), do: true
  defp placed?(_other), do: false

  # The instructions that make and take down a frame touch the stack
  # without naming a slot.
  defp frame?(instr) when is_tuple(instr) do
    elem(instr, 0) in [
      :allocate,
      :allocate_heap,
      :allocate_zero,
      :allocate_heap_zero,
      :deallocate,
      :trim,
      :init_yregs
    ]
  end

  defp frame?(_instr), do: false

  # A call of a helper, by the caller's own instruction: every
  # instruction that takes its place is the helper's, at this call. The
  # helper's last call is made in the form the caller's call had, and a
  # helper that returns goes on with what the caller did next: nothing
  # more where the caller called and went on, a return where the call
  # was the caller's last.
  defp presented({{:call, _, {_, name, arity}}, index} = call, summaries)
       when is_integer(index) do
    case summaries do
      %{{^name, ^arity} => s} -> spliced(s, index, &plain_call/2, [])
      _ -> [call]
    end
  end

  defp presented({{:call_only, _, {_, name, arity}}, index} = call, summaries)
       when is_integer(index) do
    case summaries do
      %{{^name, ^arity} => s} -> spliced(s, index, &only_call/2, [:return])
      _ -> [call]
    end
  end

  defp presented({{:call_last, _, {_, name, arity}, deallocate}, index} = call, summaries)
       when is_integer(index) do
    case summaries do
      %{{^name, ^arity} => s} ->
        spliced(s, index, &last_call(&1, &2, deallocate), [{:deallocate, deallocate}, :return])

      _ ->
        [call]
    end
  end

  defp presented(instr, _summaries), do: [instr]

  defp plain_call(arity, target), do: {:call_ext, arity, target}
  defp only_call(arity, target), do: {:call_ext_only, arity, target}
  defp last_call(arity, target, deallocate), do: {:call_ext_last, arity, target, deallocate}

  defp spliced(%{body: body, ending: {ending, chain}}, at, call, after_return) do
    ended =
      case ending do
        {:call, arity, target} -> [{call.(arity, target), chain}]
        :return -> for instr <- after_return, do: {instr, chain}
      end

    for {instr, chain} <- body ++ ended, do: {instr, {chain, at}}
  end

  defp local_call?({op, _, {_, _, _}}) when op in [:call, :call_only], do: true
  defp local_call?({:call_last, _, {_, _, _}, _}), do: true
  defp local_call?(_instr), do: false

  # Every `{module, name, arity}` an instruction holds anywhere in its
  # operands: a fun made of a function, and whatever form a later
  # compiler refers to one by.
  defp mentions({:func_info, _, _, _}), do: []

  defp mentions(instr) when is_tuple(instr),
    do: instr |> Tuple.to_list() |> Enum.flat_map(&mentioned/1)

  defp mentions(_instr), do: []

  defp mentioned({:literal, _value}), do: []

  defp mentioned({module, name, arity} = mfa)
       when is_atom(module) and is_atom(name) and is_integer(arity),
       do: [mfa]

  defp mentioned(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> Enum.flat_map(&mentioned/1)

  defp mentioned([head | tail]), do: mentioned(head) ++ mentioned(tail)
  defp mentioned(_other), do: []

  defp export_key({name, arity, _label}), do: {name, arity}
  defp export_key({:atom, name, arity, _label}), do: {name, arity}
end
