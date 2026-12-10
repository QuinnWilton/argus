defmodule Argus.Design.Ratchet do
  @moduledoc """
  Holds a project's design findings where they are and lets them only
  fall: a baseline file lists the findings the project has, and a check
  fails on any finding the baseline does not list.

  The baseline is a text file, one finding a line, sorted, so a change
  that fixes findings shows them leaving in its diff, and a commit
  that adds one is refused until its author fixes it or writes it into
  the baseline where a reviewer sees it:

      mix argus.design . --update-baseline   # write .argus/design.baseline
      mix argus.design . --check             # fail on what it does not list

  A line names a finding by what stays when unrelated code moves: the
  kind and the function or module, never a line number or a count.

  A line may say why the finding is held, after ` # `:

      unused_export App.Ops.drain/0  # the operators' remote console calls it

  `--update-baseline` keeps each reason for as long as its finding
  stays, and the report lists the held findings with their reasons
  apart from the ones still to look at.
  """

  @default ".argus/design.baseline"

  @typedoc "The outcome of a check: what the baseline does not list, and what it lists that is gone."
  @type check :: %{new: [String.t()], fixed: [String.t()]}

  @doc "The baseline's path in a project when none is given."
  @spec default_path() :: String.t()
  def default_path, do: @default

  @doc "The lines that name the findings of a run's rows, sorted and unique."
  @spec lines(%{String.t() => [list()]}) :: [String.t()]
  def lines(rows) do
    rows
    |> Enum.flat_map(fn {relation, rows} -> Enum.flat_map(rows, &line(relation, &1)) end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "The line that names one row's finding, or nil for a relation the ratchet does not hold."
  @spec key(String.t(), list()) :: String.t() | nil
  def key(relation, row), do: relation |> line(row) |> List.first()

  defp line("unused_export", [f]), do: ["unused_export #{func(f)}"]
  defp line("private_candidate", [f, _templates]), do: ["private_candidate #{func(f)}"]
  # A helper its module calls that tests also reach is an observation of
  # how it is tested, not a defect: the report shows it, the ratchet
  # does not hold it.
  defp line("test_only_export", [f, 0]), do: ["test_only_export #{func(f)}"]
  defp line("test_only_export", [_f, 1]), do: []

  defp line("constant_argument", [f, pos, value | _]),
    do: ["constant_argument #{func(f)} #{pos} #{value}"]

  defp line("unread_parameter", [f, pos]), do: ["unread_parameter #{func(f)} #{pos}"]
  defp line("unpassed_option", [f, pos, key]), do: ["unpassed_option #{func(f)} #{pos} #{key}"]

  defp line("unread_config", [app, key, file, _line]), do: ["unread_config #{app} #{key} #{file}"]
  defp line("stateless_server", [m, _handlers]), do: ["stateless_server #{m}"]
  defp line("stale_doc_ref", [m, names, _exists]), do: ["stale_doc_ref #{m} #{names}"]
  defp line(_relation, _row), do: []

  defp func({:mfa, mod, name, arity}), do: "#{mod}.#{name}/#{arity}"
  defp func(id) when is_binary(id), do: id

  @doc """
  Reads the baseline at `path`. A missing file is an empty baseline:
  a project that writes none holds every finding back.
  """
  @spec read(Path.t()) :: [String.t()]
  def read(path), do: path |> entries() |> Map.keys() |> Enum.sort()

  @doc "The baseline at `path`: each line it holds, and the reason it gives (nil where it gives none)."
  @spec entries(Path.t()) :: %{String.t() => String.t() | nil}
  def entries(path) do
    case File.read(path) do
      {:ok, text} ->
        for line <- String.split(text, "\n", trim: true),
            not String.starts_with?(line, "#"),
            into: %{} do
          case String.split(line, " # ", parts: 2) do
            [key, reason] -> {String.trim(key), String.trim(reason)}
            [key] -> {String.trim(key), nil}
          end
        end

      {:error, :enoent} ->
        %{}

      {:error, reason} ->
        raise File.Error, reason: reason, action: "read the design baseline", path: path
    end
  end

  @doc "Writes `lines` as the baseline at `path`, each with its reason in `reasons` if it has one."
  @spec write(Path.t(), [String.t()], %{String.t() => String.t() | nil}) :: :ok
  def write(path, lines, reasons \\ %{}) do
    File.mkdir_p!(Path.dirname(path))

    header =
      "# The design findings this project holds (mix argus.design --update-baseline).\n" <>
        "# A finding not listed here fails `mix argus.design --check`;\n" <>
        "# write why one is held after ` # ` on its line.\n"

    body =
      Enum.map_join(lines, "", fn line ->
        case reasons[line] do
          nil -> line <> "\n"
          reason -> line <> "  # " <> reason <> "\n"
        end
      end)

    File.write!(path, header <> body)
  end

  @doc "What a run's rows hold beyond the baseline's lines, and what the baseline lists that is gone."
  @spec check(%{String.t() => [list()]}, [String.t()]) :: check()
  def check(rows, baseline) do
    current = lines(rows)
    known = MapSet.new(baseline)
    now = MapSet.new(current)

    %{
      new: Enum.reject(current, &MapSet.member?(known, &1)),
      fixed: baseline |> Enum.reject(&MapSet.member?(now, &1)) |> Enum.sort()
    }
  end
end
