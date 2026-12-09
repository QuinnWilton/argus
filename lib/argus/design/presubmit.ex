if Code.ensure_loaded?(Presubmit.RuleSet) do
  defmodule Argus.Design.Presubmit do
    @moduledoc """
    The design ratchet as a presubmit rule (`Argus.Design.Ratchet`): a
    commit that changes the program's code may add no design finding
    the project's baseline does not list.

        # .presubmit.exs
        [
          {Argus.Design.Presubmit, baseline: ".argus/design.baseline"}
        ]

    The review's options are the project's (`design:` in its argus
    configuration, `Argus.Config`); the rule set's own options say
    otherwise for the rule (`baseline:`, `consumers:`, `kind:`).

    The rule compiles the project and reviews the build, so it reads the
    working tree as compiled: where the commit is part of what the tree
    holds, the review is of more than the commit. It is skipped for a change that
    touches no `.ex` or `.erl` file.

    Compiled only where presubmit is a dependency of the build, which
    argus's is optionally.
    """

    use Presubmit.RuleSet,
      description: "argus design ratchet: no design finding the baseline does not list"

    alias Argus.Design.Ratchet

    rule :design_ratchet, "no design finding beyond the baseline", fn commit, opts ->
      __MODULE__.check(commit, opts)
    end

    @doc false
    @spec check(Presubmit.Commit.t(), keyword()) :: :ok | {:skip, String.t()}
    def check(commit, opts) do
      with {:ok, result, root} <- review(commit, opts) do
        baseline = result.baseline_path

        case Ratchet.check(result.rows, Map.keys(result.baseline)) do
          %{new: []} ->
            :ok

          %{new: new} ->
            raise Presubmit.Violation,
              message:
                "#{length(new)} design findings #{Path.relative_to(baseline, root)} does not list: " <>
                  Enum.join(new, "; ") <>
                  ". Fix them, or add them with `mix argus.design . --update-baseline` " <>
                  "(the report: #{result.report})"
        end
      end
    end

    defp review(commit, opts) do
      if Enum.any?(commit.changes, &String.ends_with?(&1.path, [".ex", ".erl"])) do
        root = commit.repo || File.cwd!()
        {:ok, run_review(root, opts), root}
      else
        {:skip, "the change touches no .ex or .erl file"}
      end
    end

    defp run_review(root, opts) do
      Mix.Task.run("compile", [])
      project = Argus.Design.project(root, env: to_string(Mix.env()))

      Argus.Design.run(
        project,
        Path.join([root, "_build", "argus_design"]),
        Keyword.take(opts, [:baseline, :consumers, :kind])
      )
    end
  end
end
