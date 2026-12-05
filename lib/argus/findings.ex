defmodule Argus.Findings do
  @moduledoc """
  Findings: what an analysis reports, and how they are made.

  `run/2` (exposed as `Argus.run_analyses/2`) runs the selected
  analyses over the query graph (`Argus.Run`), and turns every
  output-relation row into a finding: a
  severity, a title and a detail, help lines saying what to change, and
  the most precise anchor the row allows — an instruction, else a
  function, else a module (`t:anchor/0`). A finding may carry related
  frames (a sibling, a callee, the other sites that do the same), and
  says where its evidence came from: `:structural` when every premise is
  a fact of the bytecode, `:heuristic` when a prior (`Argus.Priors`)
  supplied one. `analysis` names the concern that reported it.

  ## Building findings

  An analysis module's `finding/2` and `evidence/2` callbacks
  (`Argus.Analysis`) build with the functions here, so one alias
  serves them:

  - `new/4` (finding attributes), `related/3` (a frame), `heuristic/3`
    (marks attributes as resting on a prior).
  - `at_instr/1`, `at_where/1`, `at_func/1`, `at_mfa/3`, `at_module/1`,
    `at_site/2`, `at_site_in_func/3` and `module_atom/1` make anchors of the IDs a
    row carries (`Argus.Findings.Anchor`); an instruction's ID is looked
    up in the build's table (`Argus.Sites`), never read as text.
  - `call_name/1`, `api_name/2`, `message_text/1`, `elsewhere/2` and `rpc_api/1` write the
    facts' spellings as a reader does (`Argus.Findings.Names`); every finding's
    prose is put in plain names after it is built, so a builder need
    not.

  `build/2` turns a solve's rows into findings for embedders that solve
  the rules themselves; `dedupe_rows/2` is the row
  identity it applies.

  The code lives in submodules, delegated to from here:
  `Argus.Findings.Build` (rows to findings), `Argus.Findings.Rows`
  (which rows are one finding), `Argus.Findings.Evidence` (evidence
  rows as frames), `Argus.Findings.Anchor` and `Argus.Findings.Names`.

  ## Degradation

  The promise is degrade-, never crash-, and never silently:

  - No Rust to build the FlowLog engines with → `{:error,
    {:flowlog_unavailable, reason}}` up front (`Argus.FlowLog.Toolchain`).
  - Fact extraction failing (unknown module, unreadable `.beam`) →
    `{:error, reason}` — nothing could have run.
  - A single analysis erroring (rules bug, engine timeout) → a
    `degraded` entry naming the analysis and why, while every other
    analysis still runs and reports. Stage 0 failing grounds every
    analysis, so each gets that entry; the points-to stage failing
    (past `:timeout`, or past its row budget even field-insensitive)
    grounds the analyses that read it. A points-to stage that runs
    selective or field-insensitive is no failure: which stage runs is a function of the facts,
    not of time (`Argus.Analysis.Extraction.derive_points_to/2`), and
    the result says so in `notices` (`t:notice/0`), as it does of a
    values stage that ran knowing no value; a warning is logged too.
  - A package's analysis whose program cannot be written (its rule
    module is none, or the lowering refuses it) → a `degraded` entry
    for that analysis, and every other analysis still runs and reports.
  - A finding builder raising on a row it did not expect, or answering
    a finding under a name its module does not declare
    (`c:Argus.Analysis.analyses/1`) → that row is reported with its raw
    columns (a generic finding, or a generic frame for an evidence row,
    whose help says so) and the analysis gets a `degraded` entry as
    well as its `ran` one; every other row of the concern reports as
    usual. For a module that reports under several names, the row, the
    entry and the degradation are under the module's own name.
  - An extraction step failing on one module (an extractor raising on a
    shape it did not expect, a module outliving the per-module timeout)
    → an `extraction_errors` entry naming the module, the step and the
    error. The analyses still run over everything that was extracted,
    so they report, but a finding that needed the lost rows is missing:
    a consumer shows these beside the findings rather than as a failed
    analysis.
  """

  alias Argus.Analysis
  alias Argus.Findings.Anchor
  alias Argus.Findings.Build
  alias Argus.Findings.Names
  alias Argus.Findings.Rows
  alias Argus.InstrId

  defstruct findings: [], ran: [], degraded: [], extraction_errors: [], notices: []

  @typedoc "Finding severity, in decreasing order of urgency."
  @type severity :: :error | :warning | :info

  @typedoc "Code location attached to a finding, most precise field wins."
  @type anchor :: %{
          module: module() | nil,
          mfa: mfa() | nil,
          instr: InstrId.t() | nil
        }

  @typedoc """
  A column that holds an instruction or none (the facts' `where`,
  `Argus.Schema.Types`): `{:at, id}`, `{:nowhere}` where there is none to
  point at, `{:somewhere}` where there is one the bytecode did not show.
  """
  @type where :: {:at, String.t()} | {:nowhere} | {:somewhere}

  @typedoc """
  What closes a span (the facts' `span_end`, `Argus.Schema.Types`): the
  handler's last instruction, nothing, or a wrapper function.
  """
  @type span_end :: {:ends_at, String.t()} | {:unended} | {:wrapper, String.t()}

  @typedoc """
  A `message` value (`Argus.Schema.Types`) as a row holds it: the
  constructor's name and its fields.
  """
  @type message ::
          {:atom, String.t()}
          | {:tagged, String.t()}
          | {:literal, String.t()}
          | {:pinned}
          | {:port_data}
          | {:map}
          | {:any_tuple}
          | {:any}
          | {:dynamic}

  @typedoc "A row whose builder raised: its relation, the row, and the exception."
  @type failure :: %{relation: atom(), row: Analysis.row(), exception: Exception.t()}

  @typedoc """
  The source block an anchor sits in, for a consumer with the source to
  draw the span to when the bytecode gives no end: `:guard` (the
  `rescue`/`catch`/`after` clauses that guard the anchored call, to
  their `end`), `:receive` (the `receive do ... end` the anchor opens),
  `:clause` (the function clause the anchor heads, to its `end`),
  `:function` (every clause of the anchored function).

  Bytecode cannot tell a `rescue` from a `catch` — both are a `try`
  handler of class `:error` — so prose about a guard says `{guard}`
  where the keyword goes, and a consumer with the source puts the word
  it finds there (`Argus.Locate.Source.Elixir.guard_keyword/2`); one without
  reads it as `handler`.
  """
  @type block :: :guard | :receive | :clause | :function

  @typedoc """
  A labelled secondary location (sibling, supervisor, callee, ...).
  `to_instr` closes a span: the frame covers the lines from `instr` to
  it (a call and the catch that guards it). `at_source` refines the
  frame's line from the source as a finding's does (see `new/4`).
  """
  @type related :: %{
          required(:label) => String.t(),
          required(:module) => module() | nil,
          required(:mfa) => mfa() | nil,
          required(:instr) => InstrId.t() | nil,
          required(:to_instr) => InstrId.t() | nil,
          required(:to_block) => block() | nil,
          required(:at_source) => String.t() | nil,
          optional(:file) => String.t() | nil,
          optional(:line) => pos_integer() | nil,
          optional(:end_line) => pos_integer() | nil
        }

  @typedoc """
  Where a finding's evidence came from: `:structural` when every premise
  is a fact of the bytecode, `:heuristic` when a prior (`Argus.Priors`)
  supplied one. A heuristic finding carries the prior's probability in
  thousandths as `confidence`.
  """
  @type provenance :: :structural | :heuristic

  @typedoc """
  What an analysis module's `finding/2` callback returns. `floor`, when
  a builder sets it, is the lowest severity the tooling step may give
  the finding (`Argus.Findings.Tooling`); `build/2` drops it.
  """
  @type attrs :: %{
          optional(:floor) => severity(),
          severity: severity(),
          title: String.t(),
          detail: String.t(),
          module: module() | nil,
          mfa: mfa() | nil,
          instr: InstrId.t() | nil,
          at_label: String.t() | nil,
          at_source: String.t() | nil,
          to_instr: InstrId.t() | nil,
          to_block: block() | nil,
          help: [String.t()],
          related: [related()],
          provenance: provenance(),
          confidence: 0..1000 | nil
        }

  @typedoc """
  What kind of finding one is, within its analysis: the output relation
  that reported it (`"sync_call_fan_in"`), followed, where the relation
  reports several kinds, by what its analysis's `kind/2` reads off the
  row to tell them apart (`"effect_in_context/node"`,
  `"sink_reachable/atom/transitive/live_view"`). A kind is a stable name
  for tests, filters and tallies: a title can be reworded without moving
  it, and findings of one kind have one title.
  """
  @type kind :: String.t()

  @typedoc """
  A finding: `attrs` plus the analysis that produced it.
  """
  @type finding :: %{
          required(:analysis) => atom(),
          required(:severity) => severity(),
          required(:title) => String.t(),
          required(:detail) => String.t(),
          required(:module) => module() | nil,
          required(:mfa) => mfa() | nil,
          required(:instr) => InstrId.t() | nil,
          required(:at_label) => String.t() | nil,
          required(:at_source) => String.t() | nil,
          required(:to_instr) => InstrId.t() | nil,
          required(:to_block) => block() | nil,
          required(:help) => [String.t()],
          required(:related) => [related()],
          required(:provenance) => provenance(),
          required(:confidence) => 0..1000 | nil,
          required(:kind) => kind(),
          optional(:file) => String.t() | nil,
          optional(:line) => pos_integer() | nil,
          optional(:end_line) => pos_integer() | nil
        }

  @typedoc """
  Per-analysis run record for analyses that completed. `duration_ms`
  is what the analysis cost the run after extraction, and `load_ms` the
  part of it spent writing its program: none for one of argus's own,
  whose programs a build wrote, and for a package's analysis whose
  program another analysis of the run wrote first, or a run before.
  The names one module reports under share one run of its program, and
  each entry holds what that run cost.
  """
  @type ran_entry :: %{
          analysis: atom(),
          duration_ms: non_neg_integer(),
          load_ms: non_neg_integer(),
          finding_count: non_neg_integer()
        }

  @typedoc "Per-analysis degradation note for analyses that did not complete."
  @type degradation :: %{analysis: atom(), reason: term(), detail: String.t()}

  @typedoc """
  An extraction step that failed on a module (the `extraction_error`
  relation): `module` is nil when not even the beam's name could be read,
  and `source` is then its path. `step` is the extractor's module name or
  a pipeline stage (`"pipeline"` when the module lost all its facts);
  `reason` is the error on one line.
  """
  @type extraction_error :: %{
          module: module() | nil,
          source: String.t(),
          step: String.t(),
          reason: String.t()
        }

  @typedoc """
  What a stage the analyses read ran as, where it did not run in full:
  no failure, and something a reader of the findings should know.

    * `{:points_to_selective, hubs}` — the points-to stage outgrew its
      budget and ran selective, resolving the hub objects `hubs`
      field-insensitively (a sound superset of their full rows).
    * `{:points_to_field_insensitive, objects}` — the selective stage
      outgrew the budget too, and the stage ran field-insensitive:
      every object (`objects`) resolved that way.
    * `:values_unknown` — the values stage outgrew its budget and ran
      knowing no value.
  """
  @type notice ::
          {:points_to_selective, [String.t()]}
          | {:points_to_field_insensitive, [String.t()]}
          | :values_unknown

  @type t :: %__MODULE__{
          findings: [finding()],
          ran: [ran_entry()],
          degraded: [degradation()],
          extraction_errors: [extraction_error()],
          notices: [notice()]
        }

  @severities [:error, :warning, :info]

  @doc "Where a severity ranks: `:error` first."
  @spec severity_rank(severity()) :: 0..2
  def severity_rank(:error), do: 0
  def severity_rank(:warning), do: 1
  def severity_rank(:info), do: 2
  @blocks [:guard, :receive, :clause, :function]

  # ── Running (Argus.Run) ────────────────────────────────────────────

  @doc """
  Runs analyses against the given modules and returns structured findings.

  `modules` is a list of module atoms or paths to `.beam` files, exactly
  as `Argus.analyze/3` accepts. The run is made on the query graph
  (`Argus.Run`): each finding and related frame says where it is
  (`file`, `line`, `end_line`), refined by its source as every report
  is.

  ## Options

  - `:analyses` — a named set, or a list as a project's `analyses:`
    takes one (default `:all`; `Argus.Analysis.Selection` expands
    both). The sets are `Argus.Analysis.sets/0`'s: `:all` (every
    built-in analysis except `:coverage`, which measures the extractor
    pipeline rather than the analyzed code), `:default` (what the
    frontends run unconfigured), `:security`, `:effects` and `:otp`. In
    a list, an entry is a concern's name (`:startup`, `:mailbox`, ...),
    a set's name, which stands for its members (`[:default, :ets]`), an
    analysis of a package's own as its module, alone or with rows for
    its inputs (`{MyApp.Analyses.Slow, inputs: %{threshold: [[500]]}}`:
    `Argus.Analysis.Packaged`), a package, alone or with its options
    (`{MyPkg, unsupported_types: [:c128]}`: `Argus.Package`), which
    stands for the names its modules report under that are default, or
    a name a module in the list reports under. A package's extractors
    run, and its findings come back with the built-ins', each under the
    name it was reported under. An entry that names nothing is
    `{:error, {:unknown_analysis, entry}}`, a selection that is neither
    a set nor a list `{:error, {:invalid_analyses, value}}`.
  - `:store` — the blob store the facts and solves are kept in (a
    `Roux.Blob`, or its root; default `Argus.Store.default/0`): a run
    extracts only what no earlier run kept for the same code, and
    solves only what no earlier run solved over the same inputs.
  - `:manifest` — where the graph is kept between calls: a call after
    an edit runs only what the edit reached (`Argus.Run`).
  - `:concurrency` — analyses placed side by side (default: the
    scheduler count, capped at 4).
  - `:timeout` — how long a solve's commit may run (default five
    minutes); `:workers` — dataflow threads per engine (default by each
    solve's inputs: `Argus.FlowLog.workers/2`).
  - `:priors`, `:priors_opts` — the layer-3 priors (`Argus.Priors`).

  Any other option raises `ArgumentError`, naming the ones the call
  takes.

  Returns `{:ok, %Argus.Findings{}}` or `{:error, reason}` — see the
  moduledoc for the degradation contract.
  """
  @spec run(modules :: [atom() | String.t()], keyword()) :: {:ok, t()} | {:error, term()}
  def run(modules, opts \\ []) when is_list(modules) and is_list(opts),
    do: Argus.Run.run_analyses(modules, opts)

  @doc """
  The extraction errors recorded in a facts directory
  (`Argus.Analysis.extract_facts/3` writes them as `extraction_error`),
  in the order they were written. A directory without the file raises
  `Argus.MissingRelationError`: every extraction writes it, empty when
  nothing failed.
  """
  @spec extraction_errors(Path.t()) :: [extraction_error()]
  def extraction_errors(facts_dir) do
    path = Path.join(facts_dir, "extraction_error.facts")

    case File.read(path) do
      {:ok, content} ->
        for [mod, step, reason] <- Argus.Tsv.decode(content) do
          %{module: Anchor.module_atom(mod), source: mod, step: step, reason: reason}
        end

      {:error, reason} ->
        raise Argus.MissingRelationError, relation: "extraction_error", path: path, reason: reason
    end
  end

  # ── Building (Argus.Findings.Build, Rows, Evidence) ─────────────────

  @doc """
  Builds an analysis's findings from its solved output relations.

  `results` maps relation names (strings) to rows. Rows of a relation
  with a `:key` are deduplicated to one per finding; rows of an evidence
  relation become related frames of the finding they join instead of
  findings. Embedders that solve the rules themselves build through this so their findings equal `run/2`'s field for field.

  Relations the analysis does not declare as outputs (the intermediate
  relations a custom program also writes, say) are ignored, so the raw
  result of a solve can be passed as it is.

  An instruction's ID is read as it is spelled, which is what an
  embedder with rows and no program has to go by; a run of argus's looks
  each up in its program's table (`Argus.Sites`).
  """
  @spec build(module(), Analysis.result()) :: [finding()]
  def build(mod, results) when is_atom(mod) and is_map(results) do
    {findings, _failures} = Build.build(mod, results, Argus.Sites.spelled())
    findings
  end

  @doc """
  Deduplicates a relation's rows down to one per logical finding:
  `Argus.Findings.Rows.dedupe/2`. Embedders that count rows themselves
  (encore, planchette) go through it, or their counts drift from
  `run/2`'s.
  """
  @spec dedupe_rows(Analysis.output_relation(), [Analysis.row()]) :: [Analysis.row()]
  defdelegate dedupe_rows(relation, rows), to: Rows, as: :dedupe

  # ── Finding construction (used by analysis modules' finding/2) ─────

  @doc """
  Builds finding attributes.

  `opts`:

  - `:at` — an anchor from `at_instr/1`, `at_func/1`, `at_module/1`, or
    `at_mfa/3` (default: no anchor).
  - `:at_label` — what the anchor line IS, for renderers that excerpt the
    source ("supervision tree defined here"), so the annotation does not
    just repeat the title (default: `nil`).
  - `:to` — an anchor whose instruction closes the primary span: the
    finding covers the lines from `:at` to it, as one bracket, for a
    call and the catch that guards it (default: no span).
  - `:to_block` — the source block the anchor sits in (`t:block/0`), for
    a consumer with the source to close the span by when the bytecode
    gives no end — a catch whose bodies are literals has no line of its
    own (default: `nil`).
  - `:at_source` — a source fragment that carries the anchor the last
    step bytecode cannot: a consumer holding the source moves the anchor
    to the first line at or after the anchor's line that contains the
    fragment as a whole token. Every function an Ecto schema generates
    carries the `schema do` line, so the field's own line is only in the
    source; `":api_key"` names it. Consumers without the source ignore
    it (default: `nil`).
  - `:help` — resolution guidance, one string per suggestion, rendered by
    consumers as help trailers. Say what to change and toward what, in
    the row's own terms (default: `[]`).
  - `:related` — list of `related/2` entries (default: `[]`).
  - `:provenance` — `:structural` (default) or `:heuristic`, see `t:provenance/0`.
  - `:confidence` — a prior's probability in thousandths, for a heuristic
    finding (default: `nil`).
  """
  @spec new(severity(), String.t(), String.t(), keyword()) :: attrs()
  def new(severity, title, detail, opts \\ [])
      when severity in @severities and is_binary(title) and is_binary(detail) do
    anchor = Keyword.get(opts, :at, Anchor.empty())
    at_label = Keyword.get(opts, :at_label)
    at_source = Keyword.get(opts, :at_source)
    to_instr = Keyword.get(opts, :to, Anchor.empty()).instr
    to_block = Keyword.get(opts, :to_block)
    help = Keyword.get(opts, :help, [])
    provenance = Keyword.get(opts, :provenance, :structural)
    confidence = Keyword.get(opts, :confidence)

    unless is_nil(at_label) or is_binary(at_label) do
      raise ArgumentError, ":at_label must be a string, got: #{inspect(at_label)}"
    end

    check_at_source!(at_source)
    check_to_block!(to_block)

    unless is_list(help) and Enum.all?(help, &is_binary/1) do
      raise ArgumentError, ":help must be a list of strings, got: #{inspect(help)}"
    end

    unless provenance in [:structural, :heuristic] do
      raise ArgumentError,
            ":provenance must be :structural or :heuristic, got: #{inspect(provenance)}"
    end

    unless is_nil(confidence) or (is_integer(confidence) and confidence in 0..1000) do
      raise ArgumentError,
            ":confidence must be nil or an integer in 0..1000, got: #{inspect(confidence)}"
    end

    %{
      severity: severity,
      title: title,
      detail: detail,
      module: anchor.module,
      mfa: anchor.mfa,
      instr: anchor.instr,
      at_label: at_label,
      at_source: at_source,
      to_instr: to_instr,
      to_block: to_block,
      help: help,
      related: Keyword.get(opts, :related, []),
      provenance: provenance,
      confidence: confidence
    }
  end

  @doc """
  Marks finding attributes as resting on a prior (`Argus.Priors`): one
  severity step down (`:error` to `:warning`, anything else to `:info`),
  `provenance: :heuristic`, `confidence: permille`, and a help line
  saying what the prior said and how sure it was. `at_label` is left as
  it was — it says what the anchor line is, and a prior does not change
  that.

      iex> attrs = Argus.Findings.new(:error, "T", "D.", at_label: "the call")
      iex> h = Argus.Findings.heuristic(attrs, 870, "the sibling is not a process")
      iex> {h.severity, h.provenance, h.confidence, h.at_label}
      {:warning, :heuristic, 870, "the call"}
      iex> h.help
      ["heuristic: the sibling is not a process (p=0.87)"]
  """
  @spec heuristic(attrs(), 0..1000, String.t()) :: attrs()
  def heuristic(%{severity: severity, help: help} = attrs, permille, note)
      when is_integer(permille) and permille in 0..1000 and is_binary(note) do
    p = :erlang.float_to_binary(permille / 1000, decimals: 2)

    %{
      attrs
      | severity: if(severity == :error, do: :warning, else: :info),
        provenance: :heuristic,
        confidence: permille,
        help: help ++ ["heuristic: #{note} (p=#{p})"]
    }
  end

  # ── Names in prose (Argus.Findings.Names) ─────────────────────────

  @doc """
  A callee as a reader writes it (`GenServer.call/2` for the facts'
  `GenServer:call/2`): `Argus.Findings.Names.call_name/1`.
  """
  @spec call_name(String.t()) :: String.t()
  defdelegate call_name(callee), to: Names

  @doc """
  The function a call calls, from its ID, as a reader writes it
  (`:gen_tcp.connect/3`; `:gen_tcp.connect` with `arity: false`):
  `Argus.Findings.Names.api_name/2`.
  """
  @spec api_name(String.t(), arity: boolean()) :: String.t()
  defdelegate api_name(func_id, opts \\ []), to: Names

  @doc """
  A message as a reader writes it, from the `message` value a row holds
  (`{:DOWN, …}` for `{:tagged, ":DOWN"}`):
  `Argus.Findings.Names.message_text/1`.
  """
  @spec message_text(message()) :: String.t()
  defdelegate message_text(message), to: Names

  @doc """
  `" in Mod.fun/1"` when a site is not in `func`, else `""`:
  `Argus.Findings.Names.elsewhere/2`.
  """
  @spec elsewhere(String.t(), String.t()) :: String.t()
  defdelegate elsewhere(site, func), to: Names

  @doc "The API an rpc variant column names: `Argus.Findings.Names.rpc_api/1`."
  @spec rpc_api(String.t()) :: String.t()
  defdelegate rpc_api(variant), to: Names

  @doc """
  Labels an anchor as a secondary location. `to:` closes a span from the
  anchor's instruction to that anchor's; `to_block:` names the source
  block for a consumer to close it by when the bytecode gives no end;
  `at_source:` is a source fragment that carries the frame's line the
  last step, as for a finding (`new/4`) — a receive's `loop_rec` has no
  line of its own, so a frame at it says `"receive"`.
  """
  @spec related(String.t(), anchor(), keyword()) :: related()
  def related(label, anchor, opts \\ []) when is_binary(label) do
    to_block = Keyword.get(opts, :to_block)
    at_source = Keyword.get(opts, :at_source)

    check_to_block!(to_block)
    check_at_source!(at_source)

    anchor
    |> Map.put(:label, label)
    |> Map.put(:to_instr, Keyword.get(opts, :to, Anchor.empty()).instr)
    |> Map.put(:to_block, to_block)
    |> Map.put(:at_source, at_source)
  end

  defp check_to_block!(to_block) do
    unless to_block in [nil | @blocks] do
      raise ArgumentError,
            ":to_block must be one of #{inspect(@blocks)}, got: #{inspect(to_block)}"
    end
  end

  defp check_at_source!(at_source) do
    unless is_nil(at_source) or (is_binary(at_source) and at_source != "") do
      raise ArgumentError,
            ":at_source must be a non-empty string, got: #{inspect(at_source)}"
    end
  end

  # ── Anchors (Argus.Findings.Anchor) ────────────────────────────────

  @doc "Anchor for a column that holds an instruction or none: `Argus.Findings.Anchor.at_where/1`."
  @spec at_where(where()) :: anchor()
  defdelegate at_where(where), to: Anchor

  @doc "Anchor for the end of a span: `Argus.Findings.Anchor.at_end/1`."
  @spec at_end(span_end()) :: anchor()
  defdelegate at_end(span_end), to: Anchor

  @doc "Anchor for an instruction ID string: `Argus.Findings.Anchor.at_instr/1`."
  @spec at_instr(String.t()) :: anchor()
  defdelegate at_instr(id), to: Anchor

  @doc "Anchor for a function ID string: `Argus.Findings.Anchor.at_func/1`."
  @spec at_func(String.t()) :: anchor()
  defdelegate at_func(func_id), to: Anchor

  @doc "Anchor for a known callback on a module string: `Argus.Findings.Anchor.at_mfa/3`."
  @spec at_mfa(String.t(), atom(), arity()) :: anchor()
  defdelegate at_mfa(module_string, func, arity), to: Anchor

  @doc "Anchor for a module string: `Argus.Findings.Anchor.at_module/1`."
  @spec at_module(String.t()) :: anchor()
  defdelegate at_module(module_string), to: Anchor

  @doc """
  Anchor for a site ID of either precision, falling back to a module:
  `Argus.Findings.Anchor.at_site/2`.
  """
  @spec at_site(String.t() | where(), String.t()) :: anchor()
  defdelegate at_site(id, module_string), to: Anchor

  @doc """
  Anchor for a site ID inside a known function, falling back to that
  function: `Argus.Findings.Anchor.at_site_in_func/3`.
  """
  @spec at_site_in_func(String.t() | where(), String.t(), String.t() | nil) :: anchor()
  defdelegate at_site_in_func(site, func_id, module_string \\ nil), to: Anchor

  @doc """
  An `inspect/1`-rendered module string as the module atom, or `nil`:
  `Argus.Findings.Anchor.module_atom/1`.
  """
  @spec module_atom(String.t()) :: module() | nil
  defdelegate module_atom(module_string), to: Anchor
end
