defmodule Mix.Tasks.Argus.Coverage do
  @shortdoc "Reports which whole rules a mutation run found held, and which survive"

  @moduledoc """
  Prints, for each analysis of a mutation run, what the run found of its
  whole rules (`Argus.Coverage`): how many a scenario holds, how many only
  the fixtures do, how many only a finding's detail does, and how many
  survive, with every surviving rule by file and line.

      ARGUS_MUTATE=races ARGUS_MUTATE_OUT=DIR mix test --only mutation
      mix argus.coverage DIR

  `DIR` is the directory the run wrote (`ARGUS_MUTATE_OUT`); the task reads
  each `<analysis>.tsv` there and solves nothing, so it answers at once and
  of a run made on another commit or machine.

  A whole rule that survives is a dead-rule candidate: with it dropped, no
  finding of any fixture module or scenario the run solved moves. Delete
  it, or write the scenario that needs it. A test of an intermediate
  relation's rows may still hold it: the run is of findings.

  It is a report, read by a person, and it exits 0 whatever survives. It
  fails when `DIR` holds no run or a file there is not a run's. A run
  narrowed by `ARGUS_MUTATE_ONLY` or `ARGUS_MUTATE_EVERY` wrote only the
  mutants it kept, and its files do not say so: the tallies are of what
  the files hold.
  """

  use Mix.Task

  alias Argus.Coverage

  @usage "usage: mix argus.coverage DIR"

  @impl Mix.Task
  def run(args) do
    dir =
      case OptionParser.parse(args, strict: []) do
        {[], [dir], []} -> dir
        _other -> Mix.raise(@usage)
      end

    if not File.dir?(dir), do: Mix.raise("argus: #{dir} is not a directory\n#{@usage}")

    files = Coverage.files(dir)

    if files == [] do
      Mix.raise(
        "argus: #{dir} holds no <analysis>.tsv: name the directory a mutation run wrote " <>
          "(ARGUS_MUTATE_OUT)"
      )
    end

    files
    |> Enum.map(&read!/1)
    |> Enum.map_join("\n", &Coverage.render/1)
    |> String.trim_trailing()
    |> Mix.shell().info()
  end

  defp read!(file) do
    case Coverage.read(file) do
      {:ok, coverage} -> coverage
      {:error, reason} -> Mix.raise("argus: cannot read #{file}: #{:file.format_error(reason)}")
    end
  rescue
    error in Coverage.ParseError -> Mix.raise("argus: " <> Exception.message(error))
  end
end
