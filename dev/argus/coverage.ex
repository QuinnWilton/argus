defmodule Argus.Coverage do
  @moduledoc false

  # What a mutation run says of whole rules, read back from the files it
  # wrote (`Argus.Mutation.RuleMutationTest`: `<analysis>.tsv`, a line a
  # mutant). `mix argus.coverage` prints it for a person to read.
  #
  # Only the mutants that drop a whole rule are tallied: a rule no test
  # notices the loss of is text to delete or a scenario to write, where a
  # literal that survives is often a join the planner needs and no finding
  # shows. The literals' mutants are counted, so the report says what it
  # left out.

  defmodule ParseError do
    @moduledoc false

    # A line of a mutation run's file that is not a mutant's.

    defexception [:file, :line, :text]

    @type t :: %__MODULE__{file: Path.t(), line: pos_integer(), text: String.t()}

    @impl Exception
    def message(%{file: file, line: line, text: text}) do
      "#{file}:#{line}: not a mutant's line (a status, a description, the modules and " <>
        "the classes, separated by tabs): #{inspect(String.slice(text, 0, 120))}"
    end
  end

  @typedoc "What a mutation run found of one mutant (the test's moduledoc says what each means)."
  @type status :: :killed | :killed_other | :fixtures | :detail | :survives | :priors | :stillborn

  @typedoc "A whole rule: where it is and its head, as the run described it."
  @type rule :: %{file: String.t(), line: pos_integer(), head: String.t()}

  @typedoc """
  One analysis's whole rules by what the run found of each, in the order
  the run wrote them, and how many of its mutants were of a literal.
  """
  @type t :: %{
          analysis: String.t(),
          rules: %{status() => [rule()]},
          literals: non_neg_integer()
        }

  @statuses %{
    "killed" => :killed,
    "killed_other" => :killed_other,
    "fixtures" => :fixtures,
    "detail" => :detail,
    "survives" => :survives,
    "priors" => :priors,
    "stillborn" => :stillborn
  }

  @doc "The `.tsv` files of a mutation run's directory, sorted."
  @spec files(Path.t()) :: [Path.t()]
  def files(dir), do: dir |> Path.join("*.tsv") |> Path.wildcard() |> Enum.sort()

  @doc """
  Reads one analysis's file. `{:error, reason}` when the file cannot be
  read; raises `Argus.Coverage.ParseError` at a line that is no mutant's.
  """
  @spec read(Path.t()) :: {:ok, t()} | {:error, File.posix()}
  def read(file) do
    with {:ok, text} <- File.read(file) do
      {:ok, parse(Path.basename(file, ".tsv"), text, file)}
    end
  end

  @doc "A file's text as an analysis's coverage; `file` names it in an error."
  @spec parse(String.t(), String.t(), Path.t()) :: t()
  def parse(analysis, text, file \\ "nofile") do
    empty = %{analysis: analysis, rules: %{}, literals: 0}

    coverage =
      text
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.reject(fn {line, _number} -> line == "" end)
      |> Enum.reduce(empty, fn {line, number}, coverage ->
        case mutant(line) do
          {:rule, status, rule} ->
            update_in(
              coverage.rules,
              &Map.update(&1, status, [rule], fn rules -> [rule | rules] end)
            )

          :literal ->
            %{coverage | literals: coverage.literals + 1}

          :error ->
            raise ParseError, file: file, line: number, text: line
        end
      end)

    %{
      coverage
      | rules: Map.new(coverage.rules, fn {status, rules} -> {status, Enum.reverse(rules)} end)
    }
  end

  # A line as a whole rule's mutant, a literal's, or neither. The modules
  # and classes are not read: the status already says which of them moved.
  defp mutant(line) do
    with [status, description, _modules, _classes] <- String.split(line, "\t"),
         {:ok, status} <- Map.fetch(@statuses, status),
         [_, file, number, what] <- Regex.run(~r/^(.+?):(\d+): (.+)$/, description) do
      case what do
        "drop the rule " <> head ->
          {:rule, status, %{file: file, line: String.to_integer(number), head: head}}

        "drop `" <> _literal ->
          :literal

        "assert `" <> _literal ->
          :literal

        _other ->
          :error
      end
    else
      _ -> :error
    end
  end

  @doc "How many whole rules the run found in a status."
  @spec count(t(), status()) :: non_neg_integer()
  def count(coverage, status), do: coverage.rules |> Map.get(status, []) |> length()

  @doc "The whole rules no finding of a fixture or a scenario noticed the loss of."
  @spec surviving(t()) :: [rule()]
  def surviving(coverage), do: Map.get(coverage.rules, :survives, [])

  @doc """
  The report of one analysis: the tallies, the rows of what the run cannot
  speak for only where there are any, and each surviving rule.
  """
  @spec render(t()) :: String.t()
  def render(coverage) do
    other = count(coverage, :killed_other)
    killed = count(coverage, :killed) + other

    rows =
      [
        {"killed by a scenario", killed, other_note(other), true},
        {"fixtures only", count(coverage, :fixtures), "", true},
        {"detail only", count(coverage, :detail), "", true},
        {"surviving", count(coverage, :survives), "", true},
        {"reads the priors", count(coverage, :priors), " (the run solves without them)", false},
        {"stillborn", count(coverage, :stillborn), " (the checker needs the rule)", false}
      ]

    width =
      rows
      |> Enum.map(fn {_, n, _, _} -> n |> Integer.to_string() |> String.length() end)
      |> Enum.max()

    tallies =
      for {label, n, note, always?} <- rows, always? or n > 0, into: "" do
        "  #{String.pad_trailing(label, 22)}#{n |> Integer.to_string() |> String.pad_leading(width)}#{note}\n"
      end

    "#{coverage.analysis}: whole rules\n" <>
      tallies <> literals_note(coverage.literals) <> listing(surviving(coverage))
  end

  defp other_note(0), do: ""
  defp other_note(n), do: " (#{n} not by the first seed's slice)"

  defp literals_note(0), do: ""
  defp literals_note(1), do: "  (1 mutant of a literal in the run is not counted here)\n"
  defp literals_note(n), do: "  (#{n} mutants of a literal in the run are not counted here)\n"

  defp listing([]), do: "\n  no whole rule survives\n"

  defp listing(rules) do
    places = Enum.map(rules, &"#{&1.file}:#{&1.line}")
    width = places |> Enum.map(&String.length/1) |> Enum.max()

    "\n  surviving (dead-rule candidates):\n" <>
      (rules
       |> Enum.zip(places)
       |> Enum.map_join("", fn {rule, place} ->
         "    #{String.pad_trailing(place, width)}  #{rule.head}\n"
       end))
  end
end
