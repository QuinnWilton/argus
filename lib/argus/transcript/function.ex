defmodule Argus.Transcript.Function do
  @moduledoc """
  One function of a transcript, independent of module-wide compiler
  numbering.

  Branch labels are numbered from 1 in the order the function defines
  them, and its entry label with them, and `labels` gives each the
  label the BEAM file numbers it as (`file_label/2`): what a reader that
  holds the file's own disassembly joins by. A closure keeps the function it
  names and its captures; the loader's lambda index and the module
  checksum are zeroed. A line marker holds the rank of its source line
  among the function's own lines (0 for no location), so markers keep
  their positions, their equality and their order, and `lines` gives each
  rank its source line back.

  This is an analysis representation, not bytecode that can be executed.
  Literal payloads are never rewritten.
  """

  @typedoc "A function as `:beam_disasm` prints it."
  @type disassembled :: {:function, atom(), arity(), non_neg_integer(), [instr()]}

  @typedoc "An instruction: a tuple led by its opcode, or a bare opcode."
  @type instr :: tuple() | atom()

  @typedoc """
  A canonical function: `entry` its entry label, `lines` the source line
  of each line rank its markers hold, `labels` the BEAM file's label of
  each label it defines, `exported?` whether the module exports it.

  `lines` and `labels` say where the function stands in its file and
  among its module's functions. They are no part of what it is: two
  functions alike but for them are one function, moved.
  """
  @type t :: %__MODULE__{
          module: module(),
          name: atom(),
          arity: arity(),
          entry: non_neg_integer(),
          instructions: [instr()],
          lines: %{optional(pos_integer()) => non_neg_integer()},
          labels: %{optional(pos_integer()) => non_neg_integer()},
          exported?: boolean()
        }

  @enforce_keys [:module, :name, :arity, :entry, :instructions]
  defstruct [
    :module,
    :name,
    :arity,
    :entry,
    :instructions,
    lines: %{},
    labels: %{},
    exported?: false
  ]

  @doc """
  Each function's entry label and the function it enters, over a
  disassembled module: what resolves a closure's label to its target.
  """
  @spec entries(%{
          required(:module) => module(),
          required(:functions) => [disassembled()],
          optional(any()) => any()
        }) ::
          %{optional(non_neg_integer()) => {module(), atom(), arity()}}
  def entries(%{module: module, functions: functions}) do
    Map.new(functions, fn {:function, name, arity, entry, _instructions} ->
      {entry, {module, name, arity}}
    end)
  end

  @doc """
  The canonical function of a disassembled one. `line_table` is the
  module's Line-chunk table (`marker_line/2`), `entries` its entry labels
  (`entries/1`).

  A function holding a label operand this module does not know (a shape
  a new compiler prints) keeps its compiler numbering: it costs reuse,
  not the function.
  """
  @spec canonical(module(), disassembled(), map(), map()) :: t()
  def canonical(module, {:function, _, _, _, _} = original, line_table, entries) do
    {{:function, name, arity, entry, instructions}, lines} = relative_lines(original, line_table)
    {entry, instructions, labels} = renumbered(entry, instructions, entries)

    %__MODULE__{
      module: module,
      name: name,
      arity: arity,
      entry: entry,
      instructions: instructions,
      lines: lines,
      labels: labels
    }
  end

  defp renumbered(entry, instructions, entries) do
    defined =
      Enum.flat_map(instructions, fn
        {:label, label} -> [label]
        _ -> []
      end)

    labels = defined |> Enum.with_index(1) |> Map.new() |> Map.put(0, 0)

    {Map.fetch!(labels, entry),
     Enum.map(instructions, &(&1 |> closure(entries) |> remap(labels))),
     defined |> Enum.with_index(1) |> Map.new(fn {file, own} -> {own, file} end)}
  rescue
    # Unknown label-bearing operands retain their original numbering. A new
    # compiler shape can cost reuse without making the function unanalyzable.
    KeyError ->
      kept =
        for {:label, label} <- instructions, into: %{}, do: {label, label}

      {entry, instructions, kept}
  end

  @doc """
  The label the BEAM file numbers the function's `label` as: the `N` of
  the `{:label, N}` and `{:f, N}` the file's own disassembly prints.
  Nil for a label the function does not define (0, "no label", among
  them).

  Every label argus writes is the function's own (the `label` columns of
  `label_at`, `jump`, `branch`, `select_branch` and `function_entry`,
  and `Argus.Cfg.Block`'s), so that a function's facts are the same
  wherever it stands in its module. This is the way back, for a reader
  that shows the file's disassembly beside them.

      iex> function =
      ...>   Argus.Transcript.Function.canonical(
      ...>     Demo,
      ...>     {:function, :run, 0, 12, [{:label, 11}, {:label, 12}, {:jump, {:f, 11}}]},
      ...>     %{},
      ...>     %{}
      ...>   )
      iex> function.instructions
      [{:label, 1}, {:label, 2}, {:jump, {:f, 1}}]
      iex> Argus.Transcript.Function.file_label(function, 2)
      12
      iex> Argus.Transcript.Function.file_label(function, 0)
      nil
  """
  @spec file_label(t(), non_neg_integer()) :: non_neg_integer() | nil
  def file_label(%__MODULE__{labels: labels}, label) when is_integer(label),
    do: Map.get(labels, label)

  @doc """
  A function taken as it is given, with no renumbering: for a caller
  that holds one already canonical, or one built by hand.
  """
  @spec from_disassembled(module(), disassembled(), map()) :: t()
  def from_disassembled(module, {:function, name, arity, entry, instructions}, lines \\ %{}) do
    %__MODULE__{
      module: module,
      name: name,
      arity: arity,
      entry: entry,
      instructions: instructions,
      lines: lines,
      # Taken as given: each label is the one it was handed as.
      labels: for({:label, label} <- instructions, into: %{}, do: {label, label})
    }
  end

  @doc "The function in the tuple shape `:beam_disasm` prints one in."
  @spec to_disassembled(t()) :: disassembled()
  def to_disassembled(%__MODULE__{} = function) do
    {:function, function.name, function.arity, function.entry, function.instructions}
  end

  @doc """
  The line table under which the function's markers read as their own
  ranks: what a reader takes when it must not depend on where in its
  file the function stands.
  """
  @spec ranks(t()) :: %{optional(pos_integer()) => pos_integer()}
  def ranks(%__MODULE__{lines: lines}), do: Map.new(lines, fn {rank, _line} -> {rank, rank} end)

  @doc """
  The source line a line marker names: a reference into the Line chunk,
  looked up in `line_table` (OTP 28's `beam_disasm` leaves a `line`
  marker's reference as it is, and every release a `debug_line`'s), or
  the location OTP 29's resolves a `line` marker to
  (`[{:location, file, line}]`). Nil for no location (reference 0, or
  `[]`) and for a reference the table does not hold.
  """
  @spec marker_line(non_neg_integer() | list(), %{optional(pos_integer()) => non_neg_integer()}) ::
          non_neg_integer() | nil
  def marker_line(ref, line_table) when is_integer(ref), do: Map.get(line_table, ref)
  def marker_line([{:location, _file, line} | _], _line_table) when is_integer(line), do: line
  def marker_line(_no_location, _line_table), do: nil

  defp relative_lines({:function, name, arity, entry, instructions}, line_table) do
    ranks =
      instructions
      |> Enum.map(&source_line(&1, line_table))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.with_index(1)
      |> Map.new()

    instructions = Enum.map(instructions, &location(&1, line_table, ranks))
    function = {:function, name, arity, entry, instructions}
    {function, Map.new(ranks, fn {line, rank} -> {rank, line} end)}
  end

  defp source_line({:line, marker}, table), do: marker_line(marker, table)
  defp source_line({:debug_line, _, marker, _, _}, table), do: marker_line(marker, table)
  defp source_line(_, _), do: nil

  defp location({:line, _} = instruction, table, ranks),
    do: {:line, Map.get(ranks, source_line(instruction, table), 0)}

  defp location({:debug_line, kind, _, _index, live} = instruction, table, ranks),
    do: {:debug_line, kind, Map.get(ranks, source_line(instruction, table), 0), 0, live}

  defp location(instruction, _, _), do: instruction

  defp closure({:make_fun3, target, _index, _uniq, dst, env}, entries),
    do: {:make_fun3, target(target, entries), 0, 0, dst, env}

  defp closure({:make_fun2, target, _index, _uniq, free}, entries),
    do: {:make_fun2, target(target, entries), 0, 0, free}

  # OTP resolves this type hint to the target's entry label, which can belong
  # to another function. It is not a control-flow branch in this function.
  defp closure({:call_fun2, {:f, label}, arity, fun}, entries),
    do: {:call_fun2, {:function, Map.fetch!(entries, label)}, arity, fun}

  defp closure(instruction, _), do: instruction

  defp target({:f, label}, entries), do: Map.fetch!(entries, label)
  defp target(mfa, _), do: mfa

  defp remap({:literal, _} = literal, _), do: literal

  defp remap({kind, label}, labels) when kind in [:label, :f],
    do: {kind, Map.fetch!(labels, label)}

  defp remap(tuple, labels) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> Enum.map(&remap(&1, labels)) |> List.to_tuple()

  defp remap([head | tail], labels), do: [remap(head, labels) | remap(tail, labels)]
  defp remap(value, _), do: value
end
