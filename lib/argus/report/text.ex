defmodule Argus.Report.Text do
  @moduledoc """
  The report for a person at a terminal, on stderr: each notice on a
  line of its own (`argus: ...`), then each finding's pentiment frame
  (`Argus.Report.Pentiment`) followed by a blank line, then the summary
  (`N findings (x errors, y warnings, z infos)`), which says so when an
  analysis did not report.

  Stdout stays free for what a pipe wants (`Argus.Report.Json`).

  ## Color

  `:color` is `:auto` (the default: color when ANSI is enabled, as
  Elixir decides it for the terminal), `:always` (color even into a
  pipe: the rebar3 plugin relays the escript's stderr and asks for it on
  a terminal) or `:never`.
  """

  alias Argus.Report
  alias Argus.Report.{Entry, Notice}

  @typedoc "When the frames are colored."
  @type color :: :auto | :always | :never

  @doc """
  The report as text: the notices, the frames and the summary, each
  line ending in a newline.
  """
  @spec format([Entry.t()], [Notice.t()], String.t(), keyword()) :: String.t()
  def format(entries, notices, cwd, opts \\ []) do
    color = Keyword.get(opts, :color, :auto)

    with_color(color, fn ->
      IO.iodata_to_binary([
        Enum.map(notices, &[notice(&1), "\n"]),
        Enum.map(entries, &[Report.Pentiment.format(&1, cwd, colors: color != :never), "\n\n"]),
        Report.summary(entries),
        incomplete(notices),
        "\n"
      ])
    end)
  end

  # A count that follows notices of analyses that did not report would
  # read as the whole result: "0 findings" under seven that said nothing.
  defp incomplete(notices) do
    cond do
      Enum.any?(notices, &(&1.kind in [:engine_unavailable, :degraded, :builder_crashed])) ->
        ", incomplete: not every analysis reported (see above)"

      Enum.any?(notices, &(&1.kind == :extraction_error)) ->
        ", incomplete: the analyses ran without some modules' facts (see above)"

      true ->
        ""
    end
  end

  @doc "Prints `format/4` to stderr."
  @spec print([Entry.t()], [Notice.t()], String.t(), keyword()) :: :ok
  def print(entries, notices, cwd, opts \\ []) do
    IO.write(:stderr, format(entries, notices, cwd, opts))
  end

  @doc """
  What each analysis took (`mix argus --timings`), a line an analysis
  in the run's order: its time in milliseconds, the part of it spent
  writing its program (a package's: `load`), and the findings it
  placed, before any is ignored.

      argus: timings, in milliseconds (the analyses run side by side, so they overlap):
        analysis     total  load  findings
        mailbox       1204     0         3
        wide_shapes    310   152        12
  """
  @spec timings([Argus.Findings.ran_entry()]) :: String.t()
  def timings(ran) do
    rows =
      [["analysis", "total", "load", "findings"]] ++
        for entry <- ran do
          [
            Atom.to_string(entry.analysis),
            Integer.to_string(entry.duration_ms),
            Integer.to_string(entry.load_ms),
            Integer.to_string(entry.finding_count)
          ]
        end

    widths =
      for column <- 0..3, do: rows |> Enum.map(&String.length(Enum.at(&1, column))) |> Enum.max()

    lines =
      for [name | numbers] <- rows do
        [name_width | number_widths] = widths

        padded =
          Enum.zip_with(numbers, number_widths, fn text, width ->
            String.pad_leading(text, width)
          end)

        ["  ", String.pad_trailing(name, name_width), "  ", Enum.join(padded, "  "), "\n"]
      end

    IO.iodata_to_binary([
      "argus: timings, in milliseconds (the analyses run side by side, so they overlap):\n",
      lines
    ])
  end

  @doc "A notice as the text report prints it."
  @spec notice(Notice.t()) :: String.t()
  def notice(%Notice{message: message}), do: "argus: " <> message

  # Pentiment colors only when ANSI is enabled: `:always` enables it for
  # the call.
  defp with_color(:always, fun) do
    previous = Application.fetch_env(:elixir, :ansi_enabled)
    Application.put_env(:elixir, :ansi_enabled, true)

    try do
      fun.()
    after
      case previous do
        {:ok, value} -> Application.put_env(:elixir, :ansi_enabled, value)
        :error -> Application.delete_env(:elixir, :ansi_enabled)
      end
    end
  end

  defp with_color(color, fun) when color in [:auto, :never], do: fun.()
end
