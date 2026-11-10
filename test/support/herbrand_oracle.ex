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

  @doc "Whether `Herbrand.Check` accepts the program: `:accept`, or `{:reject, errors}`."
  @spec herbrand(Linked.t() | IR.Program.t()) :: :accept | {:reject, [String.t()]}
  def herbrand(program) do
    case Enum.filter(Check.check(program), &(&1.severity == :error)) do
      [] -> :accept
      errors -> {:reject, Enum.map(errors, &"#{&1.code} #{&1.message}")}
    end
  end

  @doc """
  `:agree`, or how the two verdicts on a program differ, in words a
  failing test can show.
  """
  @spec compare(Path.t(), Linked.t() | IR.Program.t(), Path.t()) :: :agree | String.t()
  def compare(tool, program, path) do
    ir = if is_struct(program, Linked), do: program.program, else: program

    case {flowlog(tool, ir, path), herbrand(program)} do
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
