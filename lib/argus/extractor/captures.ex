defmodule Argus.Extractor.Captures do
  @moduledoc """
  Where a closure's captured variables come from: for each closure a
  module builds in one place, which of its parameters hold captured
  variables, and which parameter of which function each of those is on
  every path to where the closure is built.

  A closure's body reads a captured variable as one of its own
  parameters, the ones after those its caller passes. What the variable
  is was decided in the function that built the closure, so a question
  about a closure's parameter is answered there: followed to that
  function's parameter, and through it when that function is a closure
  too.
  """

  alias Argus.Extractor.Resolve
  alias Argus.InstrId

  import Argus.Instr, only: [register: 1]

  @typedoc """
  A closure's captured parameters: the first parameter a captured
  variable fills, and for each one from there the function and parameter
  it is (`{:ok, {function_id, parameter}}`), or `:no`.
  """
  @type captures ::
          {first :: non_neg_integer(),
           %{non_neg_integer() => {:ok, {String.t(), non_neg_integer()}} | :no}}

  @typedoc "Each closure a module builds in one place, by its function ID."
  @type origins :: %{String.t() => captures()}

  @doc """
  The captured parameters of every closure `module_data` builds in one
  place. A closure built in two places has no one builder, and is left
  out.
  """
  @spec origins(Argus.Extractor.module_data()) :: origins()
  def origins(module_data) do
    parents = closure_parents(module_data)

    Map.new(parents, fn {closure, {parent, instrs, at, first, env}} ->
      captures =
        env
        |> Enum.with_index(first)
        |> Map.new(fn {operand, k} ->
          origin =
            case register(operand) do
              {kind, _} = captured when kind in [:x, :y] ->
                holder_param(parent, instrs, at, captured, parents, %{})

              _ ->
                :no
            end

          {k, origin}
        end)

      {closure, {first, captures}}
    end)
  end

  # Which parameter of which function the value in `reg` at `idx` is, on
  # every path: `func`'s own, or, `func` being a closure, the variable
  # its parent captured there, followed to the parent's parameter.
  defp holder_param(func, instrs, idx, reg, parents, seen) do
    key = {func, idx, reg}

    if Map.has_key?(seen, key) do
      :no
    else
      follow_holder(func, instrs, idx, reg, parents, Map.put(seen, key, true))
    end
  end

  defp follow_holder(func, instrs, idx, reg, parents, seen) do
    with {:ok, k} <- Resolve.arg_position(instrs, idx, reg) do
      case Map.fetch(parents, func) do
        {:ok, {parent, parent_instrs, at, first, env}} when k >= first ->
          case register(Enum.at(env, k - first)) do
            {kind, _} = captured when kind in [:x, :y] ->
              holder_param(parent, parent_instrs, at, captured, parents, seen)

            _literal ->
              :no
          end

        _ ->
          {:ok, {func, k}}
      end
    end
  end

  # Every closure the module builds with a concrete MFA, and where: its
  # parent, the parent's instructions, the make_fun3's index, the first
  # parameter the environment fills and the environment's operands.
  defp closure_parents(%{module: mod, functions: functions}) do
    functions
    |> Enum.flat_map(fn {:function, name, arity, _entry, instrs} ->
      parent = InstrId.func_id(mod, name, arity)

      instrs
      |> Enum.with_index()
      |> Enum.flat_map(fn
        {{:make_fun3, {cmod, cname, carity}, _index, _uniq, _dst, {:list, env}}, at} ->
          closure = InstrId.func_id(cmod, cname, carity)
          [{closure, {parent, instrs, at, carity - length(env), env}}]

        _ ->
          []
      end)
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn
      {closure, [site]} -> [{closure, site}]
      _built_twice -> []
    end)
    |> Map.new()
  end
end
