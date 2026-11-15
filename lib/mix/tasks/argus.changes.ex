defmodule Mix.Tasks.Argus.Changes do
  @shortdoc "Reports the programs whose plan, inputs or outputs moved since a commit"

  @moduledoc """
  Prints what moved in argus's programs since a recorded state
  (`Argus.Changes`): the programs whose plan changed, and the relations
  each reads or writes that were added, removed or reshaped.

      mix argus.changes              # since the nearest commit with a recorded state
      mix argus.changes --base REV   # since the state recorded for a commit

  It is a report, read by a person, and it exits 0 whatever moved. A
  change that means to move nothing expects `no program moved`; a change
  to a rule expects its own programs, and any other program listed is the
  reach it did not intend.

  A run in a tree with nothing uncommitted records the state for its
  commit, so the usual flow needs no step of its own: run it on the
  commit a branch starts from (or on any commit before the change), and
  again after. Without `--base` the base is the nearest ancestor of
  `HEAD` that has a state (`HEAD` itself when the tree has uncommitted
  changes). With no such commit the run records and says so.
  """

  use Mix.Task

  alias Argus.Changes
  alias Argus.Corpus.Baseline

  @usage "usage: mix argus.changes [--base REV]"

  # How far back the nearest recorded ancestor is looked for.
  @ancestors 500

  @impl Mix.Task
  def run(args) do
    {opts, rest, invalid} = OptionParser.parse(args, strict: [base: :string])
    if rest != [] or invalid != [], do: Mix.raise(@usage)
    Mix.Task.run("app.config")

    state =
      case Changes.current() do
        {:ok, state} -> state
        {:error, why} -> Mix.raise("argus: " <> Argus.FlowLog.describe_error(why))
      end

    head = Baseline.commit()

    with {:ok, sha} <- head do
      Changes.record!(sha, state)
      Mix.shell().info("recorded #{short(sha)}")
    end

    case base(Keyword.get(opts, :base), head) do
      {:ok, sha, base} ->
        Mix.shell().info("since #{short(sha)}:")
        Mix.shell().info(String.trim_trailing(Changes.render(Changes.diff(base, state))))

      {:error, why} ->
        Mix.shell().info(why)
    end
  end

  defp base(nil, head) do
    skip = if match?({:ok, _sha}, head), do: 1, else: 0

    found =
      ["rev-list", "--skip=#{skip}", "--max-count=#{@ancestors}", "HEAD"]
      |> git()
      |> String.split("\n", trim: true)
      |> Enum.find_value(fn sha ->
        case Changes.recorded(sha) do
          {:ok, state} -> {:ok, sha, state}
          :error -> nil
        end
      end)

    found ||
      {:error, "no ancestor of HEAD has a recorded state: run this on the commit to compare with"}
  end

  defp base(rev, _head) do
    sha = Baseline.resolve!(rev)

    case Changes.recorded(sha) do
      {:ok, state} ->
        {:ok, sha, state}

      :error ->
        {:error,
         "no state is recorded for #{rev} (#{short(sha)}): run `mix argus.changes` " <>
           "in a clean checkout of it"}
    end
  rescue
    error in Argus.Corpus.BaselineError -> Mix.raise("argus: " <> Exception.message(error))
  end

  defp git(args) do
    case System.cmd("git", ["-C", Argus.Corpus.source_root() | args], stderr_to_stdout: true) do
      {out, 0} -> out
      {out, _status} -> Mix.raise("argus: git says: #{String.trim(out)}")
    end
  end

  defp short(sha), do: binary_part(sha, 0, 8)
end
