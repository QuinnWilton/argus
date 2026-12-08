defmodule Herbrand.Test.Oracle do
  @moduledoc """
  FlowLog's verdict on a program, for tests that hold `Herbrand.Check`
  to it: the program is written as FlowLog text and given to argus's
  FlowLog tool (`inspect`), which parses it, checks its types, validates
  and plans it, and says whether an engine could host it.
  """

  alias Herbrand.Check
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link.Linked

  @doc "The FlowLog tool's path. Building the toolchain is the suite's (`test_helper.exs`)."
  @spec tool() :: Path.t()
  def tool do
    {:ok, toolchain} = Argus.FlowLog.toolchain()
    Argus.FlowLog.Toolchain.tool(toolchain)
  end

  @doc """
  Whether FlowLog accepts the program, written to `path` first: `:accept`,
  or `{:reject, diagnostic}` with what it said.
  """
  @spec flowlog(Path.t(), IR.Program.t() | String.t(), Path.t()) ::
          :accept | {:reject, String.t()}
  def flowlog(tool, %IR.Program{} = program, path), do: flowlog(tool, Emit.emit(program), path)

  def flowlog(tool, text, path) when is_binary(text) do
    File.write!(path, text)

    case System.cmd(tool, ["inspect", path], stderr_to_stdout: true) do
      {_manifest, 0} ->
        :accept

      {output, _status} ->
        case :json.decode(output) do
          %{"ok" => false, "diagnostic" => diagnostic} -> {:reject, diagnostic}
        end
    end
  end

  # The errors that are Herbrand's own: FlowLog accepts a lattice value
  # read in its recursion in a way that is not monotone, and may then
  # not terminate; and it drops unread a rule a comparison of constants
  # makes impossible, whatever the rule leaves unbound.
  @own ~w[H0703 H0614]

  @doc """
  Whether `Herbrand.Check` finds an error FlowLog would: `:accept`, or
  `{:reject, errors}`. An error that is Herbrand's own, of a program
  FlowLog accepts, is no verdict of FlowLog's and is left out.
  """
  @spec herbrand(Linked.t() | IR.Program.t()) :: :accept | {:reject, [String.t()]}
  def herbrand(program) do
    case Enum.filter(Check.diagnostics(program), &(&1.severity == :error and &1.code not in @own)) do
      [] -> :accept
      errors -> {:reject, Enum.map(errors, &"#{&1.code} #{&1.message}")}
    end
  end

  # The program lowered for FlowLog, where the check accepts it and its
  # elaboration holds a cast that widens an integer. `nil` otherwise.
  defp widened(program) do
    with {:ok, elaborated} <- Check.elaborate(program, interface: false),
         true <- Herbrand.Pass.Widen.used?(elaborated.program) do
      Herbrand.Pass.lower(elaborated, :flowlog).program
    else
      _as_written -> nil
    end
  end

  # FlowLog reads `match(a, b)` as its string test whatever relation is
  # so named, so its verdict on a program with one is a verdict on
  # another program: it may accept it, or refuse it for what the test
  # lacks.
  @misread ~w[H1304]

  @doc """
  `:agree`, or how the two verdicts on a program differ, in words a
  failing test can show. A program whose text FlowLog reads as another
  program (`H1304`) has no verdict of FlowLog's to differ from.

  Herbrand lets two integer types meet where FlowLog's text asks for a
  conversion, which lowering writes. A program the check accepts that
  holds such a place is given to FlowLog lowered, as an engine would be
  given it; any other is given as it is written.
  """
  @spec compare(Path.t(), Linked.t() | IR.Program.t(), Path.t()) :: :agree | String.t()
  def compare(tool, program, path) do
    ir = if is_struct(program, Linked), do: program.program, else: program

    misread? =
      Enum.any?(Check.diagnostics(program), &(&1.severity == :error and &1.code in @misread))

    case {flowlog(tool, widened(program) || ir, path), herbrand(program)} do
      _misread when misread? ->
        :agree

      {:accept, :accept} ->
        :agree

      {{:reject, _diagnostic}, {:reject, _errors}} ->
        :agree

      {:accept, {:reject, errors}} ->
        "FlowLog accepts #{path} and Herbrand reports:\n  " <> Enum.join(errors, "\n  ")

      {{:reject, diagnostic}, :accept} ->
        "Herbrand accepts #{path} and FlowLog reports:\n" <> diagnostic
    end
  end
end
