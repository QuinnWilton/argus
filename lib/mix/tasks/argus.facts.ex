defmodule Mix.Tasks.Argus.Facts do
  @shortdoc "Compares two facts directories, relation by relation"

  @moduledoc """
  Compares the facts of two directories (`Argus.Facts.Diff`): each
  relation as a set of rows.

      mix argus.facts diff A B              # every relation either holds
      mix argus.facts diff A B --only REL   # these relations (repeatable)

  Prints the relations whose rows differ, each with the first few rows
  only one side holds, and exits 1 when any does. A relation only one
  directory has a file for is not compared: it is listed apart, with
  its rows, so that a change that writes new relations reads as that.
  A is the facts before and B the facts after: a relation with rows
  that only A holds is rows lost, and exits 1 too.

  It is the gate of a change to extraction that must not move a row:
  write the facts before (`mix argus.flowlog facts`, or
  `Argus.Pipeline.run/3`) and after, and compare.
  """

  use Mix.Task

  alias Argus.Facts.Diff

  @usage "usage: mix argus.facts diff A B [--only RELATION]..."

  @impl Mix.Task
  def run(["diff" | args]) do
    case OptionParser.parse(args, strict: [only: :keep]) do
      {opts, [left, right], []} -> diff(left, right, Keyword.get_values(opts, :only))
      _ -> Mix.raise(@usage)
    end
  end

  def run(_args), do: Mix.raise(@usage)

  defp diff(left, right, only) do
    case Diff.compare(left, right, only: only) do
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

      {:error, {:read_failed, path, reason}} ->
        Mix.raise("argus: cannot read #{path} (#{:file.format_error(reason)})")
    end
  end

  defp info(line), do: Mix.shell().info(line)
end
