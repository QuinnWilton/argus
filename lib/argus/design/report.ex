defmodule Argus.Design.Report do
  @moduledoc """
  The design findings as Markdown: each section says what its rows are
  evidence of, what to check before acting, and what to do.
  """

  alias Argus.Design.Ratchet

  @doc "The report of a run of `Argus.Design.run/3`."
  @spec render(map()) :: String.t()
  def render(%{project: project, rows: all_rows} = result) do
    baseline = Map.get(result, :baseline, %{})
    {rows, held} = split_held(all_rows, baseline)

    gone =
      baseline |> Map.keys() |> Enum.reject(&Map.has_key?(held, &1)) |> Enum.sort()

    consumers = Map.get(result, :consumers, [])
    servers = rows |> Map.get("stateless_server", []) |> Enum.sort()

    {generator, unused} =
      rows |> Map.get("unused_export", []) |> Enum.split_with(fn [f | _] -> generator?(f) end)

    stale = rows |> Map.get("stale_doc_ref", []) |> Enum.sort()
    private = Map.get(rows, "private_candidate", [])
    tests = Map.get(rows, "test_only_export", [])

    constants = by_function(rows, "constant_argument")
    unread_params = by_function(rows, "unread_parameter")
    unpassed = by_function(rows, "unpassed_option")
    unread_config = rows |> Map.get("unread_config", []) |> Enum.sort()

    """
    # Design review of #{Path.basename(project.root)}

    #{project.kind}, #{Enum.join(project.apps, ", ")}. #{consumers(consumers)}

    | Finding | Rows |
    |---|---|
    | Unused exports | #{length(unused)} (and #{length(generator)} in Phoenix's generated modules) |
    | Exports only their own module calls | #{tier(private, 0)} (and #{tier(private, 1)} helpers of templates or macros) |
    | Exports only tests use | #{tier(tests, 0)} (and #{tier(tests, 1)} helpers tests reach) |
    | Constant arguments | #{length(constants)} |
    | Parameters nothing reads | #{length(unread_params)} |
    | Options no call gives | #{length(unpassed)} |
    | Configuration nothing reads | #{length(unread_config)} |
    | Docs naming functions that do not exist | #{length(stale)} |
    | Servers that keep no state | #{length(servers)} |
    | Held in the baseline | #{map_size(held)}#{if gone == [], do: "", else: " (and #{length(gone)} it holds that are gone)"} |

    ## Unused exports

    Exported functions nothing calls, captures, applies or routes to,
    and that no source names: not the code, not its configuration or
    release scripts, not its tests. Check for a caller this analysis
    cannot see (a library that calls the function by a name it builds,
    an operator's remote console), then delete it.

    #{grouped(unused, &show/1)}

    ### In Phoenix's generated modules

    What `mix phx.new` wrote and the project never used (core
    components, telemetry metrics for a dashboard that is not mounted).
    Delete them when convenient; they are not a design's decision.

    #{grouped(generator, &show/1)}

    ## Exports only their own module calls

    Make each private (`defp`): nothing outside its module calls it or
    names it.

    #{grouped(of_tier(private, 0), &show/1)}

    ### Helpers only templates or a macro's code call

    Private in all but name: a helper that only the templates compiled
    into its module call (a view's, a component's), or only the code a
    `use` wrote into it (a callback the macro defines). Making a
    template's helper `defp` is safe and changes little; for one a
    macro's code calls, check the macro does not need it public.

    #{grouped(of_tier(private, 1), &show/1)}

    ## Exports only tests use

    Exported functions only tests name, and nothing in the program
    calls: code that is dead but for its test, or a helper that belongs
    in `test/support`. Delete it and its test, or move it.

    #{grouped(of_tier(tests, 0), &show/1)}

    ### Tests reaching past the interface

    Functions their own module calls and only tests call from outside:
    a test of a helper rather than of what the module offers. Often
    deliberate (a pure helper worth testing alone, a doctested one is
    not listed); where it is not, test through the interface and make
    the helper private. An observation, not a defect: the ratchet does
    not hold these.

    <details><summary>#{Enum.count(tests, &match?([_, 1], &1))} helpers</summary>

    #{grouped(of_tier(tests, 1), &show/1)}

    </details>

    ## Constant arguments

    A parameter that every call from another function gives the same
    constant, over two calls or more. The function can say the value
    itself; drop the parameter, or, where it is a mode, ask whether the
    other mode is dead.

    #{table(["Function", "Parameter", "Always", "Calls"], for([f, p, v, n] <- constants, do: [code(show(f)), p + 1, code(v), n]))}

    ## Parameters nothing reads

    A parameter a function only hands on, to functions that only hand
    it on in turn, down to one that ignores it. Elixir warns of a
    parameter a function never uses, not of one it only passes along.
    Every caller is in the program: drop the parameter along the line.

    #{table(["Function", "Parameter"], for([f, p] <- unread_params, do: [code(show(f)), p + 1]))}

    ## Options no call gives

    An option a function reads (`Keyword.get(opts, :retries, 3)`) that
    no call of it gives, where every call is in the program and writes
    its options out. The default is all the read answers: say it in the
    function and drop the option, unless a caller is coming.

    #{table(["Function", "Parameter", "Option"], for([f, p, k] <- unpassed, do: [code(show(f)), p + 1, code(k <> ":")]))}

    ## Configuration nothing reads

    A key a configuration file sets for one of the project's own
    applications that no call reads, no compile-time read names, and no
    read of a key the code computes could. A misspelt key leaves its
    reader on the default. Check the spelling against the reader, or
    drop the key.

    #{table(["Application", "Key", "Set at"], for([a, k, f, l] <- unread_config, do: [code(a), code(k), "#{f}:#{l}"]))}

    ## Servers that keep no state

    A GenServer that no callback but `init/1` gives a new state, that
    owns no table, timer, monitor, link or port, and writes no
    `handle_info`, `handle_continue` or `terminate`. Its process holds
    nothing, so every caller waits in one queue for work that needs no
    queue: make the calls plain functions (`call`), the casts a
    `Task.Supervisor.start_child/2` (`cast`), or, where all it does is
    its `init/1` (`init`), a function the application runs as it starts.
    Keep the process where serialising the callers is the point, and
    say so in its moduledoc.

    #{table(["Module", "What it handles"], for([m, h] <- servers, do: [code(m), h]))}

    ## Docs naming functions that do not exist

    A doc that names a function (`` `Mod.fun/2` ``) no module of the
    program defines: left behind by a rename or a deletion. Point it at
    what replaced the function, or drop the sentence.

    #{table(["In the docs of", "Names", "What exists"], for([from, ref, exists] <- stale, do: [code(from), code(ref), if(exists == "", do: "nothing of the name", else: code(exists))]))}

    ## Held in the baseline

    Findings the baseline holds, with the reason it gives: decided, and
    not to look at again until the reason stops holding.#{if gone == [], do: "", else: " The baseline also holds findings that are gone; `--update-baseline` drops them."}

    #{table(["Finding", "Why it is held"], for({key, reason} <- Enum.sort(held), do: [code(key), reason || "no reason given"]))}
    """
  end

  # The rows the baseline holds, apart from the rest, by their lines.
  defp split_held(rows, baseline) do
    Enum.reduce(rows, {%{}, %{}}, fn {relation, relation_rows}, {open, held} ->
      {kept, now_held} =
        Enum.reduce(relation_rows, {[], held}, fn row, {kept, held} ->
          key = Ratchet.key(relation, row)

          if key && Map.has_key?(baseline, key),
            do: {kept, Map.put(held, key, baseline[key])},
            else: {[row | kept], held}
        end)

      {Map.put(open, relation, Enum.reverse(kept)), now_held}
    end)
  end

  defp consumers([]),
    do: "No project that depends on this one was read (`--consumers DIR,...` names them)."

  defp consumers(roots),
    do: "What #{Enum.map_join(roots, ", ", &code(Path.basename(&1)))} call of it counts as a use."

  # The modules `mix phx.new` writes into every web app.
  @generated ~w[CoreComponents Telemetry Gettext Layouts ErrorHTML ErrorJSON]

  defp generator?({:mfa, mod, _, _}) do
    case String.split(mod, ".") do
      [web, last] -> String.ends_with?(web, "Web") and last in @generated
      _ -> false
    end
  end

  # Each name as its language writes it: `MyApp.Repo.get/2`,
  # `syn_pg:join/3`.
  # The functions of a kind's rows with the tier: 0 for the finding
  # itself, 1 for the helpers beside it.
  defp of_tier(rows, tier), do: for([f, ^tier] <- rows, do: [f])

  defp tier(rows, tier), do: rows |> of_tier(tier) |> length()

  # A kind's rows in the order of the function each names first.
  defp by_function(rows, kind),
    do: rows |> Map.get(kind, []) |> Enum.sort_by(fn [f | rest] -> {show(f), rest} end)

  defp show({:mfa, ":" <> mod, fun, arity}), do: "#{mod}:#{fun}/#{arity}"
  defp show({:mfa, mod, fun, arity}), do: "#{mod}.#{fun}/#{arity}"
  defp show(other), do: to_string(other)

  defp module(":" <> mod), do: mod
  defp module(mod), do: mod

  defp code(text), do: "`" <> String.replace(to_string(text), "`", "'") <> "`"

  defp table(_header, []), do: "None."

  defp table(header, rows) do
    lines =
      for row <- rows,
          do: "| " <> Enum.map_join(row, " | ", &to_string/1) <> " |"

    Enum.join(
      [
        "| " <> Enum.join(header, " | ") <> " |",
        "|" <> String.duplicate("---|", length(header)) | lines
      ],
      "\n"
    )
  end

  defp grouped([], _show), do: "None."

  defp grouped(rows, show) do
    rows
    |> Enum.map(fn [f | _] -> f end)
    |> Enum.group_by(fn {:mfa, mod, _, _} -> mod end)
    |> Enum.sort()
    |> Enum.map_join("\n", fn {mod, funs} ->
      names =
        funs
        |> Enum.map(
          &(show.(&1)
            |> String.replace_prefix(module(mod) <> ":", "")
            |> String.replace_prefix(mod <> ".", ""))
        )
        |> Enum.sort()

      "- `#{module(mod)}`: " <> Enum.map_join(names, ", ", &code/1)
    end)
  end
end
