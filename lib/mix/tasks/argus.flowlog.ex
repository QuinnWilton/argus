defmodule Mix.Tasks.Argus.Flowlog do
  @shortdoc "Builds or inspects argus's FlowLog engines"

  @moduledoc """
  argus solves its analyses on FlowLog engines (`Argus.FlowLog.engine/2`):
  the generic engine, the toolchain's tool, which runs any program it
  supports at once, or an engine compiled for the program, built with
  Rust once per version of its rules (`Argus.FlowLog.Toolchain`) and up to
  twice as fast on a large project. This task builds compiled engines
  ahead of a run, and looks after the cache they live in.

      mix argus.flowlog build            # the toolchain and every built-in engine
      mix argus.flowlog build PROGRAM... # the engines for these .dl programs
      mix argus.flowlog status           # Rust, the toolchain, and what is built
      mix argus.flowlog solve PROGRAM FACTS_DIR [OUT_DIR] [--profile]
                                         # one solve of a program over a facts directory
      mix argus.flowlog facts OUT_DIR (--checkout NAME | --ebin DIR... | --beam FILE...)
                                         # every fact and stage output argus's programs read
      mix argus.flowlog bench FACTS_DIR [PROGRAM...] [--runs N] [--edits N]
                              [--save FILE] [--against FILE] [--engine generic|compiled]
                              [--renaming FILE]
                                         # time, memory and outputs of solves over FACTS_DIR
      mix argus.flowlog bundle OUT_DIR   # this platform's prebuilt engines, for a release
      mix argus.flowlog prebuilt BASE_URL OFFER.json...
                                         # write priv/flowlog/prebuilt.json from bundles' offers

  A `PROGRAM` is a `.dl` file, or one of argus's own by its path in the
  tree its rules are written as (`Argus.RuleTree.root/0`): `stage0.dl`,
  `analyses/blocking.dl`. argus's own programs are rule modules under
  `lib/argus/rules/`, and that tree is what a build ships of them.

  `solve` runs the program in the engine `ARGUS_FLOWLOG_ENGINE` chooses
  (the generic one, unless a compiled one is installed), loads every input from
  `FACTS_DIR` (`<relation>.facts`, tab-separated, unless the program names
  another file), and prints each output's rows, or writes every output
  file into `OUT_DIR`: what a contributor runs on an edited rule or an
  example (`examples/contributor`). With `--profile` it runs in the generic
  engine and prints where the solve's memory and time went: the
  arrangements holding the most updates and the operators that ran the
  longest, each named by the relation or rule expression it is of (`σ` a
  map of one, `⋈` a join, `▷` the rows an antijoin keeps); a rule whose
  join holds millions of updates is the one to restate.

  `facts` extracts a project's facts into `OUT_DIR` once, with every
  stage's outputs (`Argus.FactsDir.extract/3` for every analysis):
  a corpus checkout's (`--checkout ash-09f4259`, as `mix argus.corpus
  fetch` names them), or the beams of ebin directories or files.

  `bench` solves each program (default every built-in program whose
  inputs `FACTS_DIR` holds) in fresh engines and prints how long the
  solve took from scratch (the fastest of `--runs`, default 1), the
  median of `--edits` one-row edits' commits (default 3: a row of the
  largest input taken out and put back), the engine's peak memory and
  what it kept, and its outputs (`Argus.FlowLog.Bench`). `--save` keeps
  the measures as JSON, and `--against` compares with saved ones: each
  change in time and memory, and whether every output is the same rows,
  naming the relations that are not. Save before a change to an engine
  or a rule meant only to make it faster, and compare after: the rows
  must not move. A program that holds union values is measured as it
  was written, its values spelled as text; `--renaming FILE` names a
  file of Elixir that says how (`Argus.Values.Renaming`), so that a
  change that makes a column a value's can be held to the run saved
  before it: the same rows, once the values are spelled as those rows
  spelled them.

  `build` compiles engines, a large program's taking minutes; the
  analyses then run in them instead of the generic engine. Run it in CI
  before the analyses, or once after upgrading argus. A program that does
  not compile, or that argus cannot host, fails with FlowLog's diagnostic.

  `bundle` and `prebuilt` are a release's (`.github/workflows/release.yml`):
  each platform's build writes its bundle of the tool and every built-in
  engine with its offer (`Argus.FlowLog.Prebuilt`), and `prebuilt` names
  them all, by URL and SHA-256, in the package argus publishes. A
  machine of a platform with a bundle then needs no Rust for argus's own
  analyses. A Linux bundle is the static build for a musl target, which
  every Linux of its architecture runs: `bundle` there needs
  `ARGUS_FLOWLOG_TARGET` set to it (`<arch>-unknown-linux-musl`), its Rust
  target installed, and a musl C compiler.

  `build` tries a download of the prebuilt engines that failed less than
  an hour ago again at once (`Argus.FlowLog.Prebuilt.forget_failures/0`).

  `--offline`, with any command, makes no network call (`Argus.Offline`):
  no prebuilt engines are downloaded, and Cargo builds from the crates
  `~/.cargo` already holds.

  The cache is `$ARGUS_FLOWLOG_DIR`, else `$XDG_CACHE_HOME/argus/flowlog`,
  else `~/.cache/argus/flowlog`; `ARGUS_CARGO` names the `cargo` to build
  with.
  """

  use Mix.Task

  alias Argus.FlowLog
  alias Argus.FlowLog.Bench
  alias Argus.FlowLog.Native
  alias Argus.FlowLog.Prebuilt
  alias Argus.FlowLog.Program
  alias Argus.FlowLog.Toolchain

  @impl Mix.Task
  def run(args) when is_list(args) do
    if "--offline" in args do
      Argus.Offline.enable()
      command(args -- ["--offline"])
    else
      command(args)
    end
  end

  defp command(["build" | programs]) do
    load_argus()
    :ok = Prebuilt.forget_failures()
    :ok = Toolchain.forget_failures()

    programs =
      if programs == [], do: FlowLog.builtin_programs(), else: Enum.map(programs, &program_path/1)

    case FlowLog.prebuild(programs, progress: &info/1) do
      :ok -> Mix.shell().info("argus: #{length(programs)} FlowLog engine(s) built")
      {:error, reason} -> Mix.raise("argus: " <> FlowLog.describe_error(reason))
    end
  end

  defp command(["status"]) do
    load_argus()
    status()
  end

  defp command(["solve" | args]) do
    case OptionParser.parse(args, strict: [profile: :boolean]) do
      {switches, [program, facts | out], []} when length(out) <= 1 ->
        solve(program, facts, out, Keyword.get(switches, :profile, false))

      _ ->
        Mix.raise(usage())
    end
  end

  defp command(["facts" | args]) do
    case OptionParser.parse(args, strict: [checkout: :string, ebin: :keep, beam: :keep]) do
      {opts, [out], []} when opts != [] -> facts(Path.expand(out), opts)
      _ -> Mix.raise(usage())
    end
  end

  defp command(["bench" | args]) do
    switches = [
      runs: :integer,
      edits: :integer,
      save: :string,
      against: :string,
      engine: :string,
      renaming: :string
    ]

    case OptionParser.parse(args, strict: switches) do
      {opts, [facts | programs], []} -> bench(Path.expand(facts), programs, opts)
      _ -> Mix.raise(usage())
    end
  end

  defp command(["bundle", out_dir]) do
    Mix.Task.run("app.config")
    # A bundle is what this machine builds, never what another release
    # bundled.
    Argus.Env.put(:flowlog_prebuilt, "0")
    programs = FlowLog.builtin_programs()

    with :ok <- Prebuilt.bundles_here(),
         :ok <- FlowLog.prebuild(programs, progress: &info/1),
         {:ok, toolchain} <- FlowLog.toolchain(progress: false),
         {:ok, engines} <- bundled_engines(toolchain, programs),
         {:ok, offer} <-
           Prebuilt.write_bundle(
             Toolchain.tool(toolchain),
             engines,
             Path.expand(out_dir)
           ) do
      info(
        "argus: wrote #{Path.rootname(offer)} (#{length(engines)} engines) and its offer #{offer}"
      )
    else
      {:error, reason} -> Mix.raise("argus: " <> describe(reason))
    end
  end

  defp command(["prebuilt", base_url | offers]) when offers != [] do
    Mix.Task.run("app.config")
    target = Path.join(["priv", "flowlog", "prebuilt.json"])

    case Prebuilt.offer_json(offers, base_url) do
      {:ok, json} ->
        File.mkdir_p!(Path.dirname(target))
        File.write!(target, json)
        info("argus: wrote #{target} naming #{length(offers)} bundle(s)")

      {:error, message} ->
        Mix.raise("argus: " <> message)
    end
  end

  defp command(_args), do: Mix.raise(usage())

  # The engines are argus's, not the project's: these commands need
  # argus's code, never a compile of the project, which would first run
  # the `:argus` compiler's analyses on it. In argus's own checkout, that
  # code is the project's.
  defp load_argus do
    if Mix.Project.config()[:app] == :argus_beam,
      do: Mix.Task.run("compile"),
      else: Mix.Task.run("loadpaths")
  end

  @doc """
  The file a `PROGRAM` argument names: the file at that path, or, when
  there is none and the path is relative, the program argus ships at
  that path in its rules' tree (`Argus.RuleTree.root/0`).
  """
  @spec program_path(Path.t()) :: Path.t()
  def program_path(program) do
    path = Path.expand(program)

    with false <- File.exists?(path),
         :relative <- Path.type(program),
         shipped = Argus.RuleTree.path(program),
         true <- File.regular?(shipped) do
      shipped
    else
      _ -> path
    end
  end

  defp usage do
    "usage: mix argus.flowlog build [PROGRAM...] | status " <>
      "| solve PROGRAM FACTS_DIR [OUT_DIR] [--profile] " <>
      "| facts OUT_DIR (--checkout NAME | --ebin DIR... | --beam FILE...) " <>
      "| bench FACTS_DIR [PROGRAM...] [--runs N] [--edits N] [--save FILE] [--against FILE] " <>
      "[--engine generic|compiled] " <>
      "| bundle OUT_DIR | prebuilt BASE_URL OFFER.json..."
  end

  defp solve(program, facts, out, profile?) do
    Mix.Task.run("app.config")
    Enum.each(out, &File.mkdir_p!/1)

    report =
      if profile?,
        do:
          Path.join(System.tmp_dir!(), "argus-profile-#{System.unique_integer([:positive])}.json")

    opts =
      [progress: &info/1] ++
        Enum.map(out, &{:output_dir, Path.expand(&1)}) ++
        if(report, do: [profile: report], else: [])

    try do
      case FlowLog.run(Path.expand(facts), program_path(program), opts) do
        {:ok, results} ->
          for {relation, rows} <- Enum.sort(results) do
            info("#{relation}: #{length(rows)} row(s)")
            # Escaped as the files spell them, so each row is one line; a
            # union's value is shown as the term a rule writes.
            for row <- rows, do: info("  " <> Enum.map_join(row, "\t", &field/1))
          end

          if report, do: print_profile(report)

        {:error, %Argus.MissingRelationError{} = error} ->
          Mix.raise("argus: " <> Exception.message(error))

        {:refused, refusal} ->
          # A solve a `.limitsize` stopped still measured.
          if report && File.regular?(report), do: print_profile(report)
          Mix.raise("argus: " <> FlowLog.describe_error(refusal))

        {:error, reason} ->
          Mix.raise("argus: " <> FlowLog.describe_error(reason))
      end
    after
      if report, do: File.rm(report)
    end
  end

  defp facts(out, opts) do
    Mix.Task.run("app.config")
    replaceable!(out)
    beams = facts_beams(opts)
    info("argus: extracting the facts of #{length(beams)} beams")

    case Argus.FactsDir.extract(beams, Argus.Analysis.Catalog.names(), timeout: :infinity) do
      {:ok, dir} ->
        try do
          File.rm_rf!(out)
          File.mkdir_p!(Path.dirname(out))
          File.cp_r!(dir, out)
          relations = Enum.count(File.ls!(out), &(Path.extname(&1) == ".facts"))
          info("argus: wrote #{relations} relations' facts into #{out}")
        after
          File.rm_rf(Path.dirname(dir))
        end

      {:error, reason} ->
        Mix.raise("argus: extracting facts failed: #{inspect(reason)}")
    end
  end

  # The directory is replaced whole, so it must be one this command may
  # remove: absent, empty, or holding fact files (and the file that says
  # their format) and nothing else, as an
  # earlier run left it. `facts .` or `facts ~/notes` is refused before
  # anything is extracted.
  @doc false
  @spec replaceable!(Path.t()) :: :ok
  def replaceable!(out) do
    case File.ls(out) do
      {:error, :enoent} ->
        :ok

      {:ok, names} ->
        case Enum.reject(
               names,
               &(Path.extname(&1) == ".facts" or &1 == Argus.Facts.Format.file())
             ) do
          [] ->
            :ok

          others ->
            Mix.raise(
              "argus: #{out} holds files that are not facts (#{others |> Enum.sort() |> Enum.take(3) |> Enum.join(", ")}#{if length(others) > 3, do: ", …"}) " <>
                "and would be removed whole; name a directory that is new, empty or a " <>
                "previous run's"
            )
        end

      {:error, reason} ->
        Mix.raise("argus: #{out} cannot be written to: #{:file.format_error(reason)}")
    end
  end

  defp facts_beams(opts) do
    from_checkout =
      case Keyword.get(opts, :checkout) do
        nil -> []
        name -> checkout_beams(name)
      end

    from_ebins =
      for dir <- Keyword.get_values(opts, :ebin),
          beam <- Path.wildcard(Path.join(Path.expand(dir), "*.beam")),
          do: beam

    beams =
      from_checkout ++ from_ebins ++ Enum.map(Keyword.get_values(opts, :beam), &Path.expand/1)

    if beams == [], do: Mix.raise("argus: no beams to extract facts from"), else: beams
  end

  # The corpus is argus's own, and no part of a build that depends on
  # argus (`mix.exs`, `elixirc_paths/1`): named at run time, so such a
  # build names no module it does not hold.
  defp checkout_beams(name) do
    corpus = Module.concat(Argus, Corpus)

    unless Code.ensure_loaded?(corpus) do
      Mix.raise("argus: --checkout names a checkout of argus's own corpus, in argus's repository")
    end

    checkouts = corpus.checkouts(corpus.pairs())

    case Enum.find(checkouts, fn {co, _pair, _side} -> co.name == name end) do
      nil ->
        Mix.raise(
          "argus: no corpus checkout is named #{name}; they are named <repo>-<sha7>, " <>
            "as `mix argus.corpus fetch` prints them"
        )

      {_co, pair, side} ->
        case corpus.ensure(pair, side) do
          {:ok, beams} -> beams
          {:skip, why} -> Mix.raise("argus: #{name} cannot be built here: #{why}")
          {:error, why} -> Mix.raise("argus: #{name}: #{why}")
        end
    end
  end

  defp bench(facts, programs, opts) do
    Mix.Task.run("app.config")

    unless File.dir?(facts), do: Mix.raise("argus: #{facts} is not a directory of facts")

    {ready, lacking} =
      if programs == [],
        do: Bench.programs(facts),
        else: Bench.programs(facts, Enum.map(programs, &program_path/1))

    for {path, missing} <- lacking do
      info("#{Path.basename(path)}: not measured, #{facts} has no #{Enum.join(missing, ", ")}")
    end

    against = if path = opts[:against], do: Bench.read!(Path.expand(path))

    measure_opts =
      [runs: Keyword.get(opts, :runs, 1), edits: Keyword.get(opts, :edits, 3)] ++
        engine_option(opts[:engine]) ++ renaming_option(opts[:renaming])

    measures =
      for program <- ready do
        case Bench.measure(facts, program, measure_opts) do
          {:ok, measure} ->
            print_measure(measure, against)
            measure

          {:error, reason} ->
            Mix.raise("argus: #{Path.basename(program)}: " <> FlowLog.describe_error(reason))
        end
      end

    if length(measures) > 1, do: print_total(measures, against)

    if path = opts[:save] do
      Bench.write!(Path.expand(path), measures)
      info("argus: saved #{length(measures)} measure(s) to #{path}")
    end

    if against, do: print_verdict(Bench.compare(against, measures))
  end

  # The run as a whole: every program's time from scratch and edits one
  # after another, and what all their engines keep together, as an
  # editor's session holds them.
  defp print_total(measures, against) do
    total = Bench.total(measures)

    before =
      against &&
        Bench.total(
          Enum.filter(against, &(&1.program in Enum.map(measures, fn m -> m.program end)))
        )

    info(
      "#{String.pad_trailing("all #{length(measures)} programs", 30)} " <>
        Enum.join(
          [
            "cold " <> change(&seconds/1, total.cold_ms, before && before.cold_ms),
            "edits " <> change(&millis/1, total.edit_ms, before && before.edit_ms),
            "peak " <> change(&mb/1, total.peak_bytes, before && before.peak_bytes),
            "kept " <> change(&mb/1, total.bytes, before && before.bytes)
          ],
          "  "
        )
    )
  end

  defp renaming_option(nil), do: []

  defp renaming_option(path) do
    [renaming: Argus.Values.Renaming.read!(Path.expand(path))]
  rescue
    error in [ArgumentError, Code.LoadError] -> Mix.raise("argus: " <> Exception.message(error))
  end

  defp engine_option(nil), do: []
  defp engine_option("generic"), do: [engine: :generic]
  defp engine_option("compiled"), do: [engine: :compiled]
  defp engine_option(other), do: Mix.raise("argus: --engine is generic or compiled, not #{other}")

  defp print_measure(measure, against) do
    before = against && Enum.find(against, &(&1.program == measure.program))

    cells = [
      "cold " <>
        change(
          &seconds/1,
          Bench.fastest(measure.cold_ms),
          before && Bench.fastest(before.cold_ms)
        ),
      "edit " <>
        change(&millis/1, Bench.median(measure.edit_ms), before && Bench.median(before.edit_ms)),
      "peak " <> change(&mb/1, measure.peak_bytes, before && before.peak_bytes),
      "kept " <> change(&mb/1, measure.bytes, before && before.bytes)
    ]

    outcome = if measure.outcome == "ok", do: "", else: "  " <> measure.outcome

    info(
      "#{String.pad_trailing(measure.program, 30)} #{measure.engine}×#{measure.workers}  " <>
        Enum.join(cells, "  ") <> "  #{map_size(measure.outputs)} outputs" <> outcome
    )
  end

  defp change(format, nil, _before), do: format.(nil)
  defp change(format, now, nil), do: format.(now)
  defp change(format, now, before) when before == 0, do: format.(now)

  defp change(format, now, before) do
    percent = round((now / before - 1) * 100)
    sign = if percent > 0, do: "+", else: ""
    "#{format.(now)} (#{sign}#{percent}%)"
  end

  defp seconds(nil), do: "-"
  defp seconds(ms), do: :erlang.float_to_binary(ms / 1000, decimals: 2) <> "s"
  defp millis(nil), do: "-"
  defp millis(ms), do: "#{round(ms)}ms"
  defp mb(nil), do: "-"
  defp mb(bytes), do: "#{div(bytes, 1_000_000)} MB"

  defp print_verdict(comparisons) do
    differing = Enum.reject(comparisons, &(&1.outputs == :same))

    if differing == [] do
      info(
        "argus: every output is the same rows as the saved run's (#{length(comparisons)} programs)"
      )
    else
      info("argus: outputs differ from the saved run's:")

      for %{program: program, outputs: outputs} <- differing,
          {relation, was, now} <- outputs do
        info("  #{program}: #{relation}: #{rows(was)} -> #{rows(now)} rows")
      end
    end
  end

  defp rows(nil), do: "none"
  defp rows(n), do: grouped(n)

  @arrangements 20
  @operators 12

  defp field(text) when is_binary(text), do: Argus.Tsv.escape(text)
  defp field(value), do: inspect(value)

  defp print_profile(report) do
    profile = report |> File.read!() |> :json.decode()
    info("")
    info("profile: #{grouped(profile["arranged"])} updates held in arrangements")
    info("  #{String.pad_leading("updates", 12)}  arrangement")

    for %{"name" => name, "updates" => updates} <-
          Enum.take(profile["arrangements"], @arrangements) do
      info("  #{String.pad_leading(grouped(updates), 12)}  #{name}")
    end

    info("  #{String.pad_leading("seconds", 12)}  operator")

    for %{"name" => name, "seconds" => seconds} <- Enum.take(profile["operators"], @operators) do
      info("  #{String.pad_leading(:erlang.float_to_binary(seconds, decimals: 3), 12)}  #{name}")
    end
  end

  defp grouped(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp status do
    info("rust:      " <> rust_status())
    info("flowlog:   #{Native.flowlog_revision()}")
    info("cache:     #{Toolchain.root()}")
    info("prebuilt:  " <> prebuilt_status())

    case Toolchain.stale(Toolchain.root(), Toolchain.current_key()) do
      [] ->
        :ok

      stale ->
        info(
          "others:    #{length(stale)} toolchain(s) of other sources or another Rust " <>
            "(#{megabytes(stale)} MB); `mix argus.gc` removes one no run has used for a month"
        )
    end

    case toolchain_status() do
      :not_built ->
        info("toolchain: not built; `mix argus.flowlog build` builds it")

      {:ok, toolchain} ->
        info("toolchain: #{toolchain.dir}")

        for path <- FlowLog.builtin_programs(),
            do:
              info(
                "  #{Path.relative_to(path, Argus.RuleTree.root())}: #{engine_status(toolchain, path)}"
              )

      {:error, reason} ->
        info("toolchain: unavailable: " <> FlowLog.describe_error(reason))
    end
  end

  defp rust_status do
    case {Toolchain.rust(), Prebuilt.offer()} do
      {{:ok, rust}, _} ->
        [release] = Regex.run(~r/^rustc .*$/m, rust.rustc_version)
        "#{release} (#{rust.cargo})"

      {{:error, reason}, {:ok, _}} ->
        "unavailable (#{rust_problem(reason)}): argus's own analyses need its prebuilt " <>
          "engines (below), and a program of your own runs in the generic engine they " <>
          "carry, or needs Rust"

      {{:error, reason}, {:error, _}} ->
        "unavailable: " <> Toolchain.describe(reason)
    end
  end

  defp rust_problem({:rust_missing, detail}), do: detail

  defp rust_problem({:rust_too_old, found, needed}),
    do: "found #{found}; #{needed} or newer is needed"

  defp prebuilt_status do
    case Prebuilt.offer() do
      {:ok, offer} ->
        held =
          case Prebuilt.local(offer) do
            {:ok, dir} ->
              "unpacked at #{dir}"

            :absent ->
              if Argus.Offline.offline?(),
                do: "not downloaded (offline)",
                else: "not downloaded yet"

            {:error, reason} ->
              "not used: " <> Prebuilt.describe(reason)
          end

        "#{offer.url} (#{div(offer.bytes, 1_000_000)} MB), #{held}"

      {:error, reason} ->
        "none: " <> Prebuilt.describe(reason)
    end
  end

  defp engine_status(toolchain, path) do
    case FlowLog.manifest(path) do
      {:ok, manifest} ->
        digest = FlowLog.program_digest(path, Enum.map(manifest.inputs, & &1.name))

        cond do
          Program.installed(toolchain, digest, Program.profile(path)) -> "built"
          manifest.generic -> "not built: runs in the generic engine"
          true -> "not built"
        end

      {:error, reason} ->
        "does not compile: " <> FlowLog.describe_error(reason)
    end
  end

  defp info(message), do: Mix.shell().info(message)

  defp describe(reason)
       when is_tuple(reason) and elem(reason, 0) in [:download_failed, :bad_bundle, :needs_target],
       do: Prebuilt.describe(reason)

  defp describe(reason), do: FlowLog.describe_error(reason)

  defp bundled_engines(toolchain, programs) do
    Enum.reduce_while(programs, {:ok, []}, fn path, {:ok, acc} ->
      case FlowLog.engine(path, progress: false) do
        {:ok, built} ->
          engine = Program.executable(toolchain, built.digest)
          manifest = Path.join(Path.dirname(engine), "manifest.json")
          program = Path.relative_to(path, Argus.RuleTree.root())
          {:cont, {:ok, acc ++ [{program, built.digest, engine, manifest}]}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  # Status reports a toolchain; it never builds or downloads one.
  defp toolchain_status do
    with key when is_binary(key) <- Toolchain.current_key(),
         true <- File.regular?(Path.join([Toolchain.root(), key, "bin", "argus-flowlog-tool"])) do
      FlowLog.toolchain(progress: false)
    else
      _ -> :not_built
    end
  end

  defp megabytes(dirs), do: div(Enum.sum(Enum.map(dirs, &bytes/1)), 1_000_000)

  defp bytes(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory}} ->
        path |> File.ls!() |> Enum.map(&bytes(Path.join(path, &1))) |> Enum.sum()

      {:ok, %File.Stat{size: size}} ->
        size

      {:error, _} ->
        0
    end
  end
end
