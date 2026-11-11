defmodule Argus.Core do
  @moduledoc """
  Runs the core program (`Argus.Rules.Core`) over modules' primitive
  facts, and answers each module's rows of the relations it publishes.

  The core program is the only one that reads instruction-level
  relations (`Argus.Rules.Edb`). It joins nothing across modules: a
  module's rows are a function of the module's transcript, which is the
  grain extraction is cached at (`Argus.Graph.Functions`).

  `inputs/0` and `published/0` are read off the program when argus is
  compiled, so nothing here is a list kept by hand, and nothing a query
  reaches from here calls into the linker (`Argus.Staged` says why that
  matters).

  ## The switch

  The stage is off unless asked for (`enabled?/0`, or `core: true` to
  `Argus.Pipeline` and to `Argus.Graph.set_environment/2`). Off, the
  emitter writes these relations as it always has. On, the core
  program's rows stand in their place: the same rows, on every project
  measured. It is off because it is slower: the emitter decides these
  relations while it walks a function anyway, and the core program is
  given every instruction of the module again as text, in an engine
  that takes longer to start than most modules take to solve: a cold
  run of a large project is measurably slower with it on. What is on or
  off is part of what a module's kept facts are found by, so the two
  never mix in a store.

  ## One engine for several modules

  A module's rows do not depend on what else an engine holds, but an
  engine costs several milliseconds to start whatever it is given, which
  is more than most modules' rows cost to derive: a fresh engine for
  each of a large project's modules spends most of its time starting
  engines. So modules are solved together where they are asked
  for together, and their rows told apart afterwards by the module each
  row's first column names (`solve_many/2`):

    * a caller that holds several modules gives them all
      (`Argus.Pipeline`);
    * callers that each hold one, at the same time, share an engine
      (`solve_shared/2`, which the query graph's workers call): whatever
      is asked for while one engine runs is the next engine's batch.

  An engine still holds a batch and never a program: a batch is bounded
  by the modules and the bytes it takes (`max_modules/0`, `max_bytes/0`).

  ## Budget

  The program limits each relation it publishes (`Argus.Rules.Core`),
  and a solve is given `timeout/0` to finish. The limits are a module's:
  a batch that passes one is solved again a module at a time, so only a
  module that passes a limit by itself is refused. Its answer is
  `{:error, reason}`: the caller keeps the emitter's rows for it and
  reports the module (`refusal_rows/2`). Nothing is dropped silently.

  ## Telemetry

    * `[:argus, :core, :solve]` — an engine's solve, answered or
      refused: `%{duration: native_time, input_bytes: bytes, modules:
      count}`, `%{result: :ok | :refused}`. With the application
      variable `:core_usage` set, an answered solve's measurements also
      hold `peak_bytes`, the most memory its engine held
      (`Argus.FlowLog.Engine.usage/1`): one more request of each engine,
      asked for only when measuring.
  """

  @entry Argus.Rules.Core
  @file_name Argus.Rules.path(@entry)

  # The rules are read as this module compiles (as `Argus.Staged` reads
  # them): every rule module of the build is waited for, and each one's
  # source is named, so an edit to a rule compiles this again.
  for module <- Argus.Rules.compiled!() do
    @external_resource List.to_string(module.module_info(:compile)[:source])
  end

  @lowered (try do
              @entry |> Herbrand.Link.link!() |> Herbrand.Pass.lower(:flowlog)
            rescue
              error in Herbrand.Link.Error ->
                reraise CompileError,
                        [
                          file: error.file || __ENV__.file,
                          line: error.line || __ENV__.line,
                          description: error.detail || error.message
                        ],
                        __STACKTRACE__
            end)

  @manifest Herbrand.Program.manifest!(@lowered)

  @inputs for %{name: name, file: file} <- @manifest.inputs, do: {String.to_atom(name), file}
  @published for %{name: name, file: file} <- Herbrand.Program.Manifest.published(@manifest),
                 do: {String.to_atom(name), file}

  # What a module's rows are a function of besides its primitive facts:
  # the program as an engine reads it.
  @digest :crypto.hash(:sha256, Herbrand.FlowLog.Emit.emit(@lowered))

  @doc """
  Whether the core program writes the relations it publishes: the
  application variable `:core_stage`, else `ARGUS_CORE_STAGE` set to `1`
  or `true`, else false. See "The switch" in the module's documentation.
  """
  @spec enabled?() :: boolean()
  def enabled? do
    case Application.fetch_env(:argus_beam, :core_stage) do
      {:ok, enabled?} when is_boolean(enabled?) -> enabled?
      :error -> System.get_env("ARGUS_CORE_STAGE", "") in ["1", "true"]
    end
  end

  @max_modules 64
  @max_bytes 32 * 1024 * 1024

  @typedoc "A relation's rows as the lines of its file (`Argus.Tsv`)."
  @type encoded :: %{optional(atom()) => iodata()}

  @typedoc "A module's rows of each published relation, as the lines of its file, sorted."
  @type rows :: %{atom() => binary()}

  @typedoc """
  A module to solve: its name as its rows' IDs spell it (`inspect/1` of
  the module), and its primitive facts (`Argus.Edb.encode/1`; a relation
  left out has no rows).
  """
  @type request :: {String.t(), encoded()}

  @doc "The primitive relations the program reads, which are the ones a caller writes for it."
  @spec inputs() :: [atom()]
  def inputs, do: Keyword.keys(@inputs)

  @doc "The relations the program publishes: fact relations of `Argus.Schema`."
  @spec published() :: [atom()]
  def published, do: Keyword.keys(@published)

  @doc "A digest of the program as an engine reads it: what a cached solve is keyed by."
  @spec digest() :: binary()
  def digest, do: @digest

  @doc "The program's file under the rules' root (`Argus.Dl.path/1`)."
  @spec program_file() :: Path.t()
  def program_file, do: @file_name

  @doc "The milliseconds one engine's solve may take (`:core_timeout`, default a minute)."
  @spec timeout() :: pos_integer()
  def timeout, do: Application.get_env(:argus_beam, :core_timeout, 60_000)

  @doc "The most modules one engine is given."
  @spec max_modules() :: pos_integer()
  def max_modules, do: @max_modules

  @doc "The bytes of primitive facts past which an engine is given no further module."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  The primitive facts the program reads of a module given as its
  functions (`Argus.Transcript.Function`), encoded for `solve_many/2`.
  """
  @spec request(module(), [Argus.Transcript.Function.t()]) :: request()
  def request(module, functions) when is_atom(module) and is_list(functions) do
    encoded =
      functions
      |> Enum.map(&(&1 |> Argus.Edb.rows(only: inputs()) |> Argus.Edb.encode()))
      |> Enum.reduce(%{}, fn rows, acc ->
        Map.merge(acc, rows, fn _relation, earlier, later -> [earlier | later] end)
      end)

    {inspect(module), encoded}
  end

  @doc """
  Solves the program for each of `requests`, as few engines as their
  size allows (`max_modules/0`, `max_bytes/0`), and answers each in
  order: `{:ok, rows}`, every published relation's rows of that module,
  or `{:error, reason}` for a module that was refused by itself: a
  relation past its limit (`{:limitsize, relation, rows, limit}`), a
  solve past its timeout, or an engine that could not run
  (`Argus.FlowLog.describe_error/1` says each). `opts` are
  `Argus.FlowLog.engine/2`'s.

  Two requests of one name are never given to one engine: their rows
  could not be told apart.
  """
  @spec solve_many([request()], keyword()) :: [{:ok, rows()} | {:error, term()}]
  def solve_many(requests, opts \\ []) when is_list(requests) do
    requests
    |> Enum.with_index()
    |> batches()
    |> Enum.flat_map(&batch(&1, opts))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  @doc "Solves the program for one module, in an engine of its own (`solve_many/2`)."
  @spec solve(request(), keyword()) :: {:ok, rows()} | {:error, term()}
  def solve({name, inputs} = request, opts \\ []) when is_binary(name) and is_map(inputs) do
    [answer] = solve_many([request], opts)
    answer
  end

  @doc """
  Solves the program for one module in an engine shared with whatever
  other processes ask at the same time (`Argus.Core.Batcher`): the
  answer is `solve/2`'s, and the engine one of far fewer.
  """
  @spec solve_shared(request()) :: {:ok, rows()} | {:error, term()}
  def solve_shared({name, inputs} = request) when is_binary(name) and is_map(inputs),
    do: Argus.Core.Batcher.solve(request)

  @doc """
  What stands for a module the program was not solved for: the rows of
  `extraction_error` that say so, encoded. The caller keeps the
  emitter's rows of the published relations beside it.
  """
  @spec refusal_rows(module() | String.t(), term()) :: %{extraction_error: binary()}
  def refusal_rows(module, reason) do
    name = if is_atom(module), do: inspect(module), else: module

    message =
      "the core program was not solved for this module, whose call, send, try, closure " <>
        "and receive rows are the emitter's: " <> describe(reason)

    rows = %{extraction_error: [[name, "core", message]]}
    Argus.Pipeline.Writer.encode(rows, MapSet.new([:extraction_error]))
  end

  @doc "What a refusal's reason says (`Argus.FlowLog.describe_error/1`)."
  @spec describe(term()) :: String.t()
  def describe(reason), do: flowlog().describe_error(reason)

  # The engine and the rules' tree are reached by name, as the query
  # graph reaches an extractor: a producer's rows are kept by the code
  # extraction reaches (`Argus.Graph.Code`), which this module is part
  # of, and neither the solver's code nor the text of every rule is
  # what a module's facts are a function of. What the rows here do
  # depend on is in their key instead: this program's digest, and the
  # engine's version (`Argus.Graph.Functions`).
  defp flowlog, do: Module.concat(Argus, FlowLog)
  defp engine_module, do: Module.concat([Argus, FlowLog, Engine])
  defp program_path, do: Module.concat(Argus, Dl).path(@file_name)

  # ---------------------------------------------------------------------------
  # Batches
  # ---------------------------------------------------------------------------

  # Indexed requests in the batches an engine takes: each within the
  # bounds, and no two requests of one name together.
  defp batches(indexed) do
    {done, open} =
      Enum.reduce(indexed, {[], nil}, fn {{name, inputs}, _index} = entry, {done, open} ->
        bytes = size(inputs)

        case open do
          %{names: names, bytes: held, entries: entries}
          when not is_map_key(names, name) and map_size(names) < @max_modules and
                 held + bytes <= @max_bytes ->
            {done,
             %{names: Map.put(names, name, true), bytes: held + bytes, entries: [entry | entries]}}

          _full_or_none ->
            {close(open, done), %{names: %{name => true}, bytes: bytes, entries: [entry]}}
        end
      end)

    Enum.reverse(close(open, done))
  end

  defp close(nil, done), do: done
  defp close(%{entries: entries}, done), do: [Enum.reverse(entries) | done]

  defp size(inputs), do: inputs |> Map.values() |> Enum.map(&IO.iodata_length/1) |> Enum.sum()

  # One engine for a batch. A batch of several that is refused is solved
  # again a module at a time: the limits are a module's.
  defp batch([{request, index}], opts), do: [{index, alone(request, opts)}]

  defp batch(entries, opts) do
    merged =
      Enum.reduce(entries, %{}, fn {{_name, inputs}, _index}, acc ->
        Map.merge(acc, inputs, fn _relation, earlier, later -> [earlier | later] end)
      end)

    case engine(merged, length(entries), opts) do
      {:ok, rows} ->
        apart = apart(rows, Enum.map(entries, fn {{name, _inputs}, _index} -> name end))
        for {{name, _inputs}, index} <- entries, do: {index, {:ok, Map.fetch!(apart, name)}}

      {:error, _reason} ->
        for {request, index} <- entries, do: {index, alone(request, opts)}
    end
  end

  defp alone({_name, inputs}, opts), do: engine(inputs, 1, opts)

  # A batch's rows by module: each line belongs to the module its first
  # column, a function's or an instruction's ID, begins with.
  defp apart(rows, names) do
    empty = Map.new(@published, fn {relation, _file} -> {relation, []} end)
    known = Map.new(names, &{&1, true})

    by_module =
      Enum.reduce(rows, Map.new(names, &{&1, empty}), fn {relation, bytes}, acc ->
        bytes
        |> :binary.split("\n", [:global, :trim])
        |> Enum.reduce(acc, fn line, acc ->
          name = module_of(line, known, names)

          Map.update!(acc, name, fn held ->
            %{held | relation => [[line, ?\n] | held[relation]]}
          end)
        end)
      end)

    Map.new(by_module, fn {name, held} ->
      {name,
       Map.new(held, fn {relation, lines} ->
         {relation, lines |> Enum.reverse() |> IO.iodata_to_binary()}
       end)}
    end)
  end

  # An ID opens with its module as `inspect/1` spells it and a colon.
  # A module spelled plainly (`Mod.Name`, `:name`) holds no colon after
  # its first character, so it ends at the next one; a quoted atom may
  # hold any, and is found by trying each name.
  defp module_of(<<":\"", _::binary>> = line, _known, names), do: prefix_of(line, names)

  defp module_of(<<first, rest::binary>> = line, known, names) do
    case :binary.match(rest, ":") do
      {at, 1} ->
        name = binary_part(line, 0, at + 1)

        case known do
          %{^name => true} -> name
          _unknown -> prefix_of(<<first, rest::binary>>, names)
        end

      :nomatch ->
        prefix_of(line, names)
    end
  end

  defp prefix_of(line, names) do
    Enum.find(names, fn name ->
      size = byte_size(name)
      match?(<<^name::binary-size(^size), ":", _::binary>>, line)
    end) || raise "the core program answered a row of no module it was given: #{inspect(line)}"
  end

  # ---------------------------------------------------------------------------
  # An engine
  # ---------------------------------------------------------------------------

  defp engine(inputs, modules, opts) do
    started = System.monotonic_time()
    bytes = size(inputs)

    {result, peak} =
      case with({:ok, built} <- built(opts), do: run(built, inputs)) do
        {:ok, rows, peak} -> {{:ok, rows}, peak}
        {:error, _reason} = refused -> {refused, nil}
      end

    measurements = %{
      duration: System.monotonic_time() - started,
      input_bytes: bytes,
      modules: modules
    }

    measurements = if peak, do: Map.put(measurements, :peak_bytes, peak), else: measurements

    :telemetry.execute([:argus, :core, :solve], measurements, %{
      result: if(match?({:ok, _rows}, result), do: :ok, else: :refused)
    })

    result
  end

  # The program's engine, found once for the rules' tree and the engine
  # asked for: finding it reads the program and digests it.
  defp built(opts) do
    path = program_path()
    key = {__MODULE__, path, Keyword.take(opts, [:engine])}

    case :persistent_term.get(key, nil) do
      nil ->
        with {:ok, built} <- flowlog().engine(path, Keyword.put_new(opts, :progress, false)) do
          :persistent_term.put(key, built)
          {:ok, built}
        end

      built ->
        {:ok, built}
    end
  end

  defp run(built, inputs) do
    dir = scratch()

    try do
      out = Path.join(dir, "out")
      File.mkdir_p!(out)

      files =
        Map.new(@inputs, fn {relation, file} ->
          path = Path.join(dir, file)
          File.write!(path, Map.get(inputs, relation, []), [:raw])
          {Atom.to_string(relation), path}
        end)

      with {:ok, engine} <- flowlog().start_engine(built, workers: 1) do
        try do
          with {:ok, _report} <- engine_module().commit(engine, out, files, %{}, timeout()) do
            rows =
              Map.new(@published, fn {relation, file} ->
                case File.read(Path.join(out, file)) do
                  {:ok, bytes} -> {relation, bytes}
                  {:error, :enoent} -> {relation, ""}
                end
              end)

            {:ok, rows, peak(engine)}
          end
        after
          engine_module().stop(engine)
        end
      end
    after
      File.rm_rf(dir)
    end
  end

  defp peak(engine) do
    with true <- Application.get_env(:argus_beam, :core_usage, false),
         {:ok, %{peak_bytes: bytes}} <- engine_module().usage(engine) do
      bytes
    else
      _not_asked_or_not_known -> nil
    end
  end

  defp scratch do
    dir =
      Path.join(
        System.tmp_dir!(),
        "argus_core_#{:os.getpid()}_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(dir)
    dir
  end
end

defmodule Argus.Core.Batcher do
  @moduledoc """
  Gives the core program's callers of one moment one engine
  (`Argus.Core.solve_shared/1`).

  The query graph extracts modules side by side, each worker asking for
  its own module's rows. A request that finds no engine running starts
  one at once, for itself alone. Every request that arrives while an
  engine runs waits, and the waiting ones are the next engine's batch
  (`Argus.Core.solve_many/2`, which bounds a batch and solves a refused
  one a module at a time). So a lone request waits for nothing, and a
  busy run starts an engine for every several modules.

  The process starts on first use and lives as long as the VM, as
  `Argus.FlowLog.Pool` does: argus has no application to supervise it.
  A batch is solved in a process of its own, which its engine is linked
  to: a batch that crashes answers its own callers the crash, and the
  next batch starts.
  """

  use GenServer

  alias Argus.Core

  @doc "Solves the program for `request` with whatever else is asked for meanwhile."
  @spec solve(Core.request()) :: {:ok, Core.rows()} | {:error, term()}
  def solve({_name, _inputs} = request),
    do: GenServer.call(ensure_started(), {:solve, request}, :infinity)

  defp ensure_started do
    case Process.whereis(__MODULE__) do
      nil ->
        case GenServer.start(__MODULE__, [], name: __MODULE__) do
          {:ok, pid} -> pid
          {:error, {:already_started, pid}} -> pid
        end

      pid ->
        pid
    end
  end

  @impl GenServer
  def init([]), do: {:ok, %{waiting: [], running: nil}}

  @impl GenServer
  def handle_call({:solve, request}, from, state),
    do: {:noreply, start(%{state | waiting: [{from, request} | state.waiting]})}

  @impl GenServer
  def handle_info({ref, answers}, %{running: {ref, _monitor, callers}} = state)
      when is_reference(ref) do
    callers
    |> Enum.zip(answers)
    |> Enum.each(fn {from, answer} -> GenServer.reply(from, answer) end)

    {:noreply, %{state | running: {:answered, ref}}}
  end

  def handle_info({:DOWN, monitor, :process, _pid, reason}, state) do
    case state.running do
      {_ref, ^monitor, callers} ->
        error = {:error, {:flowlog_engine_down, reason}}
        Enum.each(callers, &GenServer.reply(&1, error))
        {:noreply, start(%{state | running: nil})}

      {:answered, _ref} ->
        {:noreply, start(%{state | running: nil})}

      _another ->
        {:noreply, state}
    end
  end

  def handle_info(_other, state), do: {:noreply, state}

  # The next batch, when no engine runs: the waiting requests in the
  # order they came, as many as one engine takes, and one of a name.
  defp start(%{running: nil, waiting: [_ | _] = waiting} = state) do
    {batch, rest} = take(Enum.reverse(waiting))
    {callers, requests} = Enum.unzip(batch)
    ref = make_ref()
    owner = self()

    {_pid, monitor} = spawn_monitor(fn -> send(owner, {ref, Core.solve_many(requests)}) end)
    %{state | running: {ref, monitor, callers}, waiting: Enum.reverse(rest)}
  end

  defp start(state), do: state

  defp take(queued) do
    {batch, rest, _names, _bytes} =
      Enum.reduce(queued, {[], [], %{}, 0}, fn {_from, {name, inputs}} = entry,
                                               {batch, rest, names, bytes} ->
        size = inputs |> Map.values() |> Enum.map(&IO.iodata_length/1) |> Enum.sum()

        if not is_map_key(names, name) and map_size(names) < Core.max_modules() and
             (batch == [] or bytes + size <= Core.max_bytes()) do
          {[entry | batch], rest, Map.put(names, name, true), bytes + size}
        else
          {batch, [entry | rest], names, bytes}
        end
      end)

    {Enum.reverse(batch), Enum.reverse(rest)}
  end
end
