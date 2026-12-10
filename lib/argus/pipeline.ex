defmodule Argus.Pipeline do
  @moduledoc """
  Orchestrates parallel fact extraction from BEAM modules.

  The pipeline runs in stages:

      modules → Disassemble → Transcript → Emit (Layer 1) + kernels
              → Extractors (Layer 2) → write .facts

  - `Argus.Pipeline.Disassemble` resolves module names to `.beam` paths and
    reads BEAM files into module data.
  - `Argus.Transcript` makes each function of a module read from a beam
    canonical: labels numbered inside it, line markers as ranks.
  - `Argus.Pipeline.Emit` produces base bytecode facts from each module.
  - `Argus.Kernels.Cfg` and `Argus.Instr.Reaching` read each function's
    control-flow graph and reaching definitions from its instructions,
    for the base's derived facts and for the extractors.
  - User-supplied extractors implementing `Argus.Extractor` produce
    domain-specific Layer 2 facts.
  - `run/3` streams each module's facts to `.facts` files (one per
    relation, tab-separated) as extraction completes, so the program's
    fact set never exists in memory at once. `extract/2` returns the
    merged facts in memory, and `extract_module/2` one module's, each
    producer's apart, as the query graph keeps them
    (`Argus.Graph.Extraction`).

  ## Producers

  Each fact has one producer: `:base`, the facts every extraction makes
  (`Emit`'s, `def_use` and `conditional_call`, and the extraction errors
  of the steps they come from), or the extractor that emitted it. A
  producer's facts depend on the module and on its own code, and on no
  other producer's: that is what lets the query graph extract some
  producers of a module on their own (`extract_module/2`), over the
  module's kept base (`Argus.Pipeline.Base`), and keep each producer's
  facts apart. `run/3` writes a relation's facts module by module, in
  input order, and within a module producer by producer — `:base`
  first, then the extractors in the order `extractors:` names them.
  Nearly every relation has one producer; the few with several are
  `extraction_error` and `imprecision`.

  A module's failures stay with the module: an extractor that raises, or
  a module that outlives the per-module `:timeout`, is recorded as an
  `extraction_error` fact (see `Argus.Schema`) and the run goes on over
  everything else. Only an input that cannot be read ends it with
  `{:error, reason}`.

  One failure is no module's, and raises out of the run: a value an
  extractor writes with a constructor its type does not declare. The
  constructor is spelled in the extractor's code, so it would fail on
  every module alike; the error names the relation, the column and the
  value.

  ## A module as compiled, and as the analyses read it

  `run/3`, `extract/2` and `extract_module/2` read a module as its BEAM
  file holds it: every function of the file has its facts, and an
  instruction's index is its place in the file's function, so the facts
  join a disassembly of the reader's own. The analyses read a module
  with its straight-line private helpers read where they are called
  (`Argus.Pipeline.Forwarders`), which is what the query graph extracts
  and what `inline_helpers: true` asks of these three: facts to hand a
  solve. The relation `inlined` is the record of the difference, and is
  empty for a module as compiled.
  """

  alias Argus.Extractor.Facts
  alias Argus.Extractor.Helpers
  alias Argus.Instr.Reaching
  alias Argus.Kernels
  alias Argus.Pipeline.{Base, Derive, Disassemble, Emit, Forwarders, Typed, Writer}
  alias Argus.Schema.Reads
  alias Argus.Specs.Memo
  alias Argus.Transcript
  alias Argus.Values.ConstructorError

  @typedoc """
  Who emits a row: `:base` (the emitter and the derivations every
  extraction makes) or an extractor module.
  """
  @type producer :: :base | module()

  @typedoc """
  A module to read: its name (found on the code path), the path of its
  `.beam` file, or the bytes of one.
  """
  @type module_input :: atom() | String.t() | binary()

  @typedoc """
  A module as disassembled: what its BEAM file says, with the imports
  and the Line table an emitter needs beside the functions.
  """
  @type module_data :: %{
          required(:module) => atom(),
          required(:exports) => list(),
          required(:attributes) => keyword(),
          required(:functions) => list(),
          required(:imports) => list(),
          required(:line_table) => %{pos_integer() => pos_integer()},
          optional(any()) => any()
        }

  # `specs_source` is where a run reads the specs of the modules a
  # program calls (`Argus.Specs.Source`), which the driver alone makes.
  @type extract_opts :: [
          concurrency: pos_integer(),
          extractors: [module()],
          timeout: timeout(),
          trace_imprecision: boolean(),
          format: :raw | :typed,
          inline_helpers: boolean(),
          specs_source: term()
        ]

  @type run_opts :: [
          specs_source: term(),
          concurrency: pos_integer(),
          extractors: [module()],
          timeout: timeout(),
          trace_imprecision: boolean(),
          inline_helpers: boolean(),
          relations: :all | [atom()] | {:except, [atom()]}
        ]

  @default_timeout 120_000

  @doc """
  The relations of a module's facts the pipeline holds decoded for an
  extractor reading `module_data.typed` (`Argus.Pipeline.Typed`), which
  is all `typed` holds. An extractor that reads another relation there
  adds it to `Argus.Pipeline.Typed`; `Argus.Pipeline.TypedRelationsTest`
  fails when one's facts change with every relation decoded.

  The control-flow graphs and the reaching definitions are not read
  from these: `Argus.Kernels.Cfg` and `Argus.Instr.Reaching` read the
  instructions.
  """
  @spec typed_relations() :: [atom()]
  def typed_relations, do: Typed.relations()

  # The extractors that read the decoded facts (`Helpers.typed/1`): a
  # kept base's are read back only when one of them runs.
  # `Argus.Graph.Identity.ProducerClosureTest` fails when an extractor off
  # the list computes them.
  @typed_readers [
    Argus.Extractors.Dependence,
    Argus.Extractors.ParamFlow,
    Argus.Extractors.SecurityValues,
    Argus.Extractors.SharedStore,
    Argus.Extractors.ResultChecks,
    Argus.Extractors.VerificationGate,
    Argus.Extractors.EtfAllocation,
    Argus.Extractors.TermValidation,
    Argus.Extractors.CodeInjection,
    Argus.Extractors.SqlInjection,
    Argus.Extractors.HtmlInjection,
    Argus.Extractors.PathTraversal,
    Argus.Extractors.TermFlow
  ]

  @doc """
  The extractors that read `module_data.typed` (through
  `Argus.Extractor.Helpers.typed/1`): over a kept base
  (`Argus.Pipeline.Base`), the decoded facts are read back only when
  one of them runs, and any other extractor finds none in
  `module_data`.
  """
  @spec typed_readers() :: [module()]
  def typed_readers, do: @typed_readers

  @doc """
  Extracts facts from the given modules and writes `.facts` files to `output_dir`.

  Modules can be atoms (resolved via `:code.which/1`), string paths to
  `.beam` files, or raw beam data binaries. Returns `{:ok, output_dir}`
  or `{:error, reason}`.

  Every schema relation gets a file (a missing input file is an error,
  `Argus.MissingRelationError`), but `relations:` limits which ones receive rows — the ones
  named, or with `{:except, names}` every one but those: the rest stay
  empty. The query graph uses it to keep apart the relations that exist
  only for the in-process control-flow and dataflow passes
  (`Argus.Schema.in_process_only/0`), which no program of argus's reads
  and which are most of the fact volume.

  Each module's rows are written as its extraction completes, module by
  module in input order (see "Producers" above); an extractor named
  twice in `extractors:` runs once.

  A producer hands a union value where a column is declared of a union
  type (`Argus.Values`), and its id is written, with its constructors'
  given rows. The schema's producers hand values when the schema
  declares a union type, and an extractor that declares types of its
  own always does.
  """
  @spec run(
          modules :: [module_input()],
          output_dir :: Path.t(),
          run_opts()
        ) ::
          {:ok, Path.t()} | {:error, term()}
  def run(modules, output_dir, opts \\ []) do
    extractors = Enum.uniq(Keyword.get(opts, :extractors, []))
    written = Writer.written(Keyword.get(opts, :relations, :all))
    order = [:base | extractors]
    opts = Keyword.put(opts, :extractors, extractors)

    # Each producer's rows encoded in the worker, in producer order, so
    # the caller only writes.
    shape = fn produced, _kept, _reads ->
      by_producer = Map.new(produced)

      for producer <- order,
          facts = Map.get(by_producer, producer),
          facts != nil,
          do: Writer.encode(facts, written)
    end

    with :ok <- mkdir(output_dir),
         {:ok, paths} <- Disassemble.resolve_paths(modules) do
      memo = new_memo(opts)

      try do
        paths
        |> Enum.map(&{&1, nil})
        |> extract_stream(
          opts,
          memo,
          %{base: true, keep: false, in_process: in_process?(opts), inline: inline?(opts)},
          shape
        )
        |> Enum.reduce_while({:ok, Writer.new(output_dir, written)}, fn
          {status, encoded}, {:ok, writer} when status in [:ok, :lost] ->
            case append_all(writer, encoded) do
              {:ok, writer} -> {:cont, {:ok, writer}}
              {:error, reason} -> {:halt, {:error, reason, writer}}
            end

          {:error, reason}, {:ok, writer} ->
            {:halt, {:error, reason, writer}}

          {:fault, fault, stacktrace}, {:ok, writer} ->
            Writer.close(writer)
            reraise fault, stacktrace
        end)
        |> case do
          {:ok, writer} ->
            Writer.close(writer)
            with :ok <- touch_relations(output_dir, extractors), do: {:ok, output_dir}

          {:error, reason, writer} ->
            Writer.close(writer)
            {:error, reason}
        end
      after
        Memo.close(memo)
      end
    end
  end

  defp mkdir(dir) do
    case File.mkdir_p(dir) do
      :ok -> :ok
      {:error, reason} -> {:error, {:mkdir_failed, dir, reason}}
    end
  end

  defp append_all(writer, encoded) do
    Enum.reduce_while(encoded, {:ok, writer}, fn bytes, {:ok, writer} ->
      case Writer.append_encoded(writer, bytes) do
        {:ok, writer} -> {:cont, {:ok, writer}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # The modules whose installed specs the run read: the memo's keys
  # (`Argus.Specs.installed/2` and the types it resolved through).
  defp installed_reads(memo) do
    memo
    |> Memo.table()
    |> :ets.select([
      {{{:"$1", :"$2"}, :_},
       [{:orelse, {:"=:=", :"$1", :specs}, {:"=:=", :"$1", :types}}, {:is_atom, :"$2"}], [:"$2"]}
    ])
    |> Enum.uniq()
  end

  @doc """
  Extracts facts from the given modules and returns them as a map
  without writing to disk.

  With `format: :typed`, rows are decoded against the schema via
  `Argus.Facts.decode/1` (field-name-keyed maps, integers, `Argus.InstrId`
  structs) instead of the raw string lists that `.facts` files use.

  The facts are of the modules as compiled; `inline_helpers: true` gives
  those the analyses read (see "A module as compiled, and as the analyses
  read it").
  """
  @spec extract(modules :: [module_input()], extract_opts()) ::
          {:ok, Argus.Facts.raw() | Argus.Facts.t()} | {:error, term()}
  def extract(modules, opts \\ []) do
    format = Keyword.get(opts, :format, :raw)

    with {:ok, paths} <- Disassemble.resolve_paths(modules) do
      memo = new_memo(opts)
      shape = extract_shape(format)

      merged =
        try do
          paths
          |> Enum.map(&{&1, nil})
          |> extract_stream(opts, memo, %{base: true, keep: false, inline: inline?(opts)}, shape)
          |> Enum.reduce(%{}, fn
            {status, module_facts}, acc when status in [:ok, :lost] ->
              merge_facts(acc, module_facts)

            {:error, reason}, _acc ->
              throw({:extraction_error, reason})

            {:fault, fault, stacktrace}, _acc ->
              reraise fault, stacktrace
          end)
        after
          Memo.close(memo)
        end

      {:ok, merged}
    end
  catch
    {:extraction_error, reason} -> {:error, reason}
  end

  @typedoc """
  What `extract_module/2` made of one module:

    * `status` — `:ok`, or `:lost` when the module outlived the
      per-module timeout or its worker exited: its facts are then its
      one `extraction_error` row, the base's, and they depend on the
      machine's load as much as on the code;
    * `facts` — each producer's rows as `Argus.Pipeline.Writer.encode/2`
      encodes them (per relation, the bytes of its lines), for the
      producers asked for, `:base` too when the module was lost;
    * `reads` — what each producer's rows depend on of the schema
      (`Argus.Schema.Reads`), sorted, for the producers asked for: the
      base's what computing the module's base read (and its own
      derivations, when its rows were asked for), an extractor's those
      and its own;
    * `installed` — the modules whose specs were read from the code path;
    * `base` — the module's base, kept (`Argus.Pipeline.Base`), when
      `keep_base: true` asked and it was computed; else nil.
  """
  @type module_extraction :: %{
          status: :ok | :lost,
          facts: %{producer() => %{atom() => binary()}},
          reads: %{producer() => [Argus.Schema.Reads.read()]},
          installed: [module()],
          base: binary() | nil
        }

  @doc """
  Extracts one module, for the producers named, each producer's rows
  apart: what the query graph keeps per module and producer
  (`Argus.Graph.Pack`).

  `producers` names the producers whose rows come back; `:base` is
  computed whether or not it is named, since every extractor reads what
  it computes — unless `base:` hands in one kept from an earlier run,
  which the extractors then run over (only when `:base` is not named:
  the base's own rows are the emitter's, which no kept base holds).
  `keep_base: true` returns the base computed, for a later run.
  `relations:`, `trace_imprecision:` and `timeout:` mean what they do
  for `run/3`. `in_process: false` leaves the relations only passes in
  the VM read (`Argus.Schema.in_process_only/0`) out of the base's rows
  without the work of writing them (`in_process_rows/1` writes them on
  their own); by default they are written when `relations:` names one.

  Returns `{:ok, extraction}` (`t:module_extraction/0`), or
  `{:error, reason}` when the input cannot be read at all.
  """
  @spec extract_module(module_input(), keyword()) ::
          {:ok, module_extraction()} | {:error, term()}
  def extract_module(input, opts) do
    producers = opts |> Keyword.fetch!(:producers) |> Enum.uniq()
    selected = MapSet.new(producers)
    extractors = for producer <- producers, producer != :base, do: producer
    written = Writer.written(Keyword.get(opts, :relations, :all))

    how = %{
      base: MapSet.member?(selected, :base),
      keep: Keyword.get(opts, :keep_base, false),
      in_process: in_process?(opts),
      inline: inline?(opts)
    }

    kept = if how.base, do: nil, else: Keyword.get(opts, :base)
    opts = opts |> Keyword.put(:extractors, extractors) |> Keyword.put(:concurrency, 1)

    with {:ok, [path]} <- Disassemble.resolve_paths([input]) do
      memo = new_memo(opts)

      try do
        # A lost module's rows are the base's error row, whether or not
        # the base was asked for.
        [{path, kept}]
        |> extract_stream(opts, memo, how, encoded_shape(written))
        |> Enum.to_list()
        |> case do
          [{status, {encoded, kept_base, reads}}] when status in [:ok, :lost] ->
            asked = if status == :lost, do: [:base | producers], else: producers

            extraction(
              status,
              Map.new(Enum.uniq(asked), &{&1, Map.get(encoded, &1, %{})}),
              Map.new(producers, &{&1, Map.get(reads, &1, [])}),
              memo,
              kept_base
            )

          [{:error, reason}] ->
            {:error, reason}

          [{:fault, fault, stacktrace}] ->
            reraise fault, stacktrace
        end
      after
        Memo.close(memo)
      end
    end
  end

  @doc """
  Extracts an already disassembled module or function partition.

  Uses the same passes and error handling as `extract_module/2`, in the calling
  process. The caller owns scheduling and timeouts. `base:` can supply a kept
  base when only extractor rows are requested; `keep_base:` returns one for reuse.

  With `keep_base: true`, `on_prepared:` receives the kept binary and its live
  prepared data before any extractors run. This lets a worker reuse that data
  without immediately decoding the binary. The callback never receives the
  installed-spec memo, and its result does not enter the extraction value.
  """
  @spec extract_data(module_data(), keyword()) ::
          {:ok, module_extraction()} | {:error, term()}
  def extract_data(data, opts) do
    producers = opts |> Keyword.fetch!(:producers) |> Enum.uniq()
    extractors = Enum.reject(producers, &(&1 == :base))
    base? = :base in producers

    how = %{
      base: base?,
      keep: Keyword.get(opts, :keep_base, false),
      kept: if(base?, do: nil, else: Keyword.get(opts, :base)),
      on_prepared: Keyword.get(opts, :on_prepared),
      in_process: in_process?(opts)
    }

    written = Writer.written(Keyword.get(opts, :relations, :all))
    memo = new_memo(opts)

    try do
      with {:ok, {encoded, kept, reads}} <-
             extract_module(data, extractors, tracing?(opts), how, encoded_shape(written), memo) do
        extraction(
          :ok,
          Map.new(producers, &{&1, Map.get(encoded, &1, %{})}),
          Map.take(reads, producers),
          memo,
          kept
        )
      end
    after
      Memo.close(memo)
    end
  end

  @doc """
  Runs extractors over prepared disassembly, CFGs, and reaching definitions.

  The caller restores any serialized reaching solutions before calling this.
  Installed-spec memoization is scoped to the call and never enters its result.
  """
  @spec extract_prepared(map(), keyword()) :: {:ok, module_extraction()}
  def extract_prepared(data, opts) do
    extractors = opts |> Keyword.fetch!(:producers) |> Enum.uniq()
    written = Writer.written(Keyword.get(opts, :relations, :all))
    memo = new_memo(opts)

    try do
      produced =
        with_tracing(tracing?(opts), fn ->
          data |> extractor_data(memo, extractors) |> run_extractors(extractors)
        end)

      extraction(
        :ok,
        Map.new(produced, fn {p, rows, _reads} -> {p, Writer.encode(rows, written)} end),
        Map.new(produced, fn {p, _rows, reads} -> {p, reads} end),
        memo,
        nil
      )
    after
      Memo.close(memo)
    end
  end

  defp extraction(status, facts, reads, memo, base) do
    {:ok,
     %{status: status, facts: facts, reads: reads, installed: installed_reads(memo), base: base}}
  end

  # Each producer's rows encoded as the lines of its files, in the worker.
  defp encoded_shape(written) do
    fn produced, kept, reads ->
      {Map.new(produced, fn {p, rows} -> {p, Writer.encode(rows, written)} end), kept, reads}
    end
  end

  defp tracing?(opts), do: Keyword.get(opts, :trace_imprecision, false)

  # Whether `relations:` asks for the rows of a relation only passes in
  # the VM read (`Argus.Schema.in_process_only/0`): the emitter writes
  # them only then.
  defp in_process?(opts) do
    case Keyword.fetch(opts, :in_process) do
      {:ok, wanted} when is_boolean(wanted) ->
        wanted

      :error ->
        case Keyword.get(opts, :relations, :all) do
          :all -> true
          {:except, names} -> Enum.any?(Argus.Schema.in_process_only(), &(&1 not in names))
          names when is_list(names) -> Enum.any?(Argus.Schema.in_process_only(), &(&1 in names))
        end
    end
  end

  @doc """
  The rows of the relations only passes in the VM read
  (`Argus.Schema.in_process_only/0`) for a module given as data, encoded
  as `Argus.Pipeline.Writer.encode/2` encodes a producer's: what the
  base's rows leave out when `in_process: false` asked, written on their
  own for a program of the caller's that reads one. A module they cannot
  be written for has none; the base's own extraction records why.

  A function in them is the id of its value, as in the base's other
  rows. The rows of what each id
  stands for are not among these: every function they name is one the
  module defines, whose row the base's own rows hold.
  """
  @spec in_process_rows(module_data()) :: %{atom() => binary()}
  def in_process_rows(%{module: _, functions: _} = data) do
    in_process = Argus.Schema.in_process_only()

    case in_process_facts(data) do
      {:ok, facts} ->
        facts
        |> Argus.Values.encode(Argus.Values.declared())
        |> Map.take(in_process)
        |> Writer.encode(Writer.written(:all))

      :error ->
        %{}
    end
  end

  # Emitting is what a module's own bytecode can fail, and the base's
  # extraction of the same module records why. What follows it is not
  # rescued: a row that cannot be encoded (a term that is no value of
  # its column's type) is a fault of argus's, and answering no rows for
  # it would leave no trace of one.
  defp in_process_facts(data) do
    {:ok, Emit.emit(data, in_process: :only)}
  rescue
    _ -> :error
  end

  # Runs `fun` with imprecision tracing on when `trace?`, leaving the flag
  # as it found it. The flag lives in the process dictionary.
  defp with_tracing(false, fun), do: fun.()

  defp with_tracing(true, fun) do
    was_tracing = Facts.tracing_enabled?()
    Facts.enable_tracing()

    try do
      fun.()
    after
      if not was_tracing, do: Facts.disable_tracing()
    end
  end

  # One `{:ok, shaped} | {:lost, shaped} | {:error, reason}` per module,
  # in input order: `:lost` for a module that outlived the timeout or
  # whose worker exited, whose facts are its one `extraction_error` row.
  # A `{:fault, exception, stacktrace}` in their place is a producer's
  # own fault, for the caller to raise.
  #
  # Nothing a module does takes the caller down. The workers are linked to
  # the caller, so a raise that escaped one would exit the caller (the
  # `:argus` compiler, a test process) before the stream could report it;
  # every step is therefore caught in the worker (`extract_module/4`), and
  # a worker that outlives the per-module timeout is killed on its own
  # (`on_timeout: :kill_task`) rather than failing the whole stream. Both
  # come back as an `extraction_error` row: what was lost is recorded
  # beside what was extracted, and the run goes on. Only an input that
  # cannot be read at all (`{:error, reason}` from disassembly) ends it,
  # and a fault of a producer's own code, which the worker hands back to
  # be raised in the caller.
  #
  # `shape` is what the worker does to a module's facts — a list of
  # `{producer, facts}`, `:base` first — before they cross to the caller,
  # which takes them one module at a time in input order: merging them
  # (`extract/2`), or encoding each producer's as the lines of its files
  # (`run/3`, `extract_module/2`), so the caller only writes. Encoding in
  # the caller left the workers waiting on it: on the Phoenix stack
  # writing the facts took longer than extracting them at eight workers.
  defp extract_stream(inputs, opts, memo, how, shape) do
    concurrency = Keyword.get(opts, :concurrency, System.schedulers_online())
    extractors = Keyword.get(opts, :extractors, [])
    task_timeout = Keyword.get(opts, :timeout, @default_timeout)
    trace? = tracing?(opts)

    inputs
    |> Task.async_stream(
      fn {path, kept} ->
        how = Map.put(how, :kept, kept)

        # A worker is linked to the caller: a fault of a producer's own
        # code crosses as a value, `{:fault, exception, stacktrace}`, and
        # is raised by the caller that reads the stream.
        try do
          extract_module(path, extractors, trace?, how, shape, memo)
        rescue
          fault in ConstructorError -> {:fault, fault, __STACKTRACE__}
        end
      end,
      max_concurrency: concurrency,
      # Ordered so that extracting the same modules twice produces the
      # same value. With `ordered: false` the reduce sees workers in
      # completion order, and `merge_facts/2` concatenates, so row order
      # varied run to run — measured at 8 distinct results from 8
      # extractions of the same 40 modules. Datalog has set semantics
      # and never noticed, but any consumer that memoizes, hashes or
      # diffs facts did: planchette had to sort every relation itself to
      # get value equality. Ordering costs a little buffering (a worker
      # that finishes early is held until its predecessors do) and buys
      # a property the whole workspace was otherwise re-deriving.
      ordered: true,
      timeout: task_timeout,
      on_timeout: :kill_task,
      zip_input_on_exit: true
    )
    |> Stream.map(fn
      {:ok, result} ->
        result

      {:exit, {{path, _kept}, :timeout}} ->
        reason = "extraction did not finish within #{task_timeout} ms"
        {:lost, shape.(lost_module(path, reason), nil, %{})}

      {:exit, {{path, _kept}, reason}} ->
        reason = "extraction exited: #{one_line(inspect(reason))}"
        {:lost, shape.(lost_module(path, reason), nil, %{})}
    end)
  end

  # Per-module extraction: disassemble, emit Layer 1 facts, run Layer 2
  # extractors, merge, with imprecision tracing on when asked: the flag
  # is cleared before a worker returns to the async pool.
  #
  # `shape` takes the module's facts, its kept base and the schema
  # reads (`Argus.Schema.Reads`) each producer's rows depend on. A module
  # whose extraction raised past every step's own rescue is the base's
  # one `extraction_error` row, and depends on whatever was read before
  # the raise.
  defp extract_module(path, extractors, trace?, how, shape, memo) do
    with_tracing(trace?, fn ->
      case Reads.track(fn -> shaped_module(path, extractors, how, shape, memo) end) do
        {{:crashed, facts}, recorded} -> {:ok, shape.(facts, nil, %{base: recorded})}
        {result, _recorded} -> result
      end
    end)
  end

  defp shaped_module(path, extractors, how, shape, memo) do
    with {:ok, facts, kept, reads} <- module_facts(path, extractors, memo, how) do
      # Shaped here, in the worker, so the rows cross to the caller as
      # tuples of small integers or as the bytes of their lines rather
      # than as every string they hold.
      {:ok, shape.(facts, kept, reads)}
    end
  rescue
    fault in ConstructorError -> reraise fault, __STACKTRACE__
    exception -> {:crashed, lost_module(path, describe(:error, exception, __STACKTRACE__))}
  catch
    kind, reason -> {:crashed, lost_module(path, describe(kind, reason, __STACKTRACE__))}
  end

  # `{:ok, [{producer, facts}], kept, reads}`, `:base` first and then
  # each extractor in order: what each producer made of the module, its
  # failures with it (a base step's in `:base`, an extractor's in its
  # own), when `how.keep` asks its base (`Argus.Pipeline.Base`), and
  # what each producer read of the schema: the base what computing the
  # module's base read and its own derivations, an extractor that and
  # its own reads. `how.base` says whether the base's own rows are
  # wanted: the derivations only they hold are skipped when not, and a
  # base kept from an earlier run (`how.kept`) stands in for computing
  # one.
  defp module_facts(path, extractors, memo, how) do
    case Reads.track(fn -> module_base(path, extractors, memo, how) end) do
      {{:ok, data, derive, kept}, module_reads} ->
        produced = run_extractors(data, extractors)

        {base, base_reads} =
          Reads.track(fn -> if how.base, do: valued(derive.(), :base), else: %{} end)

        reads =
          Map.new([
            {:base, :ordsets.union(module_reads, base_reads)}
            | for(
                {extractor, _facts, own} <- produced,
                do: {extractor, :ordsets.union(module_reads, own)}
              )
          ])

        facts = [
          {:base, base} | for({extractor, facts, _own} <- produced, do: {extractor, facts})
        ]

        {:ok, facts, kept, reads}

      {{:error, _} = error, _module_reads} ->
        error
    end
  end

  # What the extractors read of a module: `{:ok, data, derive, kept}`,
  # the module data they run over, the derivation of the base's own
  # rows (a function, run only when they are wanted), and the base to
  # keep, if asked for. A kept base that cannot be read is computed
  # afresh.
  defp module_base(path, extractors, memo, %{kept: kept} = how) when is_binary(kept) do
    case restore(kept, beam_input(path), extractors) do
      {:ok, restored} ->
        data =
          restored.data
          |> Map.merge(%{cfg: restored.cfg, reaching: restored.reaching})
          |> with_typed(restored.typed)
          |> extractor_data(memo, extractors)

        {:ok, data, fn -> %{} end, nil}

      :error ->
        module_base(path, extractors, memo, %{how | kept: nil})
    end
  end

  defp module_base(path, extractors, memo, how) do
    with {:ok, data} <- disassemble(path, Map.get(how, :inline, false)) do
      mod_str = inspect(data.module)

      # The relations only passes in the VM read are written when the
      # caller asked for their rows, and otherwise not at all: those
      # passes read the instructions.
      base_facts = Emit.emit(data, in_process: how.base and Map.get(how, :in_process, true))

      # A step that fails costs the module what that step provides and
      # nothing else.
      {cfgs, errors} = attempt("cfg", fn -> Kernels.Cfg.module(data) end, [])
      cfgs = cfgs || %{}
      {reaching, errors} = attempt("reaching", fn -> reaching(data) end, errors)

      # Decoded for the extractors that read them, and for a base kept
      # for a run in which one of them may.
      {typed, errors} =
        if how.keep or Enum.any?(extractors, &(&1 in @typed_readers)),
          do: attempt("decode", fn -> Typed.build(data, base_facts) end, errors),
          else: {:not_read, errors}

      kept = if how.keep, do: keep(data, kept_typed(typed), cfgs, reaching)

      data =
        data
        |> Map.merge(%{cfg: cfgs, reaching: reaching})
        |> with_typed(if(typed == :not_read, do: :not_read, else: {:ok, typed}))
        |> prepare_indexes()

      case {kept, Map.get(how, :on_prepared)} do
        {kept, callback} when is_binary(kept) and is_function(callback, 2) ->
          callback.(kept, data)

        _ ->
          :ok
      end

      data = extractor_data(data, memo, extractors)

      derive = fn ->
        {conditional, errors} =
          attempt(
            "conditional_call",
            fn -> Derive.conditional_calls(base_facts, cfgs) end,
            errors
          )

        {order, errors} =
          attempt(
            "block_order",
            fn -> Derive.block_order(base_facts, cfgs, Kernels.Cfg.branch_sites(data)) end,
            errors
          )

        base_facts
        |> merge_facts(Derive.def_use(reaching))
        |> merge_facts(conditional || %{})
        |> merge_facts(order || %{})
        |> merge_facts(error_facts(mod_str, errors))
      end

      {:ok, data, derive, kept}
    end
  end

  # A kept base holds the decoded facts or nil, as it always has.
  defp kept_typed(:not_read), do: nil
  defp kept_typed(typed), do: typed

  # A module handed over as data is taken as its caller made it (the
  # query graph hands over one canonical function at a time). A module
  # read from a beam is read through its transcript
  # (`Argus.Transcript`), so both extract from canonical functions and
  # write the same rows: labels numbered inside their function, and line
  # markers as ranks, which `line_table` reads as themselves and the
  # transcript's functions give their source lines back.
  #
  # A beam is read as compiled, or, with `inline_helpers: true`, as the
  # analyses read it (`Argus.Pipeline.Forwarders`).
  defp disassemble(%{module: _, functions: _} = data, _inline?), do: {:ok, data}

  defp disassemble(path, inline?) do
    with {:ok, data} <- Disassemble.disassemble_path(path) do
      {:ok, transcribed(if inline?, do: Forwarders.present(data), else: data)}
    end
  end

  defp inline?(opts), do: Keyword.get(opts, :inline_helpers, false)

  defp transcribed(data) do
    transcript = Transcript.new(data)

    Map.merge(data, %{
      functions: Enum.map(transcript.functions, &Transcript.Function.to_disassembled/1),
      line_table:
        Enum.reduce(transcript.functions, %{}, &Map.merge(&2, Transcript.Function.ranks(&1))),
      transcript: transcript
    })
  end

  defp beam_input(%{} = data), do: Map.get(data, :beam, "")
  defp beam_input(path), do: path

  # What every extractor reads besides the disassembly and the parts the
  # base computed: every call site indexed once (the extractors filter
  # the index rather than each walking the instruction stream), the
  # origins of each read, the run's memo of installed specs, and the
  # debug-info chunk when an extractor reads it.
  @doc "Shares immutable call-site and register-origin indexes between extractor calls."
  @spec prepare_indexes(map()) :: map()
  def prepare_indexes(data) do
    data
    |> Map.put_new_lazy(:call_sites, fn ->
      Argus.Extractor.CallSites.index(data.module, data.functions)
    end)
    |> Map.put_new_lazy(:origins_index, fn ->
      Argus.Extractor.Identity.origins_index(%{reaching: data.reaching})
    end)
  end

  defp extractor_data(data, memo, extractors) do
    data
    |> prepare_indexes()
    |> Map.put(:installed_specs, memo)
    |> with_debug_info(extractors)
  end

  # One extractor's failure costs its own rows and nothing else. Each
  # comes back with what it read of the schema itself.
  defp run_extractors(data, extractors) do
    mod_str = inspect(data.module)

    for extractor <- extractors do
      {result, reads} =
        Reads.track(fn ->
          attempt(
            inspect(extractor),
            fn ->
              data
              |> Argus.Extractor.Handed.within(fn -> extractor.extract(data) end)
              |> valued(extractor)
              |> well_formed!(extractor)
            end,
            []
          )
        end)

      case result do
        {nil, failed} -> {extractor, error_facts(mod_str, failed), reads}
        {facts, []} -> {extractor, facts, reads}
      end
    end
  end

  # A producer hands a value where a column is declared of a union
  # type or of a function, and an integer where it is declared a number,
  # the schema's or, for an extractor, its own
  # (`Argus.Values.declared/1`): each value becomes its id here, with
  # its constructors' given rows among the producer's own, and each
  # number its decimal text, so everything past this point holds text.
  # A term that is no value of its column's type, and a cell of a
  # number's column that is no integer of its range, fails the
  # producer's step, but for a value of a constructor the type does not
  # declare, which is the producer's code at fault on every module and
  # raises out of the run.
  defp valued(facts, producer) do
    declared = Argus.Values.declared(if producer == :base, do: [], else: [producer])
    Argus.Values.encode(facts, declared)
  end

  # Every column is a string once its values and numbers are spelled
  # (`valued/2`), as `Argus.Tsv` writes it. Anything else, an integer
  # in a column of text among it, is the extractor's bug, and it fails
  # the extractor's own step here: met later, by the writer, it failed
  # the whole module, and that failure was recorded as the base's, kept
  # under a key that holds none of the extractor's code, so the kept
  # rows went on serving the lost module after the extractor was fixed.
  defp well_formed!(facts, extractor) do
    Enum.each(facts, fn {relation, rows} ->
      Enum.each(rows, fn row ->
        case Enum.find_index(row, &(not is_binary(&1))) do
          nil -> :ok
          at -> raise ArgumentError, not_text(relation, row, at, extractor)
        end
      end)
    end)

    facts
  end

  # Read only when a row is refused: the column by its name where the
  # schema or the extractor declares the relation, by its place where
  # neither does.
  defp not_text(relation, row, at, extractor) do
    declared =
      for %{name: ^relation, fields: fields} <- Argus.Values.declarations(extractor).relations,
          do: fields

    fields =
      case {Argus.Schema.columns(relation), declared} do
        {{:ok, fields}, _} -> fields
        {:error, [fields | _]} -> fields
        {:error, []} -> []
      end

    column =
      case Enum.at(fields, at) do
        {name, _kind} -> "the column #{name}"
        nil -> "the column at #{at} (from 0)"
      end

    "#{column} of the relation #{relation} holds text, and the row " <>
      "#{inspect(row, limit: :infinity)} holds #{inspect(Enum.at(row, at))} there"
  end

  # The base kept for a later run; a base that cannot be kept is not,
  # and the facts are what they would have been.
  defp keep(data, typed, cfgs, reaching) do
    Base.keep(data, typed, cfgs, reaching)
  rescue
    _ -> nil
  end

  # A kept base read back, its decoded facts only for an extractor that
  # reads them; one that cannot be read is computed afresh.
  defp restore(kept, path, extractors) do
    {:ok, Base.restore(kept, path, typed: Enum.any?(extractors, &(&1 in @typed_readers)))}
  rescue
    _ -> :error
  end

  # Decoded facts not read back leave no `typed` in the module data:
  # `Argus.Extractor.Helpers.typed/1` computes them for an extractor that
  # asks after all.
  defp with_typed(data, {:ok, typed}), do: Map.put(data, :typed, typed)
  defp with_typed(data, :not_read), do: data

  # The extractors that read the debug-info chunk (`Helpers.debug_info/1`).
  # An Elixir module's chunk holds its whole definition, and inflating and
  # decoding it cost each of them as much as the rest of its work; it is
  # read once when any of them runs, and not at all when none does.
  @debug_info_readers [
    Argus.Extractors.ClauseHeads,
    Argus.Extractors.Generated,
    Argus.Extractors.Specs
  ]

  defp with_debug_info(data, extractors) do
    if Enum.any?(extractors, &(&1 in @debug_info_readers)) do
      Map.put(data, :debug_info, read_debug_info(data))
    else
      data
    end
  end

  # A chunk that cannot be read is no chunk, as it is to the extractors
  # reading it themselves: no extraction error is recorded for it.
  defp read_debug_info(data) do
    Helpers.debug_info(data)
  rescue
    _ -> :error
  end

  # What a run looks up once and every module asks again: the specs of
  # the remote modules the extractors read from the code path
  # (`Argus.Specs.installed/2`). Finding a module that is not loaded
  # walks the code path through the code server, which every worker
  # waits on in turn, and the answer cannot change while the run reads
  # the same path. The caller owns the table and deletes it when the run
  # is done; the workers read and fill it.
  #
  # The immutable source stays on the worker's heap, outside ETS. Only spec
  # results and read markers enter the table, so collecting reads never copies
  # the project's full source index.
  defp new_memo(opts) do
    Memo.new(Keyword.get(opts, :specs_source))
  end

  # `{value, errors}`: the step's result, or nil with the failure added to
  # `errors` as `{step, reason}`. A value written with a constructor its
  # type does not declare is no failure of the step on this module
  # (`Argus.Values.ConstructorError`): it would fail on every module, as
  # a notice each and no rows, so it is let out of the run.
  defp attempt(step, fun, errors) do
    {fun.(), errors}
  rescue
    fault in ConstructorError -> reraise fault, __STACKTRACE__
    exception -> {nil, [{step, describe(:error, exception, __STACKTRACE__)} | errors]}
  catch
    kind, reason -> {nil, [{step, describe(kind, reason, __STACKTRACE__)} | errors]}
  end

  defp error_facts(_mod_str, []), do: %{}

  defp error_facts(mod_str, errors) do
    %{extraction_error: for({step, reason} <- errors, do: [mod_str, step, reason])}
  end

  # The facts of a module none of whose facts survived: its one
  # `extraction_error` row, which is the base's.
  defp lost_module(path, reason) do
    [{:base, error_facts(module_label(path), [{"pipeline", reason}])}]
  end

  # What `extract/2`'s workers make of a module's facts: the producers'
  # merged, `:base` first. Decoding each module's rows where they were
  # extracted gives the rows decoding the merged facts would (a row
  # decodes on its own), in parallel: decoding the Phoenix stack's in
  # the caller took longer than extracting it.
  defp extract_shape(format) do
    finish = format_facts(format)

    fn produced, _kept, _reads ->
      produced
      |> Enum.reduce(%{}, fn {_producer, facts}, acc -> merge_facts(acc, facts) end)
      |> finish.()
    end
  end

  # Raw rows as `format:` asks for them.
  defp format_facts(:raw), do: & &1
  defp format_facts(:typed), do: &Argus.Facts.decode/1

  # The module's name as `function_def` spells it, read from the beam's
  # header alone; the path when even that fails (and a placeholder for
  # in-memory beam data, which has no path to show).
  defp module_label(%{module: module}), do: inspect(module)

  defp module_label(path) do
    target = if BeamSpy.BeamFile.beam_data?(path), do: path, else: String.to_charlist(path)

    case :beam_lib.info(target) do
      info when is_list(info) -> inspect(Keyword.fetch!(info, :module))
      {:error, :beam_lib, _} -> unnamed(path)
    end
  rescue
    _ -> unnamed(path)
  end

  defp unnamed(path) do
    if BeamSpy.BeamFile.beam_data?(path), do: "(beam data)", else: path
  end

  # The failure on one line, with the innermost frame of the step that
  # raised it: enough to find the bug, deterministic for the same code and
  # input. The pipeline's own frames are where every step is called from,
  # so they name nothing.
  @reason_limit 500

  defp describe(kind, reason, stacktrace) do
    banner = kind |> Exception.format_banner(reason, stacktrace) |> one_line()

    at =
      Enum.find_value(stacktrace, fn
        {mod, _fun, _arity, _location} = entry when is_atom(mod) and mod != __MODULE__ ->
          if String.starts_with?(Atom.to_string(mod), "Elixir.Argus."),
            do: " (at #{Exception.format_stacktrace_entry(entry)})"

        _ ->
          nil
      end)

    String.slice(banner, 0, @reason_limit) <> (at || "")
  end

  defp one_line(text), do: text |> String.trim() |> String.replace(~r/\s*\R\s*/, " ")

  # Reaching definitions with the parameters as sources, once per module
  # and never over the merged program (no edge crosses a function, and a
  # per-module result is what an incremental consumer reuses for every
  # module an edit did not touch). They are read off the per-function
  # solutions `Argus.Instr.Reaching` keeps, which the emitter's value walks
  # may already have solved and the extractors' walks go on to query, so
  # each function is solved once; `Argus.Dataflow.reaching_uses/2` over
  # the facts is the same set, solved again. The extractors that follow
  # values read them from `module_data`, and def_use is the
  # instruction-to-instruction part — a parameter pseudo-definition is
  # killed like any other write, so it never changes which instructions'
  # writes reach a read.
  defp reaching(data), do: Reaching.uses(data.module, data.functions)

  defp merge_facts(left, right) do
    Map.merge(left, right, fn _key, l, r -> r ++ l end)
  end

  # ── .facts file I/O ────────────────────────────────────────────────

  @doc """
  Writes extracted facts to `.facts` files in `output_dir` (one
  tab-separated file per relation).

  Empty files are materialized for every schema relation, so a solve never
  finds an input file missing. Callers that merge per-module fact maps
  themselves (rather than going through `run/3`) can use this to produce
  a solvable facts directory from in-memory facts.

  Expects raw-format facts (string rows, as returned by `extract/2` with
  the default `format: :raw`). The directory must already exist.
  """
  @spec write_facts(Argus.Facts.raw(), Path.t()) :: :ok | {:error, term()}
  def write_facts(facts, output_dir) do
    Enum.reduce_while(facts, :ok, fn {relation, rows}, :ok ->
      path = Path.join(output_dir, "#{relation}.facts")

      # An explicitly-empty relation produces a zero-byte file, not a
      # lone newline: an engine reads the blank line as a row of one
      # empty column and refuses it for a wider relation.
      case File.write(path, Argus.Tsv.encode(Enum.reverse(rows))) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:write_failed, path, reason}}}
      end
    end)
    |> case do
      :ok -> touch_relations(output_dir)
      error -> error
    end
  end

  # Empty files for every schema relation, so a solve never finds an
  # input file missing. Existing files are left alone: the directory is
  # listed once, where asking after each file was most of a small
  # extraction's time.
  defp touch_relations(output_dir, extractors \\ []) do
    case File.ls(output_dir) do
      {:ok, names} ->
        given =
          extractors |> Argus.Values.declared() |> Map.fetch!(:types) |> Argus.Values.given()

        relations =
          Enum.uniq(
            Argus.Schema.names() ++
              Enum.flat_map(extractors, & &1.relations()) ++ Enum.map(given, & &1.name)
          )

        # The directory says how its ids are written, for whatever
        # solves over it (`Argus.Facts.Format`).
        with :ok <- touch_missing(output_dir, MapSet.new(names), relations),
             do: Argus.Facts.Format.mark(output_dir)

      {:error, reason} ->
        {:error, {:write_failed, output_dir, reason}}
    end
  end

  defp touch_missing(output_dir, existing, relations) do
    Enum.reduce_while(relations, :ok, fn name, :ok ->
      file = "#{name}.facts"

      if MapSet.member?(existing, file) do
        {:cont, :ok}
      else
        path = Path.join(output_dir, file)

        case File.write(path, "", [:raw]) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, {:write_failed, path, reason}}}
        end
      end
    end)
  end
end
