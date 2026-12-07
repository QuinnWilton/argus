defmodule Argus.FactsDir do
  @moduledoc """
  The facts-directory route: an analysis's rules solved over facts that
  are files in a directory, for a caller that keeps the directory.

  `Argus.run_analyses/2` and `Argus.analyze/3` extract and solve through
  the query graph and hand back rows; nothing of theirs is a directory.
  This is the same run in steps a caller holds apart:

    * `extract/3` writes a directory for some analyses: a
      `<relation>.facts` file for every relation their producers write
      (`Argus.Tsv`, `Argus.Facts.Format`), and the stages the analyses
      read;
    * `run_rules/3` solves one analysis over a directory, `extract/3`'s
      or one written by hand (`Argus.Pipeline.run/3`, `mix argus.flowlog
      facts`), deriving any stage the directory lacks first;
    * `input_relations/2` says which relations an analysis reads, for a
      caller that projects a directory down to them.

  ## The stages

  The analyses read relations a program of argus's derives once for all
  of them, each into the directory, beside the facts:

    * **Stage 0** (`Argus.Rules.Stage0`) derives the shared call graph
      (`stage0_relations/0`: `call_edge` and the relations beside it), so
      no analysis re-derives it and the volatile instruction-level
      relations stay out of every analysis's input set
      (`derive_stage0/2`).
    * **Arguments** (`Argus.Rules.Arguments`) derives what the argument
      facts say of each call (`arguments_relations/0`: the calls argus
      knows by name, what a call hands its callee, what it does), beside
      stage 0 and over the facts alone (`derive_arguments/2`).
    * **Points-to** (`Argus.Rules.PointsTo`), when an analysis reads it,
      derives which objects a variable can hold
      (`points_to_relations/0`): the fixpoint is most of a solve over a
      large program, and it is the same for every analysis that asks. A
      program whose full fixpoint outgrows the stage's budget runs it
      selective instead (`Argus.Rules.PointsToSelective`, see
      `derive_points_to/2`).
    * **Values** (`Argus.Rules.Values`), when an analysis reads it,
      derives which literals each parameter may hold
      (`values_relations/0`, `derive_values/2`).

  What each stage writes is not listed here: it is read off the stage's
  program, so a relation a stage newly outputs is published, required
  and routed with no list to add it to. The query graph derives the
  stages itself, over its store, and calls nothing here.
  """

  alias Argus.Analysis
  alias Argus.Analysis.Catalog
  alias Argus.FlowLog.Values
  alias Argus.Staged
  alias Argus.StageFallback

  @doc """
  Extracts facts from the given modules once, for one or more analyses,
  into a directory of their own: every relation the analyses' producers
  write, stage 0's call graph, the arguments stage's relations, and the
  points-to stage when one of them reads it. The directory feeds
  `run_rules/3` for each of the analyses without re-extraction; the
  caller removes it (and its parent) when done.

  The modules are read through the query graph's store (`:store`, as
  `Argus.analyze/3` takes it), so a module that has not changed since a
  call before is not extracted again.
  """
  @spec extract(modules :: [atom() | String.t()], [Analysis.analysis()], keyword()) ::
          {:ok, Path.t()} | {:error, term()}
  def extract(modules, analyses, opts \\ []) when is_list(analyses) do
    Enum.each(analyses, &Catalog.named!(&1, "Argus.FactsDir.extract/3"))
    Argus.Run.extract_facts(modules, analyses, opts)
  end

  @doc """
  The relations an analysis actually reads, as FlowLog resolves them.

  Read from the program's manifest (`Argus.FlowLog.manifest/2`), which
  FlowLog's front end and planner produce after pruning every relation
  no output reaches: the source over-approximates (declared inputs that
  are never read survive in it), and following `.include` by hand
  under-approximates. The manifest's inputs are the relations the
  engine genuinely loads.

  Incremental consumers use this to project a per-analysis fact directory,
  so an analysis only re-solves when a relation it truly reads has moved.

  Returns `{:ok, [relation_name]}` or `{:error, reason}`.
  """
  @spec input_relations(Analysis.analysis(), keyword()) :: {:ok, [String.t()]} | {:error, term()}
  def input_relations(analysis, opts \\ []) do
    Catalog.named!(analysis, "Argus.FactsDir.input_relations/2")
    known!(opts, [:store, :progress], "input_relations/2")
    program_inputs(analysis, opts)
  end

  # `input_relations/2` for a program as argus's own code names it
  # (`t:Argus.Analysis.Catalog.program/0`): a debug bundle's text and a
  # program the graph keys by its file are asked here.
  @doc false
  @spec program_inputs(Catalog.program(), keyword()) :: {:ok, [String.t()]} | {:error, term()}
  def program_inputs(analysis, opts \\ []) do
    with_program_store(analysis, Keyword.get(opts, :store), fn store ->
      with {:ok, rules_path} <- Catalog.rules_path(analysis, store: store) do
        Argus.FlowLog.input_relations(rules_path, Keyword.take(opts, [:progress]))
      end
    end)
  end

  # The store a rule module's program is written under by a call that
  # opens no session: the one it names, else the default, and under
  # `ARGUS_NO_CACHE` a temporary one that goes with the call, as a
  # run's does. Nothing else is written, so only a rule module needs
  # one.
  defp with_program_store({:rules, _module}, nil, fun) do
    if Argus.Store.keep?() do
      fun.(nil)
    else
      store = Roux.Blob.temporary()

      try do
        fun.(store)
      after
        Roux.Blob.destroy(store)
      end
    end
  end

  defp with_program_store(_analysis, store, fun), do: fun.(store)

  # What `run_rules/3` takes: its own two, whether the directory's
  # stages are the caller's (`stage0: :provided`), and the solve's
  # (`Argus.FlowLog.run/3`).
  @run_options [
    :inputs,
    :store,
    :stage0,
    :timeout,
    :workers,
    :output_dir,
    :profile,
    :engine,
    :progress
  ]

  @doc """
  Runs a single analysis's Datalog rules against an existing facts directory.

  The facts directory must contain `.facts` files for every relation the
  compiled program reads as input — `extract/3` guarantees this when the
  analysis was included in its analyses list.

  `:inputs` gives a rule module the rows of inputs of its own
  (`t:Argus.Analysis.inputs/0`), which then need no file. `:store` is the blob store a
  rule module's program is written under (a `Roux.Blob`, or the root of
  one; the default store without it): the one thing a solve over a
  facts directory keeps. Under `ARGUS_NO_CACHE` a call that names no
  store keeps nothing: the program is written in a temporary store that
  goes with the call.

  The solve's own options are `Argus.FlowLog.run/3`'s (`:timeout`,
  `:workers`, `:output_dir`, `:profile`), with `:engine` (`:auto`,
  `:compiled` or `:generic`) and `:progress`. `stage0: :provided` says
  the directory holds its stages' relations already, and none is
  derived. Any other option raises `ArgumentError`, naming it.

  Returns `{:ok, results}`, `{:refused, refusal}` where the program's
  own limits say there is no answer (`Argus.FlowLog.Refusal`), or
  `{:error, reason}`.
  """
  @spec run_rules(Path.t(), Analysis.analysis(), keyword()) ::
          Argus.FlowLog.Refusal.outcome(Analysis.result())
  def run_rules(facts_dir, analysis, opts \\ []) do
    Catalog.named!(analysis, "Argus.FactsDir.run_rules/3")
    known!(opts, @run_options, "run_rules/3")
    run_program(facts_dir, analysis, opts)
  end

  # An option a call does not take is refused, as the calls over the
  # graph refuse one (`Argus.Run.check_options!/2`): `timout: 600_000`
  # would otherwise solve under the default timeout.
  defp known!(opts, known, function) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError,
            "Argus.FactsDir.#{function} takes its options as a keyword list, not " <>
              inspect(opts)
    end

    case Enum.uniq(Keyword.keys(opts)) -- known do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "Argus.FactsDir.#{function} takes no option " <>
                Enum.map_join(unknown, ", ", &"`#{inspect(&1)}`") <>
                ": its options are " <> Enum.map_join(known, ", ", &"`#{inspect(&1)}`")
    end
  end

  # `run_rules/3` for a program as argus's own code names it
  # (`t:Argus.Analysis.Catalog.program/0`): text in a file is solved
  # within what text can say. It includes nothing, so it declares each
  # relation it reads, and it reads no relation that holds a union
  # value, which only a rule module's declared types read back
  # (`{:error, {:valued_relation, relation, path}}`).
  @doc false
  @spec run_program(Path.t(), Catalog.program(), keyword()) ::
          Argus.FlowLog.Refusal.outcome(Analysis.result())
  def run_program(facts_dir, analysis, opts \\ []) do
    {inputs, opts} = Keyword.pop(opts, :inputs)
    {store, opts} = Keyword.pop(opts, :store)

    with_program_store(analysis, store, fn store ->
      with {:ok, analysis} <- Catalog.written(analysis, inputs, store: store),
           {:ok, rules_path} <- Catalog.rules_path(analysis),
           :ok <- reads_text(rules_path),
           :ok <- ensure_stage0(facts_dir, opts),
           :ok <- ensure_arguments(facts_dir, opts),
           :ok <- ensure_points_to(facts_dir, [analysis], opts),
           :ok <- ensure_values(facts_dir, [analysis], opts) do
        Argus.FlowLog.run(facts_dir, rules_path, opts)
      end
    end)
  end

  # A program with no sidecar is `.dl` text (or a rule module that
  # declares a valued column as text): it cannot read a relation that
  # holds union values, which are ids it has no rows for.
  defp reads_text(rules_path) do
    with :none <- Values.read(rules_path),
         {:ok, inputs} <- Argus.FlowLog.input_relations(rules_path),
         relation when relation != nil <- Enum.find(inputs, &valued?/1) do
      {:error, {:valued_relation, relation, rules_path}}
    else
      _plan_or_no_valued_input -> :ok
    end
  end

  @doc """
  Whether a relation holds union values: a fact relation of the schema,
  or one a stage publishes, with a column of a union type, or the
  given relation of a type's constructor. A program reads one only
  with the type declared (a rule module that includes argus's own,
  `Argus.Analysis.Catalog.written/1`); `.dl` text is refused it by name
  (`{:valued_relation, relation, path}`).
  """
  @spec valued?(String.t()) :: boolean()
  def valued?(relation) when is_binary(relation) do
    valued = fn columns ->
      Enum.any?(columns, fn {_name, kind} -> Argus.Values.type_of(kind) != nil end)
    end

    case Argus.Staged.columns(relation) do
      {:ok, columns} ->
        valued.(columns)

      :error ->
        Enum.any?(Map.keys(Argus.Schema.valued()), &(Atom.to_string(&1) == relation)) or
          Enum.any?(
            Argus.Values.given(Argus.Schema.types()),
            &(Atom.to_string(&1.name) == relation)
          )
    end
  end

  @doc """
  Derives the stage-0 relations into an existing facts directory.

  Stage 0 is the shared call graph (`call_edge`): every client analysis
  needs it, and before stratification each one re-derived it inside its
  own solve from the layer-1 bytecode relations. Deriving it once here
  removes that redundancy, and — more importantly for incremental
  consumers — keeps `instruction`, `remote_call` and friends out of the
  input set of analyses that only reason about supervision structure.

  `run_rules/3` derives it when a directory lacks it. Its output is markedly more stable than its
  inputs: it moves only when the *call* structure changes, not when a
  function body does.

  Writes the `stage0_relations/0` files into `facts_dir`, none when it
  fails. The solver writes them into a directory of its own, and each
  is renamed into place whole, so a reader of `facts_dir` never sees one
  being written. Idempotent, and safe beside another derivation into
  the same directory: re-running replaces each file with the same
  content for the same inputs.

  `:rules_path` selects an editable copy of the stage program for a debug
  reproduction. It defaults to the shipped program and changes no global state.

  `keep: true` leaves a relation's file as it is where the directory
  already has one, and writes only the others: a directory built by hand
  that states some of the stage's relations itself keeps what it states.
  """
  @spec derive_stage0(Path.t(), keyword()) :: :ok | {:error, term()}
  def derive_stage0(facts_dir, opts \\ []) do
    # Argus.Rules.Stage0 names its outputs' files `.facts`, so the directory they land in
    # is directly reusable as a fact directory.
    result =
      with {:ok, _results, aside} <-
             solve_aside(facts_dir, Keyword.get(opts, :rules_path, stage0_rules_path()), opts) do
        try do
          rules_path = Keyword.get(opts, :rules_path, stage0_rules_path())

          publish(
            {aside, rules_path},
            facts_dir,
            Staged.relations(:stage0),
            Keyword.get(opts, :keep, false)
          )
        after
          File.rm_rf(aside)
        end
      end

    case result do
      :ok -> :ok
      {:refused, refusal} -> {:error, {:stage0, {:refused, refusal}}}
      {:error, reason} -> {:error, {:stage0, reason}}
    end
  end

  @doc """
  Derives the arguments stage's relations into an existing facts
  directory: what the argument facts say of each call
  (`arguments_relations/0`).

  The stage reads the facts alone, none of stage 0's outputs, so it is
  derived before or after stage 0. `run_rules/3` derives
  it when a directory lacks it. It writes its
  files as `derive_stage0/2` does: aside, each renamed into place whole,
  none when it fails.

  `:rules_path` selects an editable copy of the stage program, as it
  does for stage 0.

  `keep: true` leaves a relation's file as it is where the directory
  already has one, and writes only the others: a directory built by hand
  that states some of the stage's relations itself (a call's `sync_call`
  row, written where the rules would have derived it from the call's
  arguments) keeps what it states.
  """
  @spec derive_arguments(Path.t(), keyword()) :: :ok | {:error, term()}
  def derive_arguments(facts_dir, opts \\ []) do
    result =
      with {:ok, _results, aside} <-
             solve_aside(
               facts_dir,
               Keyword.get(opts, :rules_path, arguments_rules_path()),
               opts
             ) do
        try do
          publish(
            {aside, Keyword.get(opts, :rules_path, arguments_rules_path())},
            facts_dir,
            Staged.relations(:arguments),
            Keyword.get(opts, :keep, false)
          )
        after
          File.rm_rf(aside)
        end
      end

    case result do
      :ok -> :ok
      {:refused, refusal} -> {:error, {:arguments, {:refused, refusal}}}
      {:error, reason} -> {:error, {:arguments, reason}}
    end
  end

  # A stage solved over `facts_dir` into a directory of its own inside
  # it, never into `facts_dir` itself: `{:ok, results, aside}`, the
  # outputs in `aside` for `publish/3`, or the solve's error (`aside`
  # gone). Inside, so a rename moves each output into place: the same
  # volume, whoever made the directory.
  defp solve_aside(facts_dir, rules_path, opts) do
    aside = Path.join(facts_dir, ".stage-#{:os.getpid()}-#{System.unique_integer([:positive])}")

    case File.mkdir(aside) do
      :ok ->
        try do
          Argus.FlowLog.run(facts_dir, rules_path, Keyword.put(opts, :output_dir, aside))
        rescue
          exception ->
            File.rm_rf(aside)
            reraise exception, __STACKTRACE__
        else
          {:ok, results} ->
            {:ok, results, aside}

          # A refusal or a failure: nothing in `aside` is an answer.
          unsolved ->
            File.rm_rf(aside)
            unsolved
        end

      {:error, reason} ->
        {:error, {:mkdir_failed, aside, reason}}
    end
  end

  # Each `.facts` file a stage wrote into `aside`, renamed into
  # `facts_dir` over what is there: `required` names the relations it
  # must have written. A reader of `facts_dir` sees each file whole, the
  # old one or the new, never one being written.
  #
  # Never solved in place: a directory can have several readers and
  # writers at once. A caller may name fact directories by their content,
  # so every solve over the same facts derives the same stage into the
  # same one. An engine opens an output truncated and writes it where it
  # stands, so a reader there would see a file cut short; and a stage's
  # report (the hub objects a selective points-to stage names), read
  # back and removed from there, would be removed from under another
  # derivation that has written it and not yet read it.
  #
  # With `keep?`, a file `facts_dir` already has stays as it is.
  #
  # A stage whose program holds union values (the one at `rules_path`
  # has a sidecar, `Argus.FlowLog.Values`) publishes ids, and hands the
  # rows of the values they stand for on with them: each constructor's
  # rows it wrote, put with the given rows `facts_dir` holds
  # (`Argus.FlowLog.Values.hand_on/3`), where the programs after it are
  # given them from.
  defp publish({aside, rules_path}, facts_dir, required, keep? \\ false) do
    with {:ok, names} <- File.ls(aside) do
      written = names |> Enum.filter(&String.ends_with?(&1, ".facts")) |> Enum.sort()

      case Enum.reject(required, &("#{&1}.facts" in written)) do
        [] ->
          with :ok <- hand_on(rules_path, aside, facts_dir) do
            written
            |> Enum.reject(&(keep? and File.exists?(Path.join(facts_dir, &1))))
            |> rename_each(aside, facts_dir)
          end

        [missing | _] ->
          {:error, {:missing_output, missing}}
      end
    end
  end

  defp hand_on(rules_path, aside, facts_dir) do
    case Values.read(rules_path) do
      {:ok, plan} -> Values.hand_on(plan, aside, facts_dir)
      :none -> :ok
      {:error, _} = error -> error
    end
  end

  defp rename_each(names, from, to) do
    Enum.reduce_while(names, :ok, fn name, :ok ->
      case File.rename(Path.join(from, name), Path.join(to, name)) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:publish_failed, name, reason}}}
      end
    end)
  end

  @doc "The path to the stage-0 rules file."
  @spec stage0_rules_path() :: Path.t()
  def stage0_rules_path, do: Argus.RuleTree.path("stage0.dl")

  @doc """
  The relations stage 0 writes (`Argus.Staged.relations/1`); a directory
  holding every one is staged.
  """
  @spec stage0_relations() :: [String.t()]
  def stage0_relations, do: Staged.relations(:stage0)

  defp arguments_rules_path, do: Argus.RuleTree.path("arguments.dl")

  @doc """
  The relations the arguments stage writes
  (`Argus.Staged.relations/1`).
  """
  @spec arguments_relations() :: [String.t()]
  def arguments_relations, do: Staged.relations(:arguments)

  @doc """
  Derives the points-to stage into an existing facts directory that
  stage 0 has been derived into.

  Points-to (`Argus.Rules.Clientlib.Processes`) is a whole-program
  fixpoint, and every analysis that asks which process a pid can be
  used to derive it inside its own solve: over a large program, most of
  the solve, and the same rows each time. This derives them once, and
  the analyses read `points_to_relations/0` as facts
  (`Argus.Rules.Staged.PointsTo`).

  Like stage 0, an incremental consumer calls it directly and memoizes
  the result: its outputs move only when a process or a resolved target
  does, not on every edit that renumbers the instructions it reads.

  The stage is field-sensitive within a budget: `points_to_rules_path/0`
  holds its fixpoint to 100,000 rows of what a variable may point to and
  of what a term's field may hold, where the largest of twenty programs
  it was measured on holds 45,000. A program whose helpers merge most of
  its terms into one value grows past that with the square of those
  terms (Ash: 13 million rows after thirteen minutes) and runs selective
  instead (`points_to_selective_rules_path/0`): the hub objects (held by
  more than one variable in a hundred) are resolved by a
  field-insensitive pass, a superset of their full rows, and every other
  object field-sensitively. The budget is the program's `limit`
  statements, which the engine enforces by the rows a relation holds: a
  relation at exactly its limit fits, and one row more refuses the solve
  (`.limitsize`). So which stage runs is a function of the facts: the
  same facts run the same stage on any machine, under any load, afresh
  or from a store. `points_to_mode.facts` says which one wrote the
  relations, and a warning names the hub objects a selective stage
  resolved field-insensitively. The engine stops a fixpoint as a
  relation grows past the budget, so a program that outgrows it pays for
  the full stage only until it does, before the selective one runs,
  within the solve's timeout.

  A selective stage that outgrows the budget too runs field-insensitive
  (`Argus.Rules.PointsToFieldInsensitive`): every object resolved by
  the field-insensitive pass, whose rows grow with the program's
  variables and objects rather than with its terms. Where the terms merge
  into each other, each holding every other's fields, the selective
  stage outgrows the budget whichever objects it resolves
  field-sensitively; the field-insensitive one answers for every object
  what the selective one answers for a hub, and the run's notice says so
  (`Argus.Report.Notice`).

  A stage that outgrows the budget even field-insensitive, or does not finish
  within `:timeout`, fails with a warning, `{:error,
  {:points_to, reason}}`, and the analyses that read it degrade
  (`Argus.Findings.run/2`): time can fail the stage, never change what
  it answers. The budget holds var_points_to and field_points_to, which
  the field-insensitive stage leaves nearly empty; its own pass
  (field_insensitive_points_to, 2.8 million rows on Ash's selective
  stage) has no row budget, and a program it outgrows fails at
  `:timeout`.

  Writes the `points_to_relations/0` files into `facts_dir`, each renamed
  into place whole (as stage 0's, `derive_stage0/2`), and none when it
  fails: a failure leaves the directory as it found it. What the stage
  reports (its hub objects) is read back, never left among the facts. Idempotent, and safe beside another derivation into
  the same directory.

  `:rules_path`, `:selective_rules_path` and
  `:field_insensitive_rules_path` select copied stage programs for a
  debug reproduction. All default to the shipped programs. The same
  budget policy and publication contract apply to those copies.
  """
  @spec derive_points_to(Path.t(), keyword()) :: :ok | {:error, term()}
  def derive_points_to(facts_dir, opts \\ []) do
    # Each solve over `facts_dir` into a directory of its own; the last
    # one's outputs are the stage's, any before it (a full stage that
    # outgrew its budget: what it had reached, none of it an answer)
    # are discarded with it.
    solve = fn rules_path, {dir, asides} ->
      with {:ok, results, aside} <- solve_aside(dir, rules_path, opts),
           do: {:ok, results, {dir, [{aside, rules_path} | asides]}}
    end

    {result, asides} =
      case StageFallback.points_to(
             solve,
             {facts_dir, []},
             Keyword.get(opts, :rules_path, points_to_rules_path()),
             Keyword.get(opts, :selective_rules_path, points_to_selective_rules_path()),
             Keyword.get(
               opts,
               :field_insensitive_rules_path,
               points_to_field_insensitive_rules_path()
             )
           ) do
        {:ok, {_dir, [ran | _] = asides}, _mode} ->
          {publish(ran, facts_dir, Staged.relations(:points_to)), asides}

        {:error, reason, {_dir, asides}} ->
          {{:error, reason}, asides}
      end

    Enum.each(asides, fn {aside, _rules_path} -> File.rm_rf(aside) end)

    case result do
      :ok -> :ok
      {:error, reason} -> StageFallback.failed(:points_to, reason)
    end
  end

  @doc "The path to the points-to stage's rules file."
  @spec points_to_rules_path() :: Path.t()
  def points_to_rules_path, do: Argus.RuleTree.path("points_to.dl")

  @doc """
  The path to the selective points-to stage's rules file: what
  `derive_points_to/2` runs when the full stage outgrows its budget. A
  consumer that keys the stage on its programs keys it on this one too.
  """
  @spec points_to_selective_rules_path() :: Path.t()
  def points_to_selective_rules_path, do: Argus.RuleTree.path("points_to_selective.dl")

  # What `derive_points_to/2` runs when even the selective stage
  # outgrows its budget.
  defp points_to_field_insensitive_rules_path,
    do: Argus.RuleTree.path("points_to_field_insensitive.dl")

  @doc """
  The relations the points-to stage writes (`Argus.Staged.relations/1`):
  what the analyses read, whichever of the stage's programs wrote them.
  """
  @spec points_to_relations() :: [String.t()]
  def points_to_relations, do: Staged.relations(:points_to)

  @doc """
  Derives the values stage into an existing facts directory that stage
  0 has been derived into.

  The values stage (`Argus.Rules.Values`) is interprocedural constant
  propagation over `Argus.Extractors.TermFlow`'s variables: which
  literals each of the program's parameters may hold, through any chain
  of callers passing them on, which call spells each, and whether that
  set is complete. The analyses that ask read `values_relations/0` as
  facts (`Argus.Rules.Staged.Values`) rather than each propagating
  literals through the calls it cares about.

  Held to a budget as the points-to stage is (`Argus.StageFallback.values/4`):
  a program whose closure outgrows it runs `Argus.Rules.ValuesUnknown`,
  which publishes no value and no complete set, and a warning says so.
  A stage that fails returns `{:error, {:values, reason}}`, and the
  analyses that read it degrade.

  `:rules_path` and `:unknown_rules_path` select copied programs for a
  debug reproduction.
  """
  @spec derive_values(Path.t(), keyword()) :: :ok | {:error, term()}
  def derive_values(facts_dir, opts \\ []) do
    solve = fn rules_path, {dir, asides} ->
      with {:ok, results, aside} <- solve_aside(dir, rules_path, opts),
           do: {:ok, results, {dir, [{aside, rules_path} | asides]}}
    end

    {result, asides} =
      case StageFallback.values(
             solve,
             {facts_dir, []},
             Keyword.get(opts, :rules_path, values_rules_path()),
             Keyword.get(opts, :unknown_rules_path, values_unknown_rules_path())
           ) do
        {:ok, {_dir, [ran | _] = asides}, _mode} ->
          {publish(ran, facts_dir, Staged.relations(:values)), asides}

        {:error, reason, {_dir, asides}} ->
          {{:error, reason}, asides}
      end

    Enum.each(asides, fn {aside, _rules_path} -> File.rm_rf(aside) end)

    case result do
      :ok -> :ok
      {:error, reason} -> StageFallback.failed(:values, reason)
    end
  end

  @doc "The path to the values stage's rules file."
  @spec values_rules_path() :: Path.t()
  def values_rules_path, do: Argus.RuleTree.path("values.dl")

  # What `derive_values/2` runs when the values stage outgrows its
  # budget: a program that knows no value.
  defp values_unknown_rules_path, do: Argus.RuleTree.path("values_unknown.dl")

  @doc "The relations the values stage writes (`Argus.Staged.relations/1`)."
  @spec values_relations() :: [String.t()]
  def values_relations, do: Staged.relations(:values)

  # Whether an analysis reads what the values stage writes, as
  # `reads_points_to?/2` says of points-to.
  @doc false
  @spec reads_values?(Catalog.program(), keyword()) :: boolean()
  def reads_values?(analysis, opts \\ []) do
    case program_inputs(analysis, opts) do
      {:ok, relations} -> Staged.reads?(:values, relations)
      {:error, _} -> true
    end
  end

  # Derives the values stage into `facts_dir` when one of `analyses` reads
  # it and it is not already there, as `ensure_points_to/3` does.
  @doc false
  @spec ensure_values(Path.t(), [Catalog.program()], keyword()) :: :ok | {:error, term()}
  def ensure_values(facts_dir, analyses, opts) do
    cond do
      Keyword.get(opts, :stage0, :auto) == :provided ->
        :ok

      Enum.all?(Staged.relations(:values), &File.exists?(Path.join(facts_dir, "#{&1}.facts"))) ->
        :ok

      not Enum.any?(analyses, &reads_values?/1) ->
        :ok

      true ->
        derive_values(facts_dir, opts)
    end
  end

  # Whether an analysis reads what the points-to stage writes, as FlowLog
  # resolves its inputs (`input_relations/2`). An analysis
  # whose inputs cannot be resolved is taken to read it: deriving the
  # stage then reports the real trouble.
  @doc false
  @spec reads_points_to?(Catalog.program(), keyword()) :: boolean()
  def reads_points_to?(analysis, opts \\ []) do
    case program_inputs(analysis, opts) do
      {:ok, relations} -> Staged.reads?(:points_to, relations)
      {:error, _} -> true
    end
  end

  # Derives the points-to stage into `facts_dir` when one of `analyses`
  # reads it and it is not already there.
  #
  # `stage0: :provided` in `opts` opts out, as it does for stage 0: a
  # caller that projects a directory per analysis supplies the staged
  # relations the analysis reads itself.
  @doc false
  @spec ensure_points_to(Path.t(), [Catalog.program()], keyword()) :: :ok | {:error, term()}
  def ensure_points_to(facts_dir, analyses, opts) do
    cond do
      Keyword.get(opts, :stage0, :auto) == :provided ->
        :ok

      Enum.all?(Staged.relations(:points_to), &File.exists?(Path.join(facts_dir, "#{&1}.facts"))) ->
        :ok

      not Enum.any?(analyses, &reads_points_to?/1) ->
        :ok

      true ->
        derive_points_to(facts_dir, opts)
    end
  end

  # Derives stage 0 into `facts_dir` unless it is already there.
  #
  # Analyses read the staged call graph, so it has to be there. Deriving it
  # only when absent keeps this a no-op on the hot path: `extract/3`
  # already staged it, and incremental callers supply a directory that
  # carries their own memoized copy. Hand-built fact directories — tests,
  # ad-hoc probes — get it derived on demand rather than having to know
  # about staging at all.
  #
  # `stage0: :provided` in `opts` opts out entirely, of this stage and of
  # the points-to one (`ensure_points_to/3`). A caller that projects a
  # fact directory down to exactly the relations one analysis reads knows
  # whether call_edge is among them; for an analysis that does not read it
  # the file is legitimately absent, and auto-deriving would fail on the
  # layer-1 facts such a directory deliberately omits.
  @doc false
  @spec ensure_stage0(Path.t(), keyword()) :: :ok | {:error, term()}
  def ensure_stage0(facts_dir, opts) do
    cond do
      Keyword.get(opts, :stage0, :auto) == :provided ->
        :ok

      Enum.all?(Staged.relations(:stage0), &File.exists?(Path.join(facts_dir, "#{&1}.facts"))) ->
        :ok

      # A relation of the stage the directory states itself is kept.
      true ->
        derive_stage0(facts_dir, Keyword.put(opts, :keep, true))
    end
  end

  # Derives the arguments stage into `facts_dir` unless it is already
  # there, as `ensure_stage0/2` does stage 0, and with the same opt-out
  # (`stage0: :provided`). A relation of the stage the directory states
  # itself is kept.
  @doc false
  @spec ensure_arguments(Path.t(), keyword()) :: :ok | {:error, term()}
  def ensure_arguments(facts_dir, opts) do
    cond do
      Keyword.get(opts, :stage0, :auto) == :provided ->
        :ok

      Enum.all?(
        Staged.relations(:arguments),
        &File.exists?(Path.join(facts_dir, "#{&1}.facts"))
      ) ->
        :ok

      true ->
        derive_arguments(facts_dir, Keyword.put(opts, :keep, true))
    end
  end
end
