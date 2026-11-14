defmodule Argus.Test.Rules do
  @moduledoc """
  A test's own program over argus's rule modules, solved on FlowLog.

  A test that asks what a library module derives writes a rule module
  (`Herbrand.Rules`) that includes the library as an analysis does,
  declares the relations it asks about and names them as outputs:

      defmodule MyTest.Rules do
        use Herbrand.Rules

        include Argus.Rules.Clientlib.Imports
        include Argus.Rules.Clientlib.Tables

        relation made(func: func_id)
        rule made(f), do: ets_new(func: f)
        output made
      end

  `run/3` solves it over a facts directory and answers every output's
  rows as text, as `Argus.FlowLog.run/3` does for a program's file; it
  is `Argus.FlowLog.write/3` and then `Argus.FlowLog.run/3`, the two
  calls a caller of argus makes for a program of their own. `write!/2`
  is the first alone, for a test that hands the program's path on
  (`{:custom, path}`).
  """

  @doc """
  The rows of every output of the program linked from `module`, solved
  over `facts_dir`: `Argus.FlowLog.run/3`'s answer and its options.
  """
  @spec run(module(), Path.t(), keyword()) :: {:ok, Argus.FlowLog.result()} | {:error, term()}
  def run(module, facts_dir, opts \\ []) when is_atom(module) do
    dir = Argus.Test.Files.tmp_dir!("argus_test_rules")
    Argus.FlowLog.run(facts_dir, write!(module, Path.join(dir, file(module))), opts)
  end

  @doc """
  Writes the program linked from `module` at `path` (and its sidecar
  beside it when it holds values), and answers `path`. `opts` are
  `Argus.FlowLog.write/3`'s.
  """
  @spec write!(module(), Path.t(), keyword()) :: Path.t()
  def write!(module, path, opts \\ []) when is_atom(module) do
    {:ok, ^path} = Argus.FlowLog.write(module, path, opts)
    path
  end

  @doc "A file name for `module`'s program: its last part, in snake case."
  @spec file(module()) :: String.t()
  def file(module), do: (module |> Module.split() |> List.last() |> Macro.underscore()) <> ".dl"
end
