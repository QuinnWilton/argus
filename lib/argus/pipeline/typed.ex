defmodule Argus.Pipeline.Typed do
  @moduledoc false

  # The decoded facts of a module that extractors read
  # (`module_data.typed`, through `Argus.Extractor.Helpers.typed/1`): rows
  # as maps keyed by column, numbers as integers, instruction ids as
  # `Argus.InstrId` structs, as `Argus.Facts.decode/1` makes them.
  #
  # They hold the relations an extractor reads this way and no other
  # (`relations/0`). The two large ones, every instruction and every
  # register write, are read from the instructions themselves: writing
  # them as text and parsing the text back was a sixth of the base. The
  # call relations are small, and are decoded from the rows the emitter
  # wrote, which a program reads too.

  alias Argus.Instr
  alias Argus.InstrId
  alias Argus.Pipeline.Emit

  # Read from the instructions.
  @direct [:instruction, :def]

  # Decoded from the emitter's rows.
  @decoded [:bif_call, :tail_call, :remote_call, :local_call, :dynamic_call, :spawn_call]

  @doc "The relations the decoded facts hold."
  @spec relations() :: [atom()]
  def relations, do: @direct ++ @decoded

  @doc """
  The decoded facts of a module (`%{module: ..., functions: ...}`) whose
  emitted rows are `facts` (`Argus.Pipeline.Emit.emit/2`, with or
  without the in-process relations). Equal, relation for relation and
  row for row in order, to decoding the rows the emitter writes of them.
  """
  @spec build(%{module: module(), functions: list()}, Argus.Facts.raw()) :: Argus.Facts.t()
  def build(%{module: module, functions: functions}, facts) do
    {instructions, defs} =
      Enum.reduce(functions, {[], []}, fn {:function, name, arity, _entry, instrs}, acc ->
        func = InstrId.func_id(module, name, arity)
        {:ok, first} = InstrId.parse(InstrId.mint(func, 0))
        function(instrs, 0, func, first, acc)
      end)

    facts
    |> Map.take(@decoded)
    |> Argus.Facts.decode()
    |> put(:instruction, instructions)
    |> put(:def, defs)
  end

  # Rows are kept as the emitter keeps them, the last written first.
  defp function([], _idx, _func, _first, acc), do: acc

  defp function([instr | rest], idx, func, first, {instructions, defs}) do
    id = %{first | idx: idx}
    op = instr |> Argus.Transcript.Layout.op() |> Atom.to_string()
    instructions = [%{id: id, func: func, idx: idx, op: op} | instructions]

    defs =
      if marker?(instr) do
        defs
      else
        Enum.reduce(Instr.defs(instr), defs, fn register, defs ->
          [%{id: id, reg: Emit.spell_operand(register)} | defs]
        end)
      end

    function(rest, idx + 1, func, first, {instructions, defs})
  end

  defp marker?({:line, _marker}), do: true
  defp marker?({:debug_line, _kind, _ref, _index, _live}), do: true
  defp marker?(_instr), do: false

  defp put(typed, _relation, []), do: typed
  defp put(typed, relation, rows), do: Map.put(typed, relation, rows)
end
