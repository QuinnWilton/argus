defmodule Mix.Tasks.Argus.Facts do
  @shortdoc "Compares two facts directories, relation by relation"

  @moduledoc """
  Compares the facts of two directories (`Argus.Facts.Diff`): each
  relation as a set of rows.

      mix argus.facts diff A B              # every relation either holds
      mix argus.facts diff A B --only REL   # these relations (repeatable)
      mix argus.facts diff A B --renaming FILE [--extractor MODULE]...

  Prints the relations whose rows differ, each with the first few rows
  only one side holds, and exits 1 when any does. A relation only one
  directory has a file for is not compared: it is listed apart, with
  its rows, so that a change that writes new relations reads as that.
  A is the facts before and B the facts after: a relation with rows
  that only A holds is rows lost, and exits 1 too.

  It is the gate of a change to extraction that must not move a row:
  write the facts before (`mix argus.flowlog facts`, or
  `Argus.Pipeline.run/3`) and after, and compare.

  A relation that holds union values is compared as the values spell,
  not as their ids (`Argus.Facts.Diff`, "Values"). `--renaming FILE`
  names a file of Elixir that evaluates to how each type's values are
  spelled (`Argus.Values.Renaming`): the gate of a change that makes a
  column a value's, whose rows are to be equal to the rows before once
  the values are spelled as those rows spelled them. A relation whose
  rows are not as wide in one directory as in the other (two columns
  became one value's) is read by the renaming where it says how, and is
  listed either way. `--extractor
  MODULE` (repeatable) names an extractor whose own relations and types
  the directories hold.
  """

  use Mix.Task

  alias Argus.Facts.Diff

  @usage "usage: mix argus.facts diff A B [--only RELATION]... [--renaming FILE] " <>
           "[--extractor MODULE]..."

  @impl Mix.Task
  def run(["diff" | args]) do
    switches = [only: :keep, renaming: :string, extractor: :keep]

    case OptionParser.parse(args, strict: switches) do
      {opts, [left, right], []} ->
        if opts[:extractor], do: Mix.Task.run("app.config")

        diff(left, right,
          only: Keyword.get_values(opts, :only),
          renaming: renaming(opts[:renaming]),
          extractors: for(name <- Keyword.get_values(opts, :extractor), do: Module.concat([name]))
        )

      _ ->
        Mix.raise(@usage)
    end
  end

  def run(_args), do: Mix.raise(@usage)

  defp renaming(nil), do: %{}

  defp renaming(path) do
    Argus.Values.Renaming.read!(Path.expand(path))
  rescue
    error in [ArgumentError, Code.LoadError] -> Mix.raise("argus: " <> Exception.message(error))
  end

  defp diff(left, right, opts) do
    case Diff.compare(left, right, opts) do
      {:ok, result} ->
        result |> Diff.render(left, right) |> Enum.each(&info/1)

        if result.differing != [],
          do: Mix.raise("argus: #{length(result.differing)} relation(s) differ")

        case Diff.lost(result) do
          [] ->
            :ok

          lost ->
            Mix.raise(
              "argus: #{length(lost)} relation(s) with rows only in the first directory " <>
                "(#{Enum.join(lost, ", ")})"
            )
        end

      {:error, {:not_a_facts_directory, dir, reason}} ->
        Mix.raise("argus: #{dir} is not a facts directory (#{:file.format_error(reason)})")

      {:error, {:no_such_relation, names}} ->
        Mix.raise("argus: neither directory holds #{Enum.join(names, ", ")}")

      {:error, {:values_collide, dir, why}} ->
        Mix.raise("argus: the values of #{dir} cannot be read: #{why}")

      {:error, {:unspelled, relation, why}} ->
        Mix.raise("argus: the values of #{relation} cannot be spelled: #{why}")

      {:error, {:read_failed, path, reason}} ->
        Mix.raise("argus: cannot read #{path} (#{:file.format_error(reason)})")
    end
  end

  defp info(line), do: Mix.shell().info(line)
end
