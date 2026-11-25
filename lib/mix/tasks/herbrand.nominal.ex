defmodule Mix.Tasks.Herbrand.Nominal do
  @shortdoc "Infers the nominal types of a project's derived columns"

  @moduledoc """
  Reads every Herbrand program of the project together and works out
  which nominal subtype each derived column holds
  (`Herbrand.Nominal.infer/1`).

      mix herbrand.nominal           # report
      mix herbrand.nominal --write   # and rewrite the declarations

  The report lists the columns one subtype reaches (with `--write`, each
  such column's type is replaced in its declaration, that token and
  nothing else, and the files are formatted), then the candidate
  defects: a column two subtypes reach, each with a rule through which
  it arrives, and a column of one subtype that a rule joins against
  another. Those are left as they are for a person to judge. It ends
  with what stayed untyped and why.

  The report is of the columns the project's own sources declare. Its
  programs may include rule modules of a dependency, which are read
  with them, since a value is followed through every rule; what the
  inference finds in the dependency's columns is the dependency's to
  judge, and is left out, with a line that says how many columns were.

  Run it when a schema's types change. A run on rules it has already
  typed reports nothing to type.

  Documented, not promised, as `Herbrand.Nominal` is.
  """

  use Mix.Task

  alias Herbrand.Link
  alias Herbrand.Nominal

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [write: :boolean])
    Mix.Task.run("compile")

    whole = programs() |> Enum.map(&Link.trace!/1) |> Nominal.infer()
    report = Nominal.of(whole, fn {file, _line} -> own_source?(file) end)
    print(report)

    case columns(whole) - columns(report) do
      0 ->
        :ok

      elsewhere ->
        info("\nLeft out: #{elsewhere} columns declared outside this project's sources.")
    end

    if Keyword.get(opts, :write, false), do: write(report.typed)
  end

  # The entry module of each program module of the project.
  defp programs do
    app = Mix.Project.config()[:app]
    Application.load(app)

    for module <- Application.spec(app, :modules) || [],
        Code.ensure_loaded?(module),
        function_exported?(module, :__herbrand_program__, 0),
        do: module.__herbrand_program__().entry
  end

  defp print(report) do
    typed(report.typed)
    mixed(report.mixed)
    joined(report.joined, report.crossed)
    left(report.left)
  end

  # How many columns a report is of.
  defp columns(report) do
    left = report.left |> Map.values() |> Enum.map(&length/1) |> Enum.sum()

    length(report.typed) + length(report.mixed) + length(report.joined) +
      length(report.crossed) + left
  end

  defp info(text), do: Mix.shell().info(text)
  defp at({file, line}), do: "#{file}:#{line}"
  defp places(column), do: Enum.map_join(column.sites, ", ", fn {site, _field} -> at(site) end)

  defp typed(typed) do
    info("Typed (#{length(typed)}):")

    for {type, of_type} <- Enum.group_by(typed, & &1.type) do
      info("  #{type}: #{length(of_type)}")
    end

    for %{column: column, type: type, by: by} <- typed do
      how = if by == :join, do: " (by what it is joined with)", else: ""
      info("  #{column.name}: #{type}#{how}  #{places(column)}")
    end
  end

  defp mixed(mixed) do
    info("\nCandidate defects: two or more subtypes reach one column (#{length(mixed)}):")

    for %{column: column, arrivals: arrivals, instances: instances, generic: generic} <- mixed do
      note = if generic, do: " (one subtype in each instance of its component)", else: ""
      info("  #{column.name}#{note}  #{places(column)}")
      for w <- arrivals, do: info("    #{w.type} from #{w.from} at #{at(w.at)}")

      for {instance, types} <- instances, instance != nil do
        info("    in #{instance}: #{Enum.join(types, ", ")}")
      end
    end
  end

  defp joined(joined, crossed) do
    info("\nCandidate defects: a column of one subtype joined with another (#{length(joined)}):")

    for %{column: column, type: type, with: w, var: var} <- joined do
      info("  #{column.name} is #{type}  #{places(column)}")
      info("    `#{var}` meets #{w.type} (#{w.from}) at #{at(w.at)}")
    end

    info("\nNo subtype reaches these, and they are joined with two (#{length(crossed)}):")

    for %{column: column, with: with} <- crossed do
      info("  #{column.name}  #{places(column)}")
      for w <- with, do: info("    #{w.type} (#{w.from}) at #{at(w.at)}")
    end
  end

  defp left(left) do
    info("\nLeft as declared:")
    roots = left.none |> Enum.frequencies_by(& &1.root) |> Enum.sort()
    by_root = Enum.map_join(roots, ", ", fn {root, count} -> "#{count} #{root}" end)
    info("  no subtype reaches it: #{length(left.none)} (#{by_root})")

    for {why, title} <- [
          built: "one subtype and values an expression builds",
          plain: "one subtype and values of a column given as the parent type",
          unvouched: "one subtype, through a column that stays untyped"
        ] do
      columns = Map.fetch!(left, why)
      info("  #{title}: #{length(columns)}")

      for %{column: column, at: where, from: from} <- columns do
        via = if from, do: " (#{from})", else: ""
        info("    #{column.name}  #{places(column)}  at #{where && at(where)}#{via}")
      end

      # The columns that most often stand in the way.
      for {from, count} <- Enum.sort_by(Enum.frequencies_by(columns, & &1.from), &(-elem(&1, 1))),
          from != nil,
          count >= 5 do
        info("    #{count} of them through #{from}")
      end
    end
  end

  defp write(typed) do
    edits =
      for %{column: column, type: type} <- typed,
          {{file, line}, field} <- column.sites,
          do: {file, {line, field, type}}

    # Only the project's own sources are rewritten: a program may include
    # rule modules of a dependency, whose declarations are its own
    # project's to change.
    {own, foreign} =
      edits
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.split_with(fn {file, _edits} -> own_source?(file) end)

    for {file, _edits} <- Enum.sort(foreign) do
      Mix.shell().info("Left as it is, since it is no source of this project: #{file}")
    end

    files =
      for {file, edits} <- own do
        File.write!(file, Nominal.retype(File.read!(file), edits))
        file
      end

    if files != [] do
      Mix.Task.run("format", files)
      Mix.shell().info("\nRewrote #{length(files)} files.")
    end
  end

  # Whether a file is under one of the directories the project compiles.
  defp own_source?(file) do
    path = Path.expand(file)

    Mix.Project.config()
    |> Keyword.get(:elixirc_paths, ["lib"])
    |> Enum.any?(fn dir ->
      root = Path.expand(dir)
      path == root or String.starts_with?(path, root <> "/")
    end)
  end
end
