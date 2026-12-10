defmodule Argus.Extractor.Origins do
  @moduledoc """
  Where the value a register holds at an instruction comes from, over a
  function's reaching definitions (`t:Argus.Extractor.ValueFlow.reads/0`):
  the function's own parameters, and the instructions that wrote it,
  followed back through the copies of a register (a `move`, a `swap`, a
  `trim`; `Argus.Instr.copy_source/2`) to the instruction that made the
  value. A `move` of a literal is such an instruction: the literal is its
  source operand.
  """

  alias Argus.Extractor.ValueFlow
  alias Argus.Instr

  @doc """
  The origins of what `reg` (spelled `"x0"`) holds where instruction
  `idx` reads it: `{:param, k}` for parameter `k`, `{:def, d}` for the
  instruction at `d` that made it. `[]` where nothing reaches the read.
  """
  @spec origins(tuple(), ValueFlow.reads(), non_neg_integer(), String.t()) ::
          [ValueFlow.from()]
  def origins(instrs, reads, idx, reg) when is_tuple(instrs),
    do: origins(instrs, reads, idx, reg, %{})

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
