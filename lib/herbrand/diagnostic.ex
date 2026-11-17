defmodule Herbrand.Diagnostic.Span do
  @moduledoc """
  Where a diagnostic points: a line of a rule module's source file, and
  the text on it that is at fault.

  A rule module keeps the line each statement and body literal starts on
  and no column, so a span names its `token` (a variable, a field, a
  relation, a constant as written) and `Herbrand.Diagnostic.format/2`
  finds it in the source: on `line`, or on a line after it up to `until`,
  the last line the literal can reach. With no token, or one the source
  does not hold, the span is the line's own text.
  """

  @enforce_keys [:file, :line]
  defstruct [:file, :line, :module, :token, :until]

  @type t :: %__MODULE__{
          file: Path.t(),
          line: pos_integer(),
          module: module() | nil,
          token: String.t() | nil,
          until: pos_integer() | nil
        }
end

defmodule Herbrand.Diagnostic.Label do
  @moduledoc "A place beside a diagnostic's own, and what it shows there."

  @enforce_keys [:span, :message]
  defstruct [:span, :message]

  @type t :: %__MODULE__{span: Herbrand.Diagnostic.Span.t(), message: String.t()}
end

defmodule Herbrand.Diagnostic do
  @moduledoc """
  What a check of a program found: an error, which no engine would
  accept, or a warning.

    * `code` — stable across releases (`H0401`), for a build to match on
      and a reader to look up in `Herbrand.Diagnostic.Codes`, the one
      table of them;
    * `message` — the fault in a line, with no place in it;
    * `span` and `label` — where it is, and what is wrong at that place;
      `span` is `nil` for a fault of the program as a whole, and for a
      program that was not linked from rule modules;
    * `labels` — the other places that explain it (the other use of a
      variable, each rule of a cycle, the `instance` a component's rule
      was reached through);
    * `notes` — what else a reader needs;
    * `help` — what to write instead. Every diagnostic of Herbrand's
      own has one: the place's, or its code's in the table.

  `format/2` renders one through pentiment against the source files.
  """

  alias Herbrand.Diagnostic.Label
  alias Herbrand.Diagnostic.Span

  @enforce_keys [:severity, :code, :message]
  defstruct [:severity, :code, :message, :span, :label, :help, labels: [], notes: []]

  @type severity :: :error | :warning

  @type t :: %__MODULE__{
          severity: severity(),
          code: String.t(),
          message: String.t(),
          span: Span.t() | nil,
          label: String.t() | nil,
          labels: [Label.t()],
          notes: [String.t()],
          help: String.t() | nil
        }

  @typedoc """
  How to render:

    * `:sources` — the text of source files by path, for those not to be
      read from disk (a file in neither place renders with no excerpt);
    * `:root` — the directory the spans' paths are relative to (default:
      the working directory);
    * `:colors` — ANSI colors (default `false`).
  """
  @type option ::
          {:sources, %{Path.t() => String.t()}} | {:root, Path.t()} | {:colors, boolean()}

  @doc "Whether the diagnostic is an error."
  @spec error?(t()) :: boolean()
  def error?(%__MODULE__{severity: severity}), do: severity == :error

  @doc """
  The diagnostic as text: its severity, code and message, then each place
  it names as an excerpt of the source with the text at fault underlined,
  then its notes and help.

      error[H0401]: field types disagree
         ╭─[lib/rules/lifetime.ex:48:23]
  """
  @spec format(t(), [option()]) :: String.t()
  def format(%__MODULE__{} = diagnostic, opts \\ []) do
    sources = sources(diagnostic, opts)

    report =
      diagnostic.severity
      |> Pentiment.Report.build(diagnostic.message)
      |> Pentiment.Report.with_code(diagnostic.code)
      |> with_span(diagnostic, sources)

    report = Enum.reduce(diagnostic.notes, report, &Pentiment.Report.with_note(&2, &1))

    report =
      if diagnostic.help, do: Pentiment.Report.with_help(report, diagnostic.help), else: report

    Pentiment.format(report, sources, colors: Keyword.get(opts, :colors, false))
  end

  @doc """
  The one-based line and column of the text a span points at, as found
  in `source`, the text of the span's file: `{line, column, end_column}`,
  the end exclusive.
  """
  @spec locate(Span.t(), String.t() | nil) :: {pos_integer(), pos_integer(), pos_integer()}
  def locate(%Span{line: line}, nil), do: {line, 1, 1}

  def locate(%Span{line: line, token: token, until: until}, source) when is_binary(source) do
    lines = String.split(source, "\n")
    last = min(until || line, length(lines))

    found =
      Enum.find_value(spellings(token), fn spelling ->
        pattern = boundary(spelling)
        Enum.find_value(line..max(last, line)//1, &find(pattern, Enum.at(lines, &1 - 1), &1))
      end)

    found || whole_line(lines, line)
  end

  # A relation of an instance is `instance.relation` in the program, and
  # `relation` alone where its component names it.
  defp spellings(nil), do: []

  defp spellings(token) do
    case String.split(token, ".") do
      [_one] -> [token]
      parts -> [token, List.last(parts)]
    end
  end

  defp find(_pattern, nil, _at), do: nil

  defp find(pattern, text, at) do
    case Regex.run(pattern, text, return: :index) do
      [{start, size}] ->
        column = String.length(binary_part(text, 0, start)) + 1
        {at, column, column + String.length(binary_part(text, start, size))}

      nil ->
        nil
    end
  end

  # The token where it stands alone: `x` is not found inside `next`. A
  # number is found however its digits are grouped (`4_294_967_296`).
  defp boundary(token) do
    head = if token =~ ~r/^\w/u, do: "(?<!\\w)", else: ""
    tail = if token =~ ~r/\w$/u, do: "(?!\\w)", else: ""

    body =
      if token =~ ~r/^-?\d+$/,
        do: token |> String.graphemes() |> Enum.map_join("_?", &Regex.escape/1),
        else: Regex.escape(token)

    Regex.compile!(head <> body <> tail, "u")
  end

  defp whole_line(lines, line) do
    text = Enum.at(lines, line - 1) || ""
    trimmed = String.trim_leading(text)
    column = String.length(text) - String.length(trimmed) + 1
    {line, column, column + max(String.length(String.trim_trailing(trimmed)), 1)}
  end

  defp with_span(report, %__MODULE__{span: nil}, _sources), do: report

  defp with_span(report, %__MODULE__{span: span} = diagnostic, sources) do
    primary = Pentiment.Label.primary(position(span, sources), diagnostic.label || "here")

    secondary =
      for %Label{span: other, message: message} <- diagnostic.labels do
        Pentiment.Label.secondary(position(other, sources), message, source: other.file)
      end

    report
    |> Pentiment.Report.with_source(span.file)
    |> Pentiment.Report.with_labels([primary | secondary])
  end

  defp position(%Span{file: file} = span, sources) do
    text = with %Pentiment.Source{} <- sources[file], do: nil
    {line, column, stop} = locate(span, text)
    Pentiment.Span.position(line, column, line, stop)
  end

  # The text of every file the diagnostic names, read once.
  defp sources(%__MODULE__{span: span, labels: labels}, opts) do
    given = Keyword.get(opts, :sources, %{})
    root = Keyword.get(opts, :root, ".")
    files = for %Span{file: file} <- [span | Enum.map(labels, & &1.span)], uniq: true, do: file

    Enum.reduce(files, %{}, fn file, acc ->
      case given do
        %{^file => text} -> Map.put(acc, file, text)
        _ -> read(acc, file, root)
      end
    end)
  end

  # A file that cannot be read is still named where it is pointed at.
  defp read(acc, file, root) do
    case File.read(Path.expand(file, root)) do
      {:ok, text} -> Map.put(acc, file, text)
      {:error, _reason} -> Map.put(acc, file, Pentiment.Source.named(file))
    end
  end
end
