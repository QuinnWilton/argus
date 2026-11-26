defmodule Argus.Pipeline.Forwarders do
  @moduledoc """
  A helper that only makes a call for its caller, read where it is called.

  A private function whose whole body places its arguments and makes one
  call of another module's function in tail position does nothing of its
  own: what it is handed goes to that call, in the caller's process, at
  the caller's place under a `try`, before or after the caller's other
  calls, and what the call answers is what the caller gets.

      defp ask(server, request), do: GenServer.call(server, request, 5_000)
      defp row(key), do: :ets.lookup(:rows, key)
      defp watch(pid), do: Process.monitor(pid)

  Every reader of a call site (an extractor following a start's answer
  to its monitor, a rule ordering a read against the acknowledgement, a
  guard covering the calls written under it) reads the call where it is
  spelled. Rather than teach each of them a helper, the module is
  presented to all of them as the compiler would have left it with the
  helper inlined: each local call of such a helper becomes the helper's
  placing of the arguments followed by the call it makes, and the helper
  itself is left out, since nothing calls it any longer.

  What a helper does for its caller is its summary (`summary/1`): the
  moves that place the arguments, and the function called. It is read
  from the helper alone. A function is such a helper only when:

  - no code out of the module's own local calls can reach it: it is not
    exported and no fun is made of it (`closed/1`), so every use of it is
    a call this rewrites;
  - its body is one block with no frame: moves of its arguments and of
    literals among the argument registers, then a tail call of another
    module's function. A guard, a second clause, a second call or
    anything computed makes it a function of its own, read as before.

  A finding that was the helper's is each caller's after this, at the
  caller's line, once for each caller: the caller is where the call's
  place decides it.
  """

  @typedoc "A function as the disassembly holds it."
  @type function_form :: {:function, atom(), arity(), non_neg_integer(), [term()]}

  @typedoc """
  What a forwarding helper does for its caller: the instructions that
  place the arguments, the function it calls and that call's arity.
  """
  @type summary :: %{
          places: [tuple()],
          target: {:extfunc, module(), atom(), arity()},
          arity: arity()
        }

  @doc """
  The module's data with each call of a forwarding helper replaced by
  what the helper does, and the helpers left out.
  """
  @spec present(map()) :: map()
  def present(%{functions: functions} = data) do
    case summaries(data) do
      summaries when map_size(summaries) == 0 ->
        data

      summaries ->
        kept =
          for {:function, name, arity, entry, instrs} <- functions,
              not is_map_key(summaries, {name, arity}) do
            {:function, name, arity, entry, Enum.flat_map(instrs, &presented(&1, summaries))}
          end

        # A helper that called a forwarding helper in tail position
        # forwards itself now. Each round leaves functions out, so the
        # rounds end.
        present(%{data | functions: kept})
    end
  end

  @doc """
  The summary of each forwarding helper of the module, by name and
  arity.
  """
  @spec summaries(map()) :: %{{atom(), arity()} => summary()}
  def summaries(%{module: module, functions: functions} = data) do
    closed = closed(data)

    for {:function, name, arity, _entry, instrs} <- functions,
        MapSet.member?(closed, {name, arity}),
        {:ok, summary} <- [summary(instrs)],
        # A helper that calls its own module's export of its own name is
        # a loop, not a forward.
        not match?({:extfunc, ^module, ^name, _}, summary.target),
        into: %{},
        do: {{name, arity}, summary}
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
  What a function's body does for its caller, when it only forwards:
  `{:ok, summary}`, or `:error` for a function of its own.
  """
  @spec summary([term()]) :: {:ok, summary()} | :error
  def summary(instrs) do
    case Enum.drop_while(instrs, &(not match?({:func_info, _, _, _}, &1))) do
      [{:func_info, _, _, _}, {:label, _} | body] -> forward(body, [])
      _other -> :error
    end
  end

  defp forward([{:call_ext_only, arity, {:extfunc, _, _, _} = target}], places),
    do: {:ok, %{places: Enum.reverse(places), target: target, arity: arity}}

  # The helper's own line is not the call's: the call is read at the
  # caller's.
  defp forward([{marker, _} | rest], places) when marker in [:line, :debug_line],
    do: forward(rest, places)

  defp forward([{:debug_line, _, _, _, _} | rest], places), do: forward(rest, places)

  defp forward([{:move, source, {:x, _}} = move | rest], places) do
    if placed?(source), do: forward(rest, [move | places]), else: :error
  end

  defp forward([{:swap, {:x, _}, {:x, _}} = swap | rest], places),
    do: forward(rest, [swap | places])

  defp forward(_other, _places), do: :error

  # What a forwarding move may place: an argument register, or a
  # constant.
  defp placed?({:x, _}), do: true
  defp placed?({:tr, {:x, _}, _type}), do: true
  defp placed?({kind, _}) when kind in [:atom, :integer, :literal, :float], do: true
  defp placed?(nil), do: true
  defp placed?(_other), do: false

  defp presented({:call, _, {_, name, arity}} = call, summaries) do
    case summaries do
      %{{^name, ^arity} => s} -> s.places ++ [{:call_ext, s.arity, s.target}]
      _ -> [call]
    end
  end

  defp presented({:call_only, _, {_, name, arity}} = call, summaries) do
    case summaries do
      %{{^name, ^arity} => s} -> s.places ++ [{:call_ext_only, s.arity, s.target}]
      _ -> [call]
    end
  end

  defp presented({:call_last, _, {_, name, arity}, deallocate} = call, summaries) do
    case summaries do
      %{{^name, ^arity} => s} -> s.places ++ [{:call_ext_last, s.arity, s.target, deallocate}]
      _ -> [call]
    end
  end

  defp presented(instr, _summaries), do: [instr]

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
