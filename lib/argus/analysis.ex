defmodule Argus.Analysis do
  @moduledoc """
  The analysis behaviour, and the entry points for running one.

  An analysis is a module implementing this behaviour: its name, a
  FlowLog program (a rule module under `Argus.Rules`, shipped as a file
  of `Argus.RuleTree.root/0`), the extractors whose facts the program reads,
  and its output relations. Each built-in analysis owns
  one concern — what goes wrong (`:startup`, `:mailbox`, `:races`, ...);
  mechanism, phase and proximity are columns of a relation, never
  another analysis. `builtin_analyses/0` lists them and `sets/0` names the
  groups callers run together (`:all`, `:default`, `:security`,
  `:effects`, `:otp`).

  An output relation's rows are findings, rendered by the optional
  `c:finding/2` callback, unless the relation declares `:evidence`: its
  rows are then related frames of the finding they join, rendered by
  `c:evidence/2`, or `retier: :tooling`: its rows name the modules only
  developers' tools or tests run, and every finding anchored in one
  steps down a level (`Argus.Findings.Tooling`; every built-in but
  `:coverage` declares it, from `Argus.Rules.Clientlib.Tooling`). A relation keys its rows
  (`t:row_key/0`) so the witnesses of one defect are one finding. `Argus.Findings` turns a
  solve's rows into findings and holds the helpers `c:finding/2`
  builds them with; a finding that rests on a prior (`Argus.Priors`) is
  marked heuristic there.

  ## Running

  - `Argus.Findings.run/2` (`Argus.run_analyses/2`) runs a selection and
    returns findings: what most callers want.
  - `run/3` (`Argus.analyze/3`) runs one analysis and returns its raw
    rows.
  - `extract_facts/3`, then `run_rules/3` per analysis, is the same run
    in two steps, for a caller that keeps the facts directory;
    `derive_stage0/2`, `derive_arguments/2`, `derive_points_to/2`,
    `input_relations/1` and `filter_to_outputs/2` serve incremental
    consumers that project a directory per analysis.

  The code behind these lives in the modules delegated to from
  here: `Argus.Analysis.Sets` (concerns, sets and how a selection
  resolves), `Argus.Analysis.Catalog` (discovering the built-in modules
  from the `:argus_beam` application's module list, and their rules
  paths) and `Argus.Analysis.Extraction` (the facts directory: the
  pipeline, the stages, priors).

  ## Defining a custom analysis

  Create a module that implements `@behaviour Argus.Analysis`, name its
  program (a rule module, `c:rules/0`: "A program of your own" below),
  and build its findings with `Argus.Findings`' constructors (`new/4`,
  the `at_*` anchors, `related/3`, `heuristic/3`):

      defmodule MyApp.Analyses.Unused do
        @behaviour Argus.Analysis

        alias Argus.Findings

        @impl true
        def name, do: :unused

        @impl true
        def description, do: "find unused functions"

        @impl true
        def rules, do: MyApp.Rules.Unused

        @impl true
        def extractors, do: []

        @impl true
        def output_relations do
          [
            %{
              name: :unused_function,
              fields: [{:func, :symbol, "function ID"}],
              doc: "Function that is never called."
            }
          ]
        end

        @impl true
        def finding(:unused_function, [func]) do
          Findings.new(:info, "Unused function", "Nothing calls \#{func}.",
            at: Findings.at_func(func),
            help: ["delete \#{func}, or call it"]
          )
        end
      end

  Without `finding/2`, each row is a generic `:info` finding carrying the
  relation's `doc` and the row's columns.

  The built-ins are the modules of the `:argus_beam` application, and are
  selected by name. A module defined elsewhere is selected as itself,
  wherever a run names its analyses ("An analysis of a package's own"
  below):

      Argus.run_analyses(modules, analyses: [:mailbox, MyApp.Analyses.Unused])

  ## A program of your own

  Its program is a rule module (`Herbrand.Rules`) that includes the
  modules of argus's library it uses, written as argus's own rules are
  (`docs/design/rule-style.md`), and named to argus as `{:rules,
  module}`:

      defmodule MyApp.Rules.Unused do
        use Herbrand.Rules

        include Argus.Rules.Clientlib.Imports

        relation unused_function(func: func_id)
        output unused_function

        rule unused_function(f) do
          function_def(func: f, exported: 0)
          not call_edge(_, f)
        end
      end

      Argus.Analysis.run(modules, {:rules, MyApp.Rules.Unused})

  argus links and lowers the module's program whole, as it does its own,
  and gives it its rows from the facts and from the stages it reads
  (`Argus.Analysis.Catalog.written/1`). This is the only way to read a
  relation that holds union values (a `source`: `call_arg_var`,
  `var_process`), since the type is declared by the modules included.

  ### What a row holds

  A row is a list with one element for each column, and a column is
  spelled one way wherever argus hands a row out or takes one in: in
  what `run/3` and `run_rules/3` answer, in the row `c:finding/2`,
  `c:evidence/2` and `c:kind/2` are handed, and in the rows `inputs:`
  and `c:inputs/0` give a program. By the column's type:

  | Column | In a row |
  |---|---|
  | `symbol`, an `instr_id`, a `module_name`, any subtype of text | the text |
  | `number`, any integer type | an integer (`3`) |
  | `f32`, `f64` | the digits the engine writes, as text (`"0.5"`, `"NaN"`); `inputs:` takes a float, the one column not given as it is read |
  | `func_id` | the function's ID, `"Mod:name/arity"` (`Argus.InstrId`) |
  | `module`, `runs`, `object` | the text host code holds one as (`Argus.Values.spelling/2`: a module's name or `"dynamic"`) |
  | any other union: argus's (`where`, `source`, `ident`, ...) or the program's own | the value: a tuple that starts with the constructor's name, then a value for each field (`{:at, "Mod:f/1#3"}`, `{:nowhere}`, `{:wide, 3}`) |
  | a list | a list of its elements' values |

  A field inside a value is spelled as a column of its type is: a
  number is an integer, a nested union a tuple, and a function, a
  module, a `runs` or an object the text it is spelled as. So a row
  read out is a row that can be given: `inputs:` takes for a column
  what a row holds for it, a function's ID for a function among them,
  and refuses a function, a module or a `runs` written as a tuple. An
  object a rule built from other objects, whose name is not read back
  (`Argus.Values`, "An object"), is given as its value (`{:built,
  call, object}`), as an extractor hands one.

  A finding builder matches a value's constructor
  (`Argus.Findings.at_where/1` takes a `where`), and a program's own
  union needs no declaration outside its rule module to be read back.
  An output column may be text, a number, a union or a list; a `bool`
  or a record is no column of an output, and the engine refuses a
  program that has one, naming the column. A program that declares no
  union, and `{:dl, path}` text written by hand, are read the same way,
  by the types their relations declare. `Argus.FlowLog.Values` is the
  one place in the code that says all this ("How a column is spelled").

  `Argus.FlowLog.solve/3` is not one of argus's routes: it is
  Herbrand's solve, on argus's engine, and answers and takes
  Herbrand's values, where the types this table says are held as text
  are tuples (a function `{:mfa, "Mod", "name", 1}`, a module `{:mod,
  "Mod"}`). `Argus.Values.spelled/2` and `Argus.Values.spelling/2`
  cross between the two, a value at a time.

  ### With an extractor and options of its own

  A package that brings facts of its own hands its extractors with its
  rule module, and the options its rules read as rows:

      Argus.analyze(modules, {:rules, MyApp.Rules.Slow},
        extractors: [MyApp.Extractor],
        inputs: %{threshold: [[200]], skipped: [["init"], ["terminate"]]}
      )

    * `:extractors` — modules of the package's own (`Argus.Extractor`),
      run over every module beside argus's, in the query graph: their
      rows are kept in the store by each module's content and the
      extractor's code, as argus's own are, and a later call extracts
      only what moved. Each declares its relations
      (`c:Argus.Extractor.declarations/0`), which
      `Argus.Extractor.Declarations.from_rules/2` reads off the rule
      module, so they are written once, as `input name(...)`. `Argus.Analysis.extract_facts/3` takes the option
      too, and writes those relations' files beside the schema's.
    * `:inputs` — rows for input relations that are the program's own
      and that nothing extracts: a list of rows by relation, each row a
      list of values (`t:inputs/0`). They become facts of the program
      (`Herbrand.Program.given/2`), so a solve is kept by them as it is
      by the rules, and a relation given no rows holds none. A relation
      of the facts or of a stage is not given this way.
      `Argus.Analysis.run_rules/3` takes the option too.

  A relation the program reads that neither the facts, a stage, an
  extractor nor `:inputs` gives is `Argus.MissingRelationError`, by its
  name, and never an empty relation. So is `line_info`, the one relation
  of the facts no solve on the query graph is handed (an edit that only
  moves lines solves nothing): rules read no line, and findings are
  placed after the solve (`Argus.locate/3`).

  ### An analysis of a package's own

  A module outside argus that implements this behaviour is an analysis
  as argus's own are (`Argus.Analysis.Packaged`), and names its program
  as they do, with `c:rules/0`: it is solved
  on the query graph, its findings are built by its `c:finding/2` with
  the program's own table of instructions, placed in the source, and
  reported under its `c:name/0`.

      defmodule MyApp.Analyses.Slow do
        @behaviour Argus.Analysis

        def name, do: :slow
        def description, do: "calls slower than a threshold"
        def rules, do: MyApp.Rules.Slow
        def extractors, do: [MyApp.Extractor]
        def inputs, do: %{threshold: [[200]], skipped: []}
        def output_relations, do: [%{name: :slow_call, fields: [...], doc: "..."}]
        def finding(:slow_call, [site, ms]), do: Argus.Findings.new(...)
      end

    * `c:extractors/0` names the package's extractors, which run as
      `extractors:` does; argus's own run whatever is named.
    * `c:inputs/0` (optional) is the rows of the program's own inputs.
      A caller replaces a relation's with `{MyApp.Analyses.Slow,
      inputs: %{threshold: [[500]]}}` where it names the analysis.

  #### Several names over one program

  A module reports under one name unless it says otherwise, and a
  package's categories are often by a column's value (a `kind`) rather
  than by relation. The module then declares the names
  (`c:analyses/1`), and its `c:finding/2` answers each finding with the
  name it is reported under:

      defmodule MyApp.Analyses.Tensors do
        @behaviour Argus.Analysis

        def name, do: :tensors
        def description, do: "calls a tensor library rejects"
        def rules, do: MyApp.Rules.Tensors
        def extractors, do: []
        def output_relations, do: [%{name: :call_error, fields: [...], doc: "..."}]

        def analyses(_options) do
          [
            shapes: [doc: "operands whose shapes do not meet"],
            types: [doc: "types a backend lacks", default: false]
          ]
        end

        def finding(:call_error, [_site, kind | _] = row),
          do: {category(kind), Argus.Findings.new(...)}

        def kind(:call_error, [_site, kind | _]), do: kind

        defp category(kind) when kind in ~w(broadcast axis), do: :shapes
        defp category(kind) when kind in ~w(unsupported narrowed), do: :types
      end

  Each name is an analysis to a run: `shapes` and `types` are selected
  (`mix argus shapes`), overridden (`severity: [types: :error]`),
  ignored, listed and timed by name, and a finding's `kind` is the
  relation the rules write with what `c:kind/2` reads off the row
  (`call_error/axis`). `default: false` is a name that runs only when
  it is asked for. The module is still one program: one solve and one
  build, whichever names a run wants, with the others left out after
  the build.

  `finding/2` has an answer for every row, so a row cannot go missing
  between categories. A kind the rules gain and `category/1` does not
  know raises there, and a finding answered under a name the module
  does not declare is refused: either way the row is reported with its
  raw columns under the module's own name (`tensors`), and the run says
  which module and which row (a `degraded` entry of
  `Argus.run_analyses/2`, a notice of `mix argus`).

  The module's own name is none of the names it declares. It stands for
  them as a set does for its members: `mix argus tensors` runs the
  default ones, and `severity: [tensors: :info]` is all of them.

  A package gives its user one module to name, with options in the
  user's own words, which it turns into rows for its modules
  (`Argus.Package`): `analyses: [{MyPkg, unsupported_types: [:c128]}]`.
  The options reach each module's `c:analyses/1` too, so whether a name
  is default may follow them. One module is one program in a run: a
  module named twice with different rows or options is refused
  (`Argus.Analysis.Selection`).

  Where it is named:

    * `Argus.run_analyses(modules, analyses: [:mailbox,
      MyApp.Analyses.Slow])` answers its findings beside the built-ins',
      each with its file and line. The list is a configuration's
      (`Argus.Analysis.Selection`): a set's name and a package stand
      there too (`[:default, {MyPkg, unsupported_types: [:c128]}]`).
    * `Argus.analyze(modules, MyApp.Analyses.Slow)` answers its rows.
    * A Mix project's `argus: [analyses: [:default,
      MyApp.Analyses.Slow]]` runs it in the `:argus` compiler and in
      `mix argus`, where `severity:`, `ignore: [findings: ...]`,
      `--fail-on` and `mix argus slow` take its name (`Argus.Config`).
      The `argus` escript and the rebar3 plugin, which run it, hold
      argus's code alone and load no package's module.

  A package's tests keep to a store of their own by naming it on each
  call (`store: tmp_dir`), and its CI or a scratch project by
  `ARGUS_CACHE_DIR` or `store:` in the project's `argus:`: facts, solves
  and the program as written all go there, and the store every project
  shares is neither read nor written. The engine toolchain is the one
  thing shared still ("What a run writes, and where" in `Argus.Run`).
  A call that forgets its `store:` writes to the shared store with no
  sign, so a package's `test_helper.exs` does well to set
  `ARGUS_CACHE_DIR` too: to a temporary directory, or to one that must
  never appear, which a test can then check.

  A caller that wants the steps apart solves with `run/3`, builds with
  `Argus.Findings.build/2` and places with `Argus.locate/3`.

  ### A program already written

  `{:dl, path}` names a program that is FlowLog text in a file. It
  is how the query graph names a program argus does not ship: the file
  a rule module is written as (`Argus.Analysis.Catalog.written/3`),
  and a stage of a session's own (`Argus.Graph.extend/2`). It is no
  second way to give an analysis its rules: an analysis names a rule
  module (`c:rules/0`), and a caller's own program is `{:rules,
  module}`.

  Text written by hand is solved under the same name, within what text
  can say. It includes nothing (argus ships no file to include), so it
  declares each relation it reads, with the columns
  `Argus.Schema.columns/1` lists. And it reads no relation that holds a
  union value, which only a rule module's declared types read back: a
  function's column is one, so `function_def`, `call_edge` and most of
  the facts are refused it by name (`{:error, {:valued_relation,
  relation, path}}`). Text that reads relations of its own extractor,
  with columns of text and numbers, is what is left.
  """

  alias Argus.Analysis.Catalog
  alias Argus.Analysis.Extraction
  alias Argus.Analysis.Sets

  # Behaviour callbacks.

  @typedoc """
  What one row of an output relation identifies.

  `key` names the columns that make a row one finding: rows agreeing on
  them are witnesses of the same defect and are deduplicated. A merged
  relation whose rows differ in kind may key each kind differently:
  `{column, %{value => key, default: key}}` picks the key by that
  column's value (the column itself always takes part).
  """
  @type row_key :: [atom()] | {atom(), %{optional(String.t()) => [atom()], default: [atom()]}}

  # `earliest` names an instruction column: of the rows a `key` folds into
  # one, the one kept is the earliest instruction there (Argus.Findings.Rows).

  @typedoc """
  An output relation whose rows are evidence for another relation's
  findings rather than findings of their own.

  `of` names the finding relation and `on` how a row joins it: a list of
  `{evidence_column, finding_column}` pairs (an atom stands for the same
  name in both). Each matching row becomes a related frame of the
  finding through the analysis's `evidence/2` callback; `limit` keeps
  the first that many frames per finding, in row order.
  """
  @type evidence :: %{
          required(:of) => atom(),
          required(:on) => [atom() | {atom(), atom()}],
          optional(:limit) => pos_integer()
        }

  @type output_relation :: %{
          required(:name) => atom(),
          required(:fields) => [Argus.Schema.field()],
          required(:doc) => String.t(),
          optional(:key) => row_key(),
          optional(:earliest) => atom(),
          optional(:evidence) => evidence(),
          optional(:retier) => :tooling
        }

  @typedoc """
  A name a module reports under, as `c:analyses/1` declares it: `doc`
  is what `mix argus --list` shows beside it (the module's
  `c:description/0` without one), and `default` whether it runs where
  the module, or its package, is named and none of its names is (true
  without it).
  """
  @type declared :: {atom(), [doc: String.t(), default: boolean()]}

  @doc """
  The name the analysis reports under: a finding's `analysis`, the code
  it is shown with (`[argus.mailbox]`), and what `severity:`, `ignore:
  [findings: ...]` and the command line select it by.

  For a module that declares its names (`c:analyses/1`) it is the name
  of the program as a whole, and none of them. A run that names it runs
  the names that are default, `severity:` and `ignore:` take it for all
  of them, and a row the builder could not give a name is reported under
  it.
  """
  @callback name() :: atom()

  @doc "What the analysis finds, in a phrase: what `mix argus --list` shows."
  @callback description() :: String.t()

  @doc """
  The names the module reports under, for the options its user gave
  where the module or its package is named (none, for a module named
  alone): the categories of one program's findings, each selected,
  overridden and ignored under its own name, as an analysis is.

  Optional. Without it the module reports under its one `c:name/0`, as
  every built-in does. With it, `c:finding/2` says which name each
  finding is reported under, and a finding for a name that is not
  declared here is a fault of that row. The names are atoms, each once,
  none of them the module's `c:name/0`, one of argus's analyses or a
  set's name.

  The options are the user's, so whether a name is default may follow
  them. Options the module does not take are the package's to refuse
  (`c:Argus.Package.analyses/1`).
  """
  @callback analyses(options :: keyword()) :: [declared()]

  @doc """
  The analysis's program: the rule module it is linked from
  (`Herbrand.Rules`). Every analysis names its rules this way, and no
  other. A built-in's is an entry of the tree argus ships
  (`Argus.Rules.entries/0`), and is solved from its file there; an
  analysis of a package's own names a module of the package, which is
  solved as `{:rules, module}` is ("A program of your own").
  """
  @callback rules() :: module()

  @doc """
  The extractors whose facts the program reads. Argus's own all run for
  every analysis; an analysis of a package's own names its package's
  here (`Argus.Extractor`), and a run that names the analysis runs them
  (`Argus.Analysis.Packaged`).
  """
  @callback extractors() :: [module()]
  @callback output_relations() :: [output_relation()]

  @doc """
  Rows for the inputs of the program's own (`t:inputs/0`): the options
  an analysis of a package's own hands its rules, where the caller that
  names it gives none. Only read for an analysis of a package's own: a
  built-in's program has no input of its own.
  """
  @callback inputs() :: inputs()

  @doc """
  Converts one output-relation row into finding attributes.

  Receives the relation name (as declared in `output_relations/0`) and the
  row (`t:row/0`: an element for each declared field, text for text, an
  integer for a number and the value for a column of a union or a list
  type). Implementations
  assign a severity, write title/detail prose, and attach the most precise
  anchor the row allows — see `Argus.Findings` for the construction
  helpers. Optional: analyses without it fall back to a generic
  `:info`-severity rendering of the relation's declared doc.

  Relations that carry witness columns (a call site that evidences the
  defect) can produce several rows for one logical finding — one per
  witnessing site. Such a relation declares `:key`: the field names that
  identify the finding. Rows agreeing on the key fields are deduplicated
  before conversion, and `finding/2` receives one deterministic
  representative (the lexicographically least row), so finding counts do
  not depend on how many sites witness the same defect.

  The answer is the finding, reported under the module's `c:name/0`,
  or `{name, finding}` for a module that declares its names
  (`c:analyses/1`): which of them this row is reported under. Every row
  has an answer. There is no way to report nothing for a row: a row
  that is no finding is not a row of an output relation, which is the
  rules' to say. Any other answer (`nil`, say), and a name the module
  does not declare, is a fault of the builder: the row is reported with
  its raw columns under the module's `c:name/0`, and the run says so,
  as it does for a builder that raises.
  """
  @callback finding(relation :: atom(), row :: row()) ::
              Argus.Findings.attrs() | {name :: atom(), Argus.Findings.attrs()}

  @doc """
  Converts one row of an evidence relation into a related frame of the
  finding it joins (see the `:evidence` key of `t:output_relation/0`).
  """
  @callback evidence(relation :: atom(), row :: row()) :: Argus.Findings.related()

  @doc """
  What tells one row's finding from the other kinds of finding its
  relation reports (`t:Argus.Findings.kind/0`): lowercase words joined
  by `/`, read off the row's columns (the columns `finding/2` chooses a
  title by), or nil for a relation that reports one kind. Never prose: a
  kind stays as it is when a title is reworded.
  """
  @callback kind(relation :: atom(), row :: row()) :: String.t() | nil

  @optional_callbacks analyses: 1, inputs: 0, finding: 2, evidence: 2, kind: 2

  # Public API types.

  @type analysis :: atom() | {:dl, Path.t()} | {:rules, module()}

  @typedoc """
  An analysis module of a package's own as a run takes it: alone, or
  with rows for its program's inputs (`inputs:`) and its user's options
  (`options:`, a keyword list).
  """
  @type packaged :: module() | {module(), [inputs: inputs(), options: keyword()]}

  @typedoc """
  Rows for the inputs of a rule module's own, by relation: each row a
  list with an element for each column, spelled as a row argus answers
  spells it (`t:row/0`, "What a row holds" in the module's
  documentation): text for a `symbol`, an integer for a number, a
  function's ID for a function, and a tuple that starts with the
  constructor's name for any other union's value.
  """
  @type inputs :: %{optional(atom() | String.t()) => [row()]}

  @typedoc """
  An analysis's output rows by relation (see "What a row holds" in the
  module's documentation).
  """
  @type result :: %{String.t() => [row()]}

  @typedoc """
  One row of a relation: an element for each column, text for text, an
  integer for a number, and the value for a column of a union or a
  list type ("What a row holds" in the module's documentation).
  """
  @type row :: [Argus.FlowLog.value()]

  # ── Concerns and sets (Argus.Analysis.Sets) ─────────────────────────

  @doc """
  The named sets of analyses `Argus.run_analyses/2` accepts in place of a
  list: `:all` (every built-in but `:coverage`, which measures the
  extractor pipeline rather than the code), `:default` (what the `:argus`
  compiler runs without configuration), `:security`, `:effects` and `:otp` (everything
  else).
  """
  @spec sets() :: %{atom() => [atom()]}
  defdelegate sets(), to: Sets

  @doc "The analyses in a named set: `{:ok, names}` or `:error`."
  @spec set(atom()) :: {:ok, [atom()]} | :error
  defdelegate set(name), to: Sets

  # ── Built-in analyses (Argus.Analysis.Catalog) ──────────────────────

  @doc "The built-in analysis names, sorted (`Argus.Analysis.Catalog.names/0`)."
  @spec builtin_analyses() :: [atom()]
  defdelegate builtin_analyses(), to: Catalog, as: :names

  @doc "The built-in analysis modules, sorted by name (`Argus.Analysis.Catalog.modules/0`)."
  @spec builtin_analysis_modules() :: [module()]
  defdelegate builtin_analysis_modules(), to: Catalog, as: :modules

  @doc """
  Looks up a built-in analysis module by name.

  Returns `{:ok, module}` or `:error` if not found.
  """
  @spec fetch_module(atom()) :: {:ok, module()} | :error
  defdelegate fetch_module(name), to: Catalog, as: :fetch

  @doc """
  Returns output relations for a named built-in analysis.

  Returns `{:ok, relations}` or `:error` if the analysis is not found.
  """
  @spec output_relations(atom()) :: {:ok, [output_relation()]} | :error
  defdelegate output_relations(name), to: Catalog

  @doc """
  The output relations of an analysis whose rows are findings: every
  output relation but the evidence ones and the one that re-tiers them
  (`retier: :tooling`).
  """
  @spec finding_relations(atom()) :: {:ok, [output_relation()]} | :error
  defdelegate finding_relations(name), to: Catalog

  # ── Extraction (Argus.Analysis.Extraction) ──────────────────────────

  @doc """
  Extracts facts from the given modules once, for one or more analyses,
  into a directory of their own (`Argus.Run.extract_facts/3`): every
  relation the analyses' producers write, stage 0's call graph, the
  arguments stage's relations, and the points-to stage when one of them reads it. The directory feeds
  `run_rules/3` for each of the analyses without re-extraction; the
  caller removes it (and its parent) when done.
  """
  @spec extract_facts(modules :: [atom() | String.t()], [analysis()], keyword()) ::
          {:ok, Path.t()} | {:error, term()}
  def extract_facts(modules, analyses, opts \\ []),
    do: Argus.Run.extract_facts(modules, analyses, opts)

  @doc """
  Derives the stage-0 relations (the shared call graph) into an existing
  facts directory: see `Argus.Analysis.Extraction.derive_stage0/2`.
  Incremental consumers call it directly and memoize the result.
  """
  @spec derive_stage0(Path.t(), keyword()) :: :ok | {:error, term()}
  defdelegate derive_stage0(facts_dir, opts \\ []), to: Extraction

  @doc "The path to the stage-0 rules file."
  @spec stage0_rules_path() :: Path.t()
  defdelegate stage0_rules_path(), to: Extraction

  @doc "The relations stage 0 writes."
  @spec stage0_relations() :: [String.t()]
  defdelegate stage0_relations(), to: Extraction

  @doc """
  Derives the arguments stage's relations (what the argument facts say
  of each call) into an existing facts directory: see
  `Argus.Analysis.Extraction.derive_arguments/2`.
  """
  @spec derive_arguments(Path.t(), keyword()) :: :ok | {:error, term()}
  defdelegate derive_arguments(facts_dir, opts \\ []), to: Extraction

  @doc "The path to the arguments stage's rules file."
  @spec arguments_rules_path() :: Path.t()
  defdelegate arguments_rules_path(), to: Extraction

  @doc "The relations the arguments stage writes."
  @spec arguments_relations() :: [String.t()]
  defdelegate arguments_relations(), to: Extraction

  @doc """
  Derives the points-to stage (which process a pid can be) into a facts
  directory stage 0 has been derived into: see
  `Argus.Analysis.Extraction.derive_points_to/2`. Incremental consumers
  call it directly and memoize the result.
  """
  @spec derive_points_to(Path.t(), keyword()) :: :ok | {:error, term()}
  defdelegate derive_points_to(facts_dir, opts \\ []), to: Extraction

  @doc "The path to the points-to stage's rules file."
  @spec points_to_rules_path() :: Path.t()
  defdelegate points_to_rules_path(), to: Extraction

  @doc "The path to the selective points-to stage's rules file."
  @spec points_to_selective_rules_path() :: Path.t()
  defdelegate points_to_selective_rules_path(), to: Extraction

  @doc "The path to the field-insensitive points-to stage's rules file."
  @spec points_to_field_insensitive_rules_path() :: Path.t()
  defdelegate points_to_field_insensitive_rules_path(), to: Extraction

  @doc "The relations the points-to stage writes."
  @spec points_to_relations() :: [String.t()]
  defdelegate points_to_relations(), to: Extraction

  @doc """
  Derives the values stage (which literals a parameter may hold) into a
  facts directory stage 0 has been derived into: see
  `Argus.Analysis.Extraction.derive_values/2`.
  """
  @spec derive_values(Path.t(), keyword()) :: :ok | {:error, term()}
  defdelegate derive_values(facts_dir, opts \\ []), to: Extraction

  @doc "The path to the values stage's rules file."
  @spec values_rules_path() :: Path.t()
  defdelegate values_rules_path(), to: Extraction

  @doc "The path to the values stage's fallback rules file, which knows no value."
  @spec values_unknown_rules_path() :: Path.t()
  defdelegate values_unknown_rules_path(), to: Extraction

  @doc "The relations the values stage writes."
  @spec values_relations() :: [String.t()]
  defdelegate values_relations(), to: Extraction

  # ── Solving ─────────────────────────────────────────────────────────

  @doc """
  Runs an analysis against the given modules, on the query graph
  (`Argus.Run.analyze/3`).

  Returns `{:ok, results}` where results is a map of relation name to
  list of rows. Each row is a list with an element for each column
  (`t:row/0`, "What a row holds" above). The rows are in an order that
  is the same from run to run and is no order of the rows as read: the
  order of the text an engine wrote, where a value is an id and a
  number its digits. A caller that wants an order sorts. A solve the program's
  own limits refuse is `{:refused, refusal}` (`Argus.FlowLog.Refusal`):
  an answer about the facts, where `{:error, reason}` is a solve that
  failed.

  Takes `Argus.Findings.run/2`'s options but `:analyses`, and for a
  rule module `:extractors` and `:inputs` (see "With an extractor and
  options of its own" above); any other option raises. An analysis module of a
  package's own (`Argus.Analysis.Packaged`) is solved with the
  extractors and the inputs it names, and takes `:inputs` to replace a
  relation's rows.
  """
  @spec run(modules :: [atom() | String.t()], analysis() | packaged(), keyword()) ::
          Argus.FlowLog.Refusal.outcome(result())
  def run(modules, analysis, opts \\ []), do: Argus.Run.analyze(modules, analysis, opts)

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
  @spec input_relations(analysis(), keyword()) :: {:ok, [String.t()]} | {:error, term()}
  def input_relations(analysis, opts \\ []) do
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

  @doc """
  Runs a single analysis's Datalog rules against an existing facts directory.

  The facts directory must contain `.facts` files for every relation the
  compiled program reads as input — `extract_facts/3` guarantees this when the
  analysis was included in its analyses list.

  `:inputs` gives a rule module the rows of inputs of its own
  (`t:inputs/0`), which then need no file. `:store` is the blob store a
  rule module's program is written under (a `Roux.Blob`, or the root of
  one; the default store without it): the one thing a solve over a
  facts directory keeps. Under `ARGUS_NO_CACHE` a call that names no
  store keeps nothing: the program is written in a temporary store that
  goes with the call.

  Returns `{:ok, results}`, `{:refused, refusal}` where the program's
  own limits say there is no answer (`Argus.FlowLog.Refusal`), or
  `{:error, reason}`.
  """
  @spec run_rules(Path.t(), analysis(), keyword()) ::
          Argus.FlowLog.Refusal.outcome(result())
  def run_rules(facts_dir, analysis, opts \\ []) do
    {inputs, opts} = Keyword.pop(opts, :inputs)
    {store, opts} = Keyword.pop(opts, :store)

    with_program_store(analysis, store, fn store ->
      with {:ok, analysis} <- Catalog.written(analysis, inputs, store: store),
           {:ok, rules_path} <- Catalog.rules_path(analysis),
           :ok <- reads_text(rules_path),
           :ok <- Extraction.ensure_stage0(facts_dir, opts),
           :ok <- Extraction.ensure_arguments(facts_dir, opts),
           :ok <- Extraction.ensure_points_to(facts_dir, [analysis], opts),
           :ok <- Extraction.ensure_values(facts_dir, [analysis], opts) do
        Argus.FlowLog.run(facts_dir, rules_path, opts)
      end
    end)
  end

  # A program with no sidecar is `.dl` text (or a rule module that
  # declares a valued column as text): it cannot read a relation that
  # holds union values, which are ids it has no rows for.
  defp reads_text(rules_path) do
    with :none <- Argus.FlowLog.Values.read(rules_path),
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
  Restricts raw engine results to the relations a built-in analysis
  declares as its outputs.

  Intermediate clientlib relations (`call_reachable`, `sync_dependency`, ...) are
  dropped. Custom analyses and unknown names pass through unchanged — there
  is no declaration to filter against.
  """
  @spec filter_to_outputs(result(), analysis()) :: result()
  def filter_to_outputs(results, {:dl, _path}), do: results
  def filter_to_outputs(results, {:rules, _module}), do: results

  def filter_to_outputs(results, name) when is_atom(name) do
    case output_relations(name) do
      {:ok, relations} ->
        allowed = Enum.map(relations, &Atom.to_string(&1.name))
        Map.take(results, allowed)

      :error ->
        results
    end
  end
end
