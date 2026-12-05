defmodule Argus.Transcript do
  @moduledoc false

  # What a BEAM file says, restated and nothing decided: a module's
  # functions as instructions in a shape that does not depend on the rest
  # of the module, with its exports, attributes and imports.
  #
  # Transcription is the step before any analysis. It makes two things
  # uniform, because they decide what every later row is named by:
  #
  #   * each function is *canonical* (`Argus.Transcript.Function`): its
  #     labels are numbered from 1 inside it, its line markers are ranks
  #     among its own lines, and a closure's target is the function it
  #     names. Editing one function then changes no other function's
  #     transcript;
  #   * operands have positions that do not depend on the shape an
  #     instruction was printed in (`Argus.Transcript.Layout`).
  #
  # Which operand is a definition, which label a branch, what a call
  # calls: none of that is transcription.
  #
  # The transcript is built in argus until `beam_spy` can carry it. Its
  # modules read nothing else of argus (a test holds that), so the move
  # is a move.

  alias Argus.Transcript.Function

  @typedoc """
  A module as `BeamSpy.BeamFile.disassemble/1` gives it, with its imports
  and its Line-chunk table (reference to source line) when the caller
  read them.
  """
  @type disassembly :: %{
          required(:module) => module(),
          required(:functions) => [Function.disassembled()],
          optional(:exports) => list(),
          optional(:attributes) => keyword(),
          optional(:imports) => list(),
          optional(:line_table) => %{optional(pos_integer()) => non_neg_integer()},
          optional(any()) => any()
        }

  @typedoc "A module's transcript."
  @type t :: %__MODULE__{
          module: module(),
          functions: [Function.t()],
          exports: list(),
          attributes: keyword(),
          imports: list()
        }

  @enforce_keys [:module, :functions]
  defstruct [:module, :functions, exports: [], attributes: [], imports: []]

  @doc """
  The transcript of a disassembled module: every function canonical, in
  the module's order.
  """
  @spec new(disassembly()) :: t()
  def new(%{module: module, functions: functions} = disassembly) do
    entries = Function.entries(disassembly)
    line_table = Map.get(disassembly, :line_table, %{})
    exported = MapSet.new(Map.get(disassembly, :exports, []), &export_key/1)

    %__MODULE__{
      module: module,
      functions:
        for {:function, name, arity, _entry, _instructions} = function <- functions do
          function = Function.canonical(module, function, line_table, entries)
          %{function | exported?: MapSet.member?(exported, {name, arity})}
        end,
      exports: Map.get(disassembly, :exports, []),
      attributes: Map.get(disassembly, :attributes, []),
      imports: Map.get(disassembly, :imports, [])
    }
  end

  @doc "The function of a transcript with this name and arity, or nil."
  @spec function(t(), atom(), arity()) :: Function.t() | nil
  def function(%__MODULE__{functions: functions}, name, arity) do
    Enum.find(functions, &(&1.name == name and &1.arity == arity))
  end

  # An export as `:beam_disasm` lists it, and as `:beam_lib` does.
  defp export_key({name, arity, _label}), do: {name, arity}
  defp export_key({:atom, name, arity, _label}), do: {name, arity}
end
