defmodule Argus do
  @moduledoc """
  BEAM program analysis via incremental Datalog (FlowLog).

  Argus extracts facts from BEAM bytecode and feeds them to Datalog rules
  for whole-program, multi-module analysis, each program compiled by
  FlowLog into a Differential Dataflow engine that keeps its results up
  to date as the facts change (`Argus.FlowLog`). The pipeline is:

      .beam files → normalize → emit facts → FlowLog engines → results

  ## Quick start

      # Find two owners of one relationship across supervisor branches.
      Argus.analyze([MyApp.Supervisor, MyApp.Worker], :coupling)

      # Find ETS tables created without heir protection.
      Argus.analyze([MyApp.Cache], :ets)

      # Run rules of your own, written as a rule module (`Argus.Analysis`).
      Argus.analyze([MyApp.Worker], {:rules, MyApp.Rules.Unused})

      # Run every built-in analysis and get structured findings.
      Argus.run_analyses([MyApp.Supervisor, MyApp.Worker])

  ## What is the API

  argus is 0.x. What a caller is meant to rest on, by who calls it; the
  documentation groups the modules the same way:

    * **A project** runs `mix argus`, the `:argus` compiler or the
      `argus` escript, configured under `argus:` (`Argus.Config`), and
      collects what they keep with `mix argus.gc` (`Argus.Store`,
      `Argus.Env`).
    * **A script or a tool** calls this module: `run_analyses/2`,
      `analyze/3`, `locate/3`, `facts/3`, and reads `Argus.Findings`,
      `Argus.Located`, `Argus.FlowLog.Refusal`, `Argus.Report`; a tool
      that keeps a project's graph between runs calls `Argus.Driver`.
    * **A package of analyses** implements `Argus.Analysis`,
      `Argus.Package` and `Argus.Extractor` (with `Argus.Extractor.*`,
      `Argus.Instr`, `Argus.InstrId`, `Argus.Cfg`), writes its rules in
      Herbrand over `Argus.Rules.*` and `Argus.Schema`, builds findings
      with `Argus.Findings`, solves a program alone with
      `Argus.FlowLog.solve/3`, and looks at what a run derived in a
      bundle (`Argus.Debug`).
    * **A reader of raw facts** uses `Argus.Facts`, `Argus.Values`,
      `Argus.Pipeline.extract/2`, `Argus.FactsDir` to keep the facts as
      a directory of files and solve an analysis over it (`Argus.Tsv`
      is the text of its files), and `Argus.Transcript.Function` for the
      labels a BEAM file's own disassembly shows.

  Those modules are the ones with a page here. Everything else is how
  argus works (the query graph under `Argus.Graph`, the pipeline's
  stages, argus's own extractors and analysis modules, the engine host
  under `Argus.FlowLog`): such a module says `@moduledoc false`, keeps
  its documentation as a comment for whoever reads the source, and is
  changed without notice. What a documented function or type names is
  documented too. Herbrand says what it promises itself (`Herbrand`,
  "What is promised").

  ## Architecture

  Layer 1 (generic) walks every BEAM instruction and emits base facts about
  instructions, registers, control flow, and calls. Layer 2 (domain extractors)
  produces higher-level semantic facts by interpreting OTP patterns, supervision
  trees, and other BEAM-specific constructs.

  Both layers feed the engines, which evaluate Datalog rules and return
  derived relations as results.
  """

  @doc """
  Runs an analysis against the given modules.

  See `Argus.Analysis.run/3` for details.
  """
  @spec analyze(
          [atom() | String.t()],
          Argus.Analysis.analysis() | Argus.Analysis.packaged(),
          keyword()
        ) ::
          Argus.FlowLog.Refusal.outcome(Argus.Analysis.result())
  defdelegate analyze(modules, analysis, opts \\ []), to: Argus.Analysis, as: :run

  @doc """
  Places findings in the modules' source: the file, the line and the
  line a span ends on, for each finding and each of its related frames
  (`Argus.Located`).

  For findings a caller built from rows it solved itself: the rows of
  `analyze/3` for a rule module, made findings by
  `Argus.Findings.build/2` with the caller's analysis module. Findings
  name instructions, functions and modules and never lines, and a rule
  reads no line (`line_info` is handed to no solve); this is the step
  that finds them, from each module's line table. Over the store the
  solve used (`store:`, as `analyze/3` takes it) no module is extracted
  again.

      {:ok, rows} = Argus.analyze(modules, {:rules, MyApp.Rules.Wide})
      findings = Argus.Findings.build(MyApp.Analyses.Wide, rows)
      {:ok, located} = Argus.locate(modules, findings)

      for placed <- located do
        finding = placed |> Argus.Located.refine() |> Argus.Located.to_finding()
        {finding.file, finding.line, finding.title}
      end

  What `locate/3` answers is placed by the bytecode alone, not yet
  refined: `Argus.Located.refine/1` is the last step every report of
  argus's takes (the token a finding names in its line, the end of a
  block); `Argus.Located.to_finding/1` writes the place into the
  finding and its frames, as `run_analyses/2` returns them (refined),
  and `Argus.Located.from_finding/1` takes it out again, for a caller
  that wants the one shape from both. A finding anchored
  outside `modules` has no file. `run_analyses/2` does all of this in
  one call for an analysis module (`Argus.Analysis`, "An analysis of a
  package's own").

  Takes `:store` and `:manifest` (`Argus.Run`).
  """
  @spec locate([atom() | String.t()], [Argus.Findings.finding()], keyword()) ::
          {:ok, [Argus.Located.t()]} | {:error, term()}
  defdelegate locate(modules, findings, opts \\ []), to: Argus.Run

  @doc """
  One fact relation of the given modules, through the query graph: what
  argus read off their bytecode for it, each fact a list of its columns
  in the order the schema declares them (`Argus.Schema.columns/1`).

      {:ok, facts} = Argus.facts([MyApp.Cache], :function_def)
      for [func, _module, name, arity | _rest] <- facts, do: {func, name, arity}

  Every value is read: a function is its ID (`"Mod:name/arity"`), any
  other union value a tuple that opens with its constructor's name
  (`t:Argus.Values.value/0`), and every other column the text the fact
  holds. No column holds an id, so nothing is decoded after.

  The modules are atoms or `.beam` paths, as `analyze/3` takes them.
  The facts are read through the graph's store, so a module that has
  not changed since a call before is not extracted again: a caller that
  keeps to a store of its own names it with `:store`, and one that
  keeps a session's state between calls with `:manifest` (`Argus.Run`).
  `:extractors` names a package's extractors, whose relations are read
  the same way.

  A relation is a fact relation of the schema (`Argus.Schema.names/0`)
  or of an extractor named: any other name raises `ArgumentError`, and
  so does a relation a stage derives, which is no fact. Several
  relations at once, as a map by name, are `Argus.Pipeline.extract/2`'s
  to answer; a database a frontend already holds is read with
  `Argus.Graph.Relations.rows/3`.
  """
  @spec facts([atom() | String.t()], atom(), keyword()) ::
          {:ok, [[String.t() | Argus.Values.value()]]} | {:error, term()}
  defdelegate facts(modules, relation, opts \\ []), to: Argus.Run

  @doc """
  Runs analyses and returns structured findings.

  Extracts facts from the given modules (atoms or `.beam` paths) once,
  evaluates each selected analysis against them, and converts every result
  row into a finding with severity, prose, and code anchors.

  See `Argus.Findings.run/2` for options and the degradation contract.

      {:ok, findings} = Argus.run_analyses([MyApp.Cache], analyses: [:ets])
      Enum.each(findings.findings, &IO.puts(&1.title))
  """
  @spec run_analyses([atom() | String.t()], keyword()) ::
          {:ok, Argus.Findings.t()} | {:error, term()}
  defdelegate run_analyses(modules, opts \\ []), to: Argus.Findings, as: :run
end
