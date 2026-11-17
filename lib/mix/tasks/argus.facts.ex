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
          extractors: for(name <- Keyword.get_values(opts, :extractor), do: extractor!(name))
        )

      _ ->
        Mix.raise(@usage)
    end
  end

  def run(_args), do: Mix.raise(@usage)

  # An extractor that is not one would declare nothing, and its valued
  # relations would be compared as ids with no word of it: a name
  # mistyped is refused here.
  defp extractor!(name) do
    module = Module.concat([name])

    cond do
      not Code.ensure_loaded?(module) ->
        Mix.raise(
          "argus: --extractor #{name}: no module #{inspect(module)} is compiled in this project"
        )

      not function_exported?(module, :declarations, 0) ->
        Mix.raise(
          "argus: --extractor #{name}: #{inspect(module)} declares no relations of its own " <>
            "(`declarations/0`, `Argus.Extractor`)"
        )

      true ->
        module
    end
  end

  defp renaming(nil), do: %{}

  # The file is the caller's Elixir, evaluated: whatever it raises (it
  # does not parse, it calls what is not there, its value is no
  # renaming) is the file's fault, said with the file's name.
  defp renaming(path) do
    Argus.Values.Renaming.read!(Path.expand(path))
  rescue
    error ->
      Mix.raise("argus: the renaming #{path} cannot be read: " <> Exception.message(error))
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

      {:error, {:given_relation, names}} ->
        Mix.raise(
          "argus: #{Enum.join(names, ", ")}: a given relation is read for the values its " <>
            "rows stand for, and is not compared; name the relations that hold the values"
        )

      {:error, {:undeclared, why}} ->
        Mix.raise("argus: the extractors' declarations cannot be read: #{why}")

      {:error, {:not_a_renaming, why}} ->
        Mix.raise("argus: #{why}")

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
