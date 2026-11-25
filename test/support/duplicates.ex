defmodule Argus.Test.Duplicates do
  @moduledoc """
  One bug reported twice: at a helper, and again at the helper's only
  caller. A rule that reads a term where a call is made and also
  follows the argument forwarded to a helper can say of the caller what
  it says of the helper, and the two findings are one fault a person
  fixes once.

  `pairs/2` answers every such pair in a report: two findings of one
  analysis and kind, one at a function no other function of its module
  calls and the module does not export, the other at the one function
  that calls it (or makes it, for a closure). It reads the call graph
  from the beams themselves, not from argus's facts: what it holds
  argus to must not be argus's own account of the program.

  Two findings of a kind at a helper and its caller are not always one
  bug (a caller that drops two answers, one of them the helper's), so
  a test holds the pairs to a list of exceptions it reads the code for.
  """

  @typedoc "A function of a compiled module."
  @type function_id :: {module(), atom(), arity()}

  @typedoc "A helper's finding and its only caller's, of one analysis and kind."
  @type pair :: %{
          analysis: atom(),
          kind: Argus.Findings.kind(),
          helper: function_id(),
          caller: function_id()
        }

  @doc """
  The private functions of `beams` that one function alone calls or
  makes a fun of, each with that function.
  """
  @spec only_callers([Path.t()]) :: %{function_id() => function_id()}
  def only_callers(beams) do
    for beam <- beams, {helper, caller} <- only_callers_of(beam), into: %{}, do: {helper, caller}
  end

  defp only_callers_of(beam) do
    {:beam_file, module, exports, _attributes, _info, code} =
      beam |> String.to_charlist() |> :beam_disasm.file()

    exported = MapSet.new(exports, fn {name, arity, _label} -> {name, arity} end)

    callers =
      for {:function, name, arity, _entry, instructions} <- code,
          instruction <- instructions,
          {^module, callee, callee_arity} <- [callee(instruction)],
          {callee, callee_arity} != {name, arity},
          reduce: %{} do
        callers ->
          Map.update(
            callers,
            {callee, callee_arity},
            MapSet.new([{name, arity}]),
            &MapSet.put(&1, {name, arity})
          )
      end

    for {{name, arity} = helper, callers} <- callers,
        not MapSet.member?(exported, helper),
        [{caller, caller_arity}] <- [MapSet.to_list(callers)],
        do: {{module, name, arity}, {module, caller, caller_arity}}
  end

  # The function of its own module an instruction calls, or makes a
  # fun of.
  defp callee({:call, _arity, target}), do: target
  defp callee({:call_only, _arity, target}), do: target
  defp callee({:call_last, _arity, target, _words}), do: target
  defp callee({:make_fun3, target, _index, _unique, _destination, _free}), do: target
  defp callee(_instruction), do: nil

  @doc """
  The pairs of `findings` that are of one analysis and kind at a
  helper and at its only caller, where `beams` are the program's.
  """
  @spec pairs([Argus.Findings.finding()], [Path.t()]) :: [pair()]
  def pairs(findings, beams) do
    callers = only_callers(beams)
    at = MapSet.new(findings, &{&1.analysis, &1.kind, &1.mfa})

    for {analysis, kind, helper} <- at,
        caller = Map.get(callers, helper),
        caller != nil,
        MapSet.member?(at, {analysis, kind, caller}),
        do: %{analysis: analysis, kind: kind, helper: helper, caller: caller}
  end
end
