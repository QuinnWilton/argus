defmodule Argus.FlowLog do
  @moduledoc """
  argus's Datalog engine: FlowLog (https://github.com/flowlog-rs/flowlog),
  which compiles a program into a Differential Dataflow executable that
  keeps its results up to date as its facts change.

  Every program argus solves runs in an engine of its own
  (`Argus.FlowLog.Engine`), built once per program digest from the
  toolchain argus carries (`Argus.FlowLog.Toolchain`,
  `Argus.FlowLog.Program`). The query graph keeps engines between
  solves (`Argus.FlowLog.Pool`, `Argus.FlowLog.Solve`), so a solve over
  facts that moved a little is a small epoch of an engine that already
  holds the rest. `run/3` here is the one-shot form: one engine, one
  commit of a facts directory, and the engine stopped.

  ## Programs

  A program is FlowLog's Soufflé-style dialect. argus hosts one whose
  every `.input` relation is declared `mutable` (an engine deletes the
  rows a relation loses) and whose inputs and outputs have columns of
  strings, numbers and ids (a union value's column holds its id); the tool says why it rejects another
  (`Argus.FlowLog.Program.inspect/2`).
  """

  alias Argus.FlowLog.Engine
  alias Argus.FlowLog.Native
  alias Argus.FlowLog.Program
  alias Argus.FlowLog.Text
  alias Argus.FlowLog.Toolchain
  alias Argus.FlowLog.Values

  @typedoc """
  What a column of a row holds: text as it is, a number as an integer, a
  float as a float (`:nan`, `:infinity` and `:neg_infinity` for the three
  that are no number), a boolean, a union value as a tuple that opens
  with its constructor's name (a function as its ID), and a list as a
  list of these.
  """
  @type value ::
          String.t()
          | integer()
          | float()
          | :nan
          | :infinity
          | :neg_infinity
          | boolean()
          | tuple()
          | [value()]

  @typedoc "A solve's rows by relation, each column a `t:value/0`."
  @type result :: %{String.t() => [[value()]]}

  # 5 minutes: how long a commit may run by default.
  @default_timeout 300_000

  @doc "How long a commit may run when `:timeout` does not say: five minutes."
  @spec default_timeout() :: pos_integer()
  def default_timeout, do: @default_timeout

  @doc """
  The most dataflow worker threads an engine runs: `ARGUS_FLOWLOG_WORKERS`,
  else the smaller of four and the VM's schedulers.
  """
  @spec default_workers() :: pos_integer()
  def default_workers do
    case env_workers() do
      {:ok, n} -> n
      :none -> min(4, System.schedulers_online())
    end
  end

  defp env_workers do
    case Argus.Env.positive(:flowlog_workers) do
      nil -> :none
      n -> {:ok, n}
    end
  end

  # A worker per this much of a program's input, by default.
  @bytes_per_worker 8_000_000

  @doc """
  The worker threads an engine over `input_bytes` of facts runs. A count
  is itself; `:auto` (the default everywhere) is `ARGUS_FLOWLOG_WORKERS`
  when that is set, and otherwise a worker per 8 MB of the program's
  input, from one to `default_workers/0`.

  Every worker builds the whole dataflow, and each of its operators
  holds memory whatever the facts: about 60 MB of a large analysis's
  (races, 10,000 operators) per worker over no rows at all. A small
  solve gains no time from more workers, and a kept engine's edits gain
  none at any size (`mix argus.flowlog bench`, over 18, 96 and 1,306
  modules: their edits took the same at one worker as at four), while a
  large solve from scratch takes about half as long on four. Measured
  over 96 modules (postgrex), the engines of every program kept 1.15 GB
  instead of 2.1 GB, and took 2.2s instead of 1.75s from scratch, one
  after another; over 18 they kept 490 MB instead of 1.66 GB, in the same
  time, and over 1,306 nothing changed. An engine keeps the workers it
  started with.
  """
  @spec workers(pos_integer() | :auto, non_neg_integer()) :: pos_integer()
  def workers(count, _input_bytes) when is_integer(count) and count > 0, do: count

  def workers(:auto, input_bytes) when is_integer(input_bytes) and input_bytes >= 0 do
    case env_workers() do
      {:ok, n} ->
        n

      :none ->
        (input_bytes + @bytes_per_worker - 1)
        |> div(@bytes_per_worker)
        |> max(1)
        |> min(default_workers())
    end
  end

  @doc """
  Whether argus can solve: the toolchain is installed, or can be (Rust
  builds it, or, without Rust, the release's prebuilt bundle supplies
  one: `Argus.FlowLog.Prebuilt`). Asking builds or fetches it where it
  is missing, as the first solve would: Rust being installed does not
  say its build succeeds (a machine that cannot fetch FlowLog has no
  engine either).
  """
  @spec available?() :: boolean()
  def available?, do: availability() == :ok

  @doc "The message to show a user when `available?/0` is false."
  @spec not_found_message() :: String.t()
  def not_found_message do
    case availability() do
      :ok -> "the FlowLog toolchain is available"
      {:error, reason} -> reason |> Toolchain.describe() |> sentence()
    end
  end

  # What follows the message (a notice's advice) starts a sentence.
  defp sentence(message) do
    if String.ends_with?(message, [".", "!", "?"]), do: message, else: message <> "."
  end

  @doc """
  `:ok` when argus can solve (`available?/0`), or why it cannot, as
  `Argus.FlowLog.Toolchain.ensure/1` gives it.
  """
  @spec availability() :: :ok | {:error, reason :: term()}
  def availability do
    with {:ok, _toolchain} <- Toolchain.ensure(), do: :ok
  end

  @doc """
  Whether `reason`, which a solve or a run answered, says this machine
  has no engine to run the program in (none can be built, fetched or
  run), rather than that the program's solve went wrong: the toolchain
  is unavailable, a build failed, or the program needs a compiled
  engine and there is no Rust. A stage's failure is its reason's.

  A frontend tells the two apart (`Argus.Report.Notice`): an analysis
  that degraded fails a build, and a machine without engines does so
  only where the configuration requires them.
  """
  @spec engine_unavailable?(term()) :: boolean()
  def engine_unavailable?({:flowlog_unavailable, _reason}), do: true
  def engine_unavailable?({:build_failed, _what, _log, _tail}), do: true
  def engine_unavailable?({:needs_rust, _program}), do: true
  def engine_unavailable?({:no_engines, _rust, _prebuilt}), do: true
  def engine_unavailable?({:rust_missing, _detail}), do: true
  def engine_unavailable?({:rust_too_old, _found, _needed}), do: true

  def engine_unavailable?({stage, reason}) when stage in [:points_to, :values],
    do: engine_unavailable?(reason)

  def engine_unavailable?(_reason), do: false

  @doc """
  A description of an error a solve or a run answers, for a report:
  the engine's own, a stage's as its readers are answered it, and what
  writing a program, reading its values or keeping its outputs can
  fail with. An exception is its message.

  A reason no clause knows is `inspect/1` of itself. The reasons the
  code on a solve's path answers each have a clause, which the suite
  holds it to.
  """
  @spec describe_error(term()) :: String.t()
  def describe_error({:flowlog_unavailable, reason}), do: Toolchain.describe(reason)
  def describe_error({:build_failed, _, _, _} = reason), do: Toolchain.describe(reason)
  def describe_error({:needs_rust, _} = reason), do: Toolchain.describe(reason)

  def describe_error({:refused, refusal}), do: describe_error(refusal)

  def describe_error({:limitsize, relation, rows, limit}),
    do: "#{relation} outgrew its limit of #{limit} rows (.limitsize), holding #{rows}"

  def describe_error({:generic_refused, path, refusal}),
    do:
      "the generic engine does not run #{path} (#{refusal}); unset ARGUS_FLOWLOG_ENGINE " <>
        "to build it"

  def describe_error({:flowlog_tool, status, out}),
    do:
      "argus-flowlog-tool exited with status #{status}" <>
        if(String.trim(out) == "", do: "", else: ":\n" <> String.trim(out))

  def describe_error({:flowlog_program, path, diagnostic}),
    do: "#{path} does not compile:\n#{diagnostic}"

  def describe_error(:flowlog_timeout), do: "the engine did not finish within the solve's timeout"

  def describe_error({:value_declared, type, stage}),
    do:
      "the type `#{type}` is declared otherwise by the stage #{inspect(stage)} than by the " <>
        "program that reads it: a row of one's constructor is no row of the other's"

  def describe_error({:valued_relation, relation, program}),
    do:
      "#{program_name(program)} reads `#{relation}`, whose rows hold union values as ids, and " <>
        "is no program argus can give the values' rows to: `.dl` text declares no union " <>
        "type. Write the program as a rule module that includes argus's own (`use " <>
        "Herbrand.Rules`, `include Argus.Rules.Clientlib.Imports`) and run it as `{:rules, " <>
        "Module}`"

  def describe_error({:rules_not_written, module, :not_a_rule_module}),
    do: "#{inspect(module)} is no rule module (`use Herbrand.Rules`)"

  def describe_error({:rules_not_written, module, {:unlowered, message}}),
    do: "#{inspect(module)} cannot be lowered for FlowLog: #{message}"

  def describe_error({:value_limit, type, rows, limit}),
    do:
      "the solve holds more values of the type `#{type}` than its `bound:` of #{limit}, " <>
        "holding #{rows}"

  def describe_error({:value_bound, type}),
    do: "the solve would have built a list of the type `#{type}` past its `max:`"

  # Rows given to a rule module's input that Herbrand refuses where
  # they are given (`Herbrand.FlowLog.inputs/2`): its message names the
  # input, the column and the value.
  def describe_error({:bad_input, message}) when is_binary(message),
    do: "the rows given to the program are refused: #{message}"

  def describe_error({:flowlog_error, kind, message}),
    do: "the engine refused the commit (#{kind}): #{message}"

  def describe_error({:flowlog_engine_exit, status, log}) when is_integer(status),
    do: "the engine exited with status #{status}#{if log != "", do: ":\n" <> log, else: ""}"

  # Its pipe closed before it answered (`:epipe`): what it logged says why.
  def describe_error({:flowlog_engine_exit, reason, log}),
    do:
      "the engine stopped before it answered (#{inspect(reason)})" <>
        if(log != "", do: ":\n" <> log, else: "")

  def describe_error({:flowlog_engine_down, reason}), do: "the engine stopped: #{inspect(reason)}"

  def describe_error({:flowlog_stale_engine, exe, wanted, got}),
    do: "the engine #{exe} was built for program #{got}, not #{wanted}; remove it to rebuild"

  # ── What a run answers beyond the engine's own errors ────────────────

  # An error that is an exception says itself (`Argus.MissingRelationError`
  # for an input nobody writes, with what to do about it).
  def describe_error(%{__exception__: true} = error), do: Exception.message(error)

  def describe_error({:crashed, banner}) when is_binary(banner), do: "it raised: " <> banner

  # A stage that failed, as its readers are answered it.
  def describe_error({{:dl, path}, reason}),
    do: "the stage #{path} failed: " <> describe_error(reason)

  def describe_error({:stage0, reason}),
    do: "stage 0 (the call graph) failed: " <> describe_error(reason)

  def describe_error({:arguments, reason}),
    do: "the arguments stage failed: " <> describe_error(reason)

  def describe_error({:points_to, reason}),
    do: "the points-to stage failed: " <> describe_error(reason)

  def describe_error({:values, reason}),
    do: "the values stage failed: " <> describe_error(reason)

  def describe_error({:over_budget, over}) when is_list(over) do
    reached =
      Enum.map_join(over, ", ", fn {relation, rows, budget} ->
        "#{relation} reached #{rows} rows, over #{budget}"
      end)

    "the stage outgrew its budget in every form it runs in (#{reached})"
  end

  def describe_error({:missing_output, file}),
    do: "its solve did not write #{file}, which the program declares as an output"

  def describe_error({:missing_entry, digest}),
    do:
      "the store no longer holds an entry a kept solve names (#{digest}); the next run " <>
        "solves again"

  def describe_error({:flowlog_previous_missing, relation}),
    do:
      "the engine no longer holds the rows it was last given for #{relation}; the next " <>
        "solve gives it every row again"

  def describe_error({:input_failed, name, reason}),
    do: "the input #{name} could not be handed to the engine: " <> describe_error(reason)

  def describe_error({:adopt_failed, file, reason}),
    do: "the output #{file} could not be kept in the store: " <> describe_error(reason)

  def describe_error({:relation_write_failed, relation, reason}),
    do: "the facts of #{relation} could not be written: " <> describe_error(reason)

  def describe_error({:hand_on_failed, relation, reason}),
    do:
      "the values a stage wrote of #{relation} could not be handed on to the facts " <>
        "directory: " <> describe_error(reason)

  def describe_error({:publish_failed, name, reason}),
    do: "the stage's relation #{name} could not be put in the facts directory: " <> posix(reason)

  def describe_error({:link_failed, relation, reason}),
    do: "the facts of #{relation} could not be linked into the facts directory: " <> posix(reason)

  def describe_error({:write_failed, what, reason}),
    do: "#{what} could not be written: " <> posix(reason)

  def describe_error({:mkdir_failed, reason}),
    do: "a directory for the facts could not be made: " <> posix(reason)

  def describe_error({:mkdir_failed, dir, reason}),
    do: "the directory #{dir} could not be made: " <> posix(reason)

  def describe_error({:unreadable, path}), do: "the program's file #{path} cannot be read"

  def describe_error({:unreadable_values, path, {:format, found}}) do
    says = if found == :none, do: "says no format", else: "is of format #{inspect(found)}"

    "the sidecar #{path} of the program #{says}, and this version of argus reads format " <>
      "#{Values.format()}: it was written by another version, which reads a solve back " <>
      "another way. Write the program again (`Argus.FlowLog.write/3`; argus's own programs are " <>
      "written when argus is compiled)"
  end

  def describe_error({:unreadable_values, path, reason}),
    do:
      "the sidecar #{path} of the program cannot be read (#{posix(reason)}): write the " <>
        "program again (`Argus.FlowLog.write/3`)"

  def describe_error({:facts_format, _dir, _found} = refusal),
    do: Argus.Facts.Format.describe(refusal)

  def describe_error({:unreadable_given, path, reason}),
    do: "the given values in #{path} cannot be read: " <> posix(reason)

  def describe_error({:rules_not_found, path}), do: "there is no program at #{path}"

  def describe_error({:unknown_analysis, name}),
    do:
      "#{inspect(name)} names no analysis (`Argus.Analysis.builtin_analyses/0` lists argus's own)"

  def describe_error({:rules_not_written, module, reason}),
    do: "#{inspect(module)} could not be written as a program: " <> describe_error(reason)

  def describe_error({:unlowered, message}) when is_binary(message),
    do: "the program cannot be lowered for FlowLog: #{message}"

  def describe_error({:unchecked, diagnostics}) when is_list(diagnostics) do
    # Named at run time, as in `solve/3`: the diagnostics are
    # Herbrand's to render, and a call by name would put Herbrand in
    # the code every query of the graph is versioned by.
    hosted = Module.concat(__MODULE__, "Hosted")
    "the program does not check:\n" <> hosted.unchecked(diagnostics)
  end

  def describe_error({:not_found, module}),
    do: "no compiled module #{inspect(module)} was found to analyze"

  def describe_error({:external, module}),
    do: "#{inspect(module)} is none of the program's modules"

  def describe_error({:no_beam, module}),
    do:
      "the code of #{inspect(module)} is not on the code path, so nothing can be versioned by it"

  def describe_error({:blob_missing, digest}),
    do: "the store no longer holds the facts kept under #{digest}; the next run extracts again"

  def describe_error({:facts_lost, beam, digest, reason}),
    do:
      "the facts kept for #{inspect(beam)} (#{digest}) cannot be read back " <>
        "(#{describe_error(reason)}); the next run extracts again"

  def describe_error({:not_reproduced, _made}),
    do: "extracting the module again did not give the facts that were kept for it"

  def describe_error({:build_crashed, reason}),
    do: "the engine's build stopped before it finished (#{inspect(reason)})"

  def describe_error({:plan_timeout, path}),
    do: "FlowLog did not plan #{path} in time"

  def describe_error({:plan_exit, path, status}),
    do: "the FlowLog tool exited with status #{status} while planning #{path}"

  def describe_error({:plan_refused, path, refused}),
    do: "the FlowLog tool refused to plan #{path}: #{inspect(refused)}"

  def describe_error(:flowlog_engine_down), do: "the engine stopped and answers nothing more"

  def describe_error(:solver_unset),
    do: "the session's engine settings are not set (`Argus.Graph.set_environment/2`)"

  # Why there is no toolchain, when it is answered without its wrapper.
  def describe_error({:rust_missing, _} = reason), do: Toolchain.describe(reason)
  def describe_error({:rust_too_old, _, _} = reason), do: Toolchain.describe(reason)
  def describe_error({:untrusted_root, _, _} = reason), do: Toolchain.describe(reason)
  def describe_error({:unwritable_root, _, _} = reason), do: Toolchain.describe(reason)
  def describe_error({:no_engines, _, _} = reason), do: Toolchain.describe(reason)

  # A file error by its code, in words.
  def describe_error(reason) when is_atom(reason) and reason not in [nil, true, false] do
    case posix_text(reason) do
      nil -> inspect(reason)
      text -> text
    end
  end

  # A reason nothing above knows. `Argus.FlowLog.DescribeErrorTest`
  # holds every reason a solve or a run answers to a clause of its own.
  def describe_error(reason), do: inspect(reason)

  # A file error's code in words, any other reason as it describes itself.
  defp posix(reason) when is_atom(reason), do: posix_text(reason) || inspect(reason)
  defp posix(reason), do: describe_error(reason)

  defp posix_text(code) do
    case :file.format_error(code) do
      ~c"unknown POSIX error" ++ _ -> nil
      text -> "#{text} (#{code})"
    end
  end

  defp program_name(path) when is_binary(path), do: path
  defp program_name(program), do: inspect(program)

  @doc false
  # The digest naming a program as a solve of it reads it, and the engine
  # built from it: its files as `Argus.FlowLog.Text.declared_digest/2` counts
  # them for the relations it loads, and the toolchain's sources (which pin
  # FlowLog's revision, and with it what every rule means).
  @spec program_digest(Path.t(), [String.t()] | :all) :: String.t()
  def program_digest(rules_path, relations) do
    declared = Text.declared_digest(rules_path, relations)

    :crypto.hash(:sha256, :erlang.term_to_binary({declared, Native.digest()}))
    |> Base.encode16(case: :lower)
  end

  # The program's manifest (`Argus.FlowLog.Program.inspect/2`), memoized
  # for the VM by the program's files and the toolchain.
  @doc false
  @spec manifest(Path.t(), keyword()) :: {:ok, Program.manifest()} | {:error, term()}
  def manifest(rules_path, opts \\ []) do
    path = Path.expand(rules_path)

    with {:ok, toolchain} <- toolchain(opts) do
      digest = Text.program_digest(path)
      key = {__MODULE__, :manifest, path}

      case :persistent_term.get(key, nil) do
        {^digest, toolchain_key, manifest} when toolchain_key == toolchain.key ->
          {:ok, manifest}

        _ ->
          with {:ok, manifest} <- Program.inspect(toolchain, path) do
            :persistent_term.put(key, {digest, toolchain.key, manifest})
            {:ok, manifest}
          end
      end
    end
  end

  @doc false
  # The relations a program reads, by name, sorted.
  @spec input_relations(Path.t(), keyword()) :: {:ok, [String.t()]} | {:error, term()}
  def input_relations(rules_path, opts \\ []) do
    with {:ok, manifest} <- manifest(rules_path, opts) do
      {:ok, manifest.inputs |> Enum.map(& &1.name) |> Enum.sort()}
    end
  end

  @doc false
  # The files a program reads its inputs from in a facts directory, sorted.
  @spec input_files(Path.t(), keyword()) :: {:ok, [String.t()]} | {:error, term()}
  def input_files(rules_path, opts \\ []) do
    with {:ok, manifest} <- manifest(rules_path, opts) do
      {:ok, manifest.inputs |> Enum.map(& &1.file) |> Enum.sort()}
    end
  end

  # The toolchain, as `{:ok, toolchain}` or `{:error, {:flowlog_unavailable, reason}}`.
  @doc false
  @spec toolchain(keyword()) :: {:ok, Toolchain.t()} | {:error, term()}
  def toolchain(opts \\ []) do
    case Toolchain.ensure(opts) do
      {:ok, toolchain} -> {:ok, toolchain}
      {:error, {:build_failed, _, _, _} = reason} -> {:error, reason}
      {:error, reason} -> {:error, {:flowlog_unavailable, reason}}
    end
  end

  # The engine a program runs in: compiled for it (built, or installed from
  # a release's bundle), or the generic engine, the toolchain's tool run as
  # `serve` with the program (`args`), which plans the program as it starts
  # and needs no build.
  @typedoc false
  @type built :: %{
          toolchain: Toolchain.t(),
          digest: String.t(),
          manifest: Program.manifest(),
          kind: :compiled | :generic,
          executable: Path.t(),
          args: [String.t()]
        }

  # The engine a program runs in, as the `:engine` option chooses it, or
  # else `ARGUS_FLOWLOG_ENGINE`:
  #
  #   * `auto` (the default) — the program's compiled engine when it is
  #     installed or a release's bundle holds it, else the generic engine,
  #     which runs at once; a program the generic engine refuses is built.
  #     Either engine stops a solve once a relation holds more rows than
  #     its `.limitsize` at some round (`{:limitsize, relation, rows,
  #     limit}`), by one count that both share, and writes nothing for it
  #     (`Argus.FlowLog.Engine`, "A commit a limit stops");
  #   * `compiled` — the compiled engine, built when missing;
  #   * `generic` — the generic engine; a program it refuses is an error.
  #
  # Any other value raises `ArgumentError`, naming the variable. `opts`
  # also take `:progress` (`Argus.FlowLog.Program.engines/3`).
  @doc false
  @spec engine(Path.t(), keyword()) :: {:ok, built()} | {:error, term()}
  def engine(rules_path, opts \\ []) do
    path = Path.expand(rules_path)

    with {:ok, toolchain} <- toolchain(opts),
         {:ok, manifest} <- manifest(path, opts),
         digest = program_digest(path, Enum.map(manifest.inputs, & &1.name)),
         {:ok, kind, executable, args} <-
           runner(engine_mode(opts), toolchain, path, digest, manifest, opts) do
      {:ok,
       %{
         toolchain: toolchain,
         digest: digest,
         manifest: manifest,
         kind: kind,
         executable: executable,
         args: args
       }}
    end
  end

  defp engine_mode(opts) do
    case Keyword.fetch(opts, :engine) do
      {:ok, mode} when mode in [:auto, :compiled, :generic] ->
        mode

      {:ok, other} ->
        raise ArgumentError, "engine: takes :auto, :compiled or :generic, not #{inspect(other)}"

      :error ->
        env_engine_mode()
    end
  end

  defp env_engine_mode do
    case Argus.Env.get(:flowlog_engine) do
      value when value in [nil, "auto"] ->
        :auto

      "compiled" ->
        :compiled

      "generic" ->
        :generic

      other ->
        raise ArgumentError,
              "ARGUS_FLOWLOG_ENGINE is #{inspect(other)}; it takes auto (the default), " <>
                "compiled or generic"
    end
  end

  defp runner(:compiled, toolchain, path, digest, _manifest, opts),
    do: compiled(toolchain, path, digest, opts)

  defp runner(:generic, toolchain, path, digest, manifest, _opts) do
    if manifest.generic,
      do: generic(toolchain, path, digest),
      else: {:error, {:generic_refused, path, manifest.generic_refusal}}
  end

  defp runner(:auto, toolchain, path, digest, manifest, opts) do
    with :none <- installed(toolchain, path, digest, opts) do
      if manifest.generic,
        do: generic(toolchain, path, digest),
        else: compiled(toolchain, path, digest, opts)
    end
  end

  # A compiled engine already installed, or in a release's bundle.
  defp installed(toolchain, path, digest, opts) do
    case Program.installed(toolchain, digest, Program.profile(path)) do
      nil ->
        case Program.bundled(toolchain, path, digest, opts) do
          {:ok, exe} -> {:ok, :compiled, exe, []}
          :none -> :none
        end

      exe ->
        {:ok, :compiled, exe, []}
    end
  end

  defp compiled(toolchain, path, digest, opts) do
    with {:ok, exe} <- Program.engine(toolchain, path, digest, opts),
         do: {:ok, :compiled, exe, []}
  end

  # The generic engine keeps the program's plan beside where its compiled
  # engine would be, so a later start for the same digest plans nothing.
  defp generic(toolchain, path, digest) do
    cache = Path.join([Toolchain.engines(toolchain), digest, "generic.plan"])
    args = ["serve", "--program", path, "--digest", digest, "--plan-cache", cache]
    {:ok, :generic, Toolchain.tool(toolchain), args}
  end

  @doc false
  # argus's own programs: the shared stages' (`Argus.Staged.programs/0`:
  # each stage's program and the ones that run in its place past its
  # budget) and every built-in analysis's.
  @spec builtin_programs() :: [Path.t()]
  def builtin_programs do
    stages = for {_name, file} <- Argus.Staged.programs(), do: Argus.RuleTree.path(file)

    analyses =
      for mod <- Argus.Analysis.builtin_analysis_modules(),
          {:ok, path} = Argus.Analysis.Catalog.rules_path(mod.name()),
          do: path

    Enum.uniq(stages ++ analyses)
  end

  @doc false
  # Builds the toolchain and the engine of every program in `programs`
  # (default: `builtin_programs/0`) that is not built yet, in one build
  # that compiles them side by side (`Argus.FlowLog.Program.engines/3`):
  # what a first run on a machine would otherwise build one at a time as
  # its analyses ask. A program that fails to build leaves the others
  # built, and is the error returned.
  #
  # `opts` take `:progress` (`Argus.FlowLog.Program.engines/3`).
  @spec prebuild([Path.t()], keyword()) :: :ok | {:error, term()}
  def prebuild(programs \\ builtin_programs(), opts \\ []) do
    with {:ok, toolchain} <- toolchain(opts),
         {:ok, digests} <- digests(programs, opts) do
      Program.engines(toolchain, digests, opts)
    end
  end

  defp digests(programs, opts) do
    Enum.reduce_while(programs, {:ok, []}, fn path, {:ok, acc} ->
      path = Path.expand(path)

      case manifest(path, opts) do
        {:ok, manifest} ->
          digest = program_digest(path, Enum.map(manifest.inputs, & &1.name))
          {:cont, {:ok, acc ++ [{path, digest}]}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  @doc """
  Solves the program at `rules_path` over the facts in `facts_dir`, in an
  engine of its own, and returns every `.csv` output's rows by its file's
  name without the extension, each relation's rows in the order of the
  text the engine wrote (`decode_output/1`: a number orders by its
  digits there, whatever it is read back as). An output the program names `.facts` (a stage's,
  read by other programs as an input) is written to `:output_dir` only.

  Every input the program reads must have its file in `facts_dir`: a
  missing one is an `Argus.MissingRelationError`, never an empty
  relation.

  A row holds, for each column, what `Argus.FlowLog.Values` says
  ("How a column is spelled"): text, an integer for a number, a value.
  A program that holds union values (one with a sidecar) answers as it
  was written: each id read back as its value, the relations its
  lowering added left out. A program
  that holds values of a type with a `bound:` and builds none leaves
  the given ones to whoever gives them to count: the directory's are
  counted here before each solve (`Argus.FlowLog.Values.check_dir/2`).
  A solve a limit stops answers `{:refused, refusal}`
  (`Argus.FlowLog.Refusal`: `{:limitsize, ...}`, or `{:value_limit,
  ...}` for a type's), and writes nothing to `:output_dir`.

  ## Options

    * `:timeout` — milliseconds the solve may run (default five minutes);
    * `:output_dir` — a directory to write the outputs into as well, each
      under the file name the program gives it;
    * `:workers` — dataflow worker threads, a count or `:auto` (the
      default: by the size of the inputs, `workers/2`);
    * `:profile` — a file to write the solve's profile to, as JSON: what
      each arrangement holds (`"arrangements"`, each `"name"` and its
      `"updates"`) and how long each operator ran (`"operators"`, each
      `"name"` and its `"seconds"`), each named by the relation or rule
      expression it is of. The program runs in the generic engine, the
      one that measures.
  """
  @spec run(Path.t(), Path.t(), keyword()) :: Argus.FlowLog.Refusal.outcome(result())
  def run(facts_dir, rules_path, opts \\ []) do
    opts = if opts[:profile], do: Keyword.put(opts, :engine, :generic), else: opts

    # The sidecar is read once: what holds the directory to the
    # program's values before the solve reads the solve back after it,
    # by the same plan.
    with {:ok, built} <- engine(rules_path, opts),
         {:ok, inputs} <- facts_inputs(facts_dir, built.manifest),
         {:ok, plan} <- plan(rules_path),
         :ok <- facts_held(facts_dir, plan) do
      out = scratch_dir()
      bytes = inputs |> Map.values() |> Enum.map(&input_size/1) |> Enum.sum()
      opts = Keyword.put(opts, :workers, workers(Keyword.get(opts, :workers, :auto), bytes))

      try do
        with {:ok, engine} <- start_engine(built, opts) do
          try do
            timeout = Keyword.get(opts, :timeout, @default_timeout)

            with {:ok, _report} <- Engine.commit(engine, out, inputs, %{}, timeout),
                 {:ok, result} <- read_outputs(out, built.manifest),
                 {:ok, result} <- written(plan, built.manifest, result) do
              copy_outputs(out, built.manifest, Keyword.get(opts, :output_dir))
              {:ok, result}
            else
              {:refused, refusal} -> {:refused, stopped(plan, refusal)}
              {:error, _reason} = error -> error
            end
          after
            Engine.stop(engine)
          end
        end
      after
        File.rm_rf(out)
      end
    end
  end

  # The plan of a program with a sidecar (`Argus.FlowLog.Values`), or
  # `nil` for one that holds no union value.
  defp plan(rules_path) do
    case Values.read(rules_path) do
      {:ok, plan} -> {:ok, plan}
      :none -> {:ok, nil}
      {:error, _} = error -> error
    end
  end

  # A program that holds values is solved over a directory written in
  # this version's format, whose given values are within their types'
  # limits: asked here, before each solve
  # (`Argus.FlowLog.Values.check_dir/2`).
  defp facts_held(_facts_dir, nil), do: :ok
  defp facts_held(facts_dir, plan), do: Values.check_dir(plan, facts_dir)

  # An engine names the relation it stopped at, which in a program with
  # a sidecar may be one that counts a type's values.
  defp stopped(nil, refusal), do: refusal
  defp stopped(plan, refusal), do: Values.stopped(plan, refusal)

  # A program with a sidecar holds union values as ids
  # (`Argus.FlowLog.Values`): its rows are the written program's, each
  # id read back as its value, or the solve has no answer (a list past
  # its type's `max:`). One without holds no value, and its rows are
  # read by the types its text declares, by the same reader.
  defp written(nil, manifest, result), do: Values.decode(Values.plain(manifest), result)
  defp written(plan, _manifest, result), do: Values.decode(plan, result)

  @doc """
  Solves a Herbrand program once on FlowLog and answers as the program
  was written (`t:Herbrand.FlowLog.answer/0`): every output's rows,
  typed and sorted, with ids read back as values, or the limit or bound
  the solve reached, named as the program names it. It is the answer
  `Herbrand.Reference.solve/3` gives, from the engine. A solve a limit
  stops answers the limit, and nothing the engine wrote as it stopped
  is read (`Herbrand.FlowLog.answer/2`).

  This is the boundary between the two layers, and it answers as
  Herbrand does on purpose. argus's own routes (`run/3`,
  `Argus.analyze/3`, `Argus.FactsDir.run_rules/3`) answer `{:refused,
  refusal}` and rows as the host spells them, a function its ID
  (`Argus.Analysis`, "What a row holds"); `solve/3` answers Herbrand's
  `{:limit, _}` and `{:bound, _}` and Herbrand's values, a function
  `{:mfa, "Mod", "name", 1}`, and takes its inputs spelled so.

  `program` is a rule module (`Herbrand.Rules`), which is the program
  linked from it, a whole program (what `Herbrand.Link.link!/1` or
  `Herbrand.Link.trace!/1` gives), or one prepared already
  (`Herbrand.FlowLog.prepare/1`), which saves lowering it again for each
  solve. A rule module that does not link raises `Herbrand.Link.Error`. `inputs` is the inputs' rows by relation,
  typed as the reference engine takes them, or `{:facts, dir}` for a
  directory that already holds the file of every input the program
  reads (`mix argus.flowlog facts` writes one).

  ## Options

  Those of `run/3` (`:workers`, `:profile`), those of `engine/2`
  (`:engine`), and:

    * `:timeout` — milliseconds the solve may run (default five
      minutes, or `:infinity`): a call out of time is `{:error,
      :flowlog_timeout}`. Lowering the program and starting an engine
      are not cut short, and a call with no time left starts none.
    * `:relations` — which relations to answer
      (`t:Herbrand.Elaborated.relations/0`): `:outputs` (the default),
      `:all` for every relation an output depends on, or a list of
      names for the outputs and those, to read what a program derived
      on its way to an output while it is debugged. The relations
      asked for are outputs of the program the engine is given
      (`Herbrand.FlowLog.prepare/2`, "Relations asked for"), which is
      another program than the one written and so has another engine:
      under `engine: :auto` it runs in the generic engine, which
      plans a program as it starts and builds nothing (a program the
      generic engine refuses is built, as any is), and `engine:
      :compiled` builds an engine for it. A column
      an engine's file does not hold (a boolean, a record) is the
      engine's refusal, `{:error, {:flowlog_program, ...}}`, naming
      the relation: `Herbrand.solve/3` answers those. A program
      prepared already is asked where it is prepared, and raises
      `ArgumentError` with this option.

  Any other option raises `ArgumentError`, naming it and these: an
  option that was removed, or misspelled, is not taken for one that
  holds.

  No query of the graph solves this way: a query's program is a shipped
  one, already written and lowered. The work is in a module of its own
  (`Argus.FlowLog.Hosted`), reached from here by no call a query's code
  version follows.
  """
  @spec solve(
          module()
          | Herbrand.IR.Program.t()
          | Herbrand.Link.Linked.t()
          | Herbrand.Elaborated.t()
          | Herbrand.FlowLog.Prepared.t(),
          Herbrand.Reference.rows() | {:facts, Path.t()},
          keyword()
        ) :: Herbrand.FlowLog.answer()
  def solve(program, inputs, opts \\ []) do
    known!(opts, [:engine, :profile, :progress, :relations, :timeout, :workers], "solve/3")

    # A query of the graph is versioned by the code this module reaches
    # (`Roux.Code` reads each module's remote calls), and this module is
    # in every solve's version. Herbrand's lowering must not be: its
    # edits, and its move to a package of its own, would re-key every
    # solve, and its diagnostics' protocols set a VM that consolidated
    # them apart from one that did not. A module named at run time is no
    # remote call.
    hosted = Module.concat(__MODULE__, "Hosted")
    hosted.solve(program, inputs, opts)
  end

  # Writes a Herbrand program where the query graph reads a program of a
  # caller's own: its FlowLog text at `path`, and, when it holds union
  # values or lists, its sidecar beside it (`Argus.FlowLog.Values`), by
  # which the graph reads a solve's ids back as values. `{:dl, path}` then names
  # the program to the graph (`t:Argus.Analysis.Catalog.program/0`); a caller
  # names its rule module, and `Argus.Analysis.Catalog.written/3` writes it.
  #
  # The program is a rule module (`Herbrand.Rules`: the program linked
  # from it), a whole one (`Herbrand.Link.link!/1`, or `trace!/1`), or one
  # already prepared (`Herbrand.FlowLog.prepare/1`). A
  # program the checker refuses is `{:error, {:unchecked, diagnostics}}`
  # (its errors), and one the lowering refuses is
  # `{:error, {:unlowered, message}}`.
  #
  # `:inputs` is rows for inputs of the program's own, by relation, each
  # column spelled as a row argus answers holds it
  # (`t:Argus.Analysis.inputs/0`): they are written into the program as
  # facts (`Herbrand.Program.given/2`), and it reads no file for those
  # relations. A program not yet prepared takes it, and it raises
  # `ArgumentError` for a row that is none of its relation's. Any other
  # option raises `ArgumentError`, naming it.
  @doc false
  @spec write(
          module()
          | Herbrand.IR.Program.t()
          | Herbrand.Link.Linked.t()
          | Herbrand.Elaborated.t()
          | Herbrand.FlowLog.Prepared.t(),
          Path.t(),
          keyword()
        ) :: {:ok, Path.t()} | {:error, term()}
  def write(program, path, opts \\ []) do
    known!(opts, [:inputs], "write/3")

    # Named at run time, as in `solve/3`.
    hosted = Module.concat(__MODULE__, "Hosted")
    hosted.write(program, path, opts)
  end

  # What the program `write/3` writes from a rule module depends on,
  # besides the rows given it: the digest of every rule module it reaches
  # through its includes (`Herbrand.Link.digests/1`), and of the code
  # that links and lowers it (Herbrand's, and `Argus.FlowLog.Hosted`'s),
  # kept with `:store` (a `Roux.Blob`) as a query's code version is. Two
  # calls that answer the same would write the same text for the same
  # rows, so a caller that kept the first need not lower again.
  #
  # `:error` when it cannot be told without linking: a module that
  # reaches one that is no rule module, or code with no object file to
  # read (a rule module compiled in memory still has its digest). Any
  # option but `:store` raises `ArgumentError`, naming it.
  @doc false
  @spec identity(module(), keyword()) :: {:ok, term()} | :error
  def identity(module, opts \\ []) when is_atom(module) do
    known!(opts, [:store], "identity/2")

    # Named at run time, as in `solve/3`.
    hosted = Module.concat(__MODULE__, "Hosted")
    hosted.identity(module, opts)
  end

  # The relations a rule module, or one it includes, names in an
  # `input`, read as compiled with nothing linked, or `:error` for a
  # module that is no rule module: what a configuration checks the names
  # of a package's rows against.
  @doc false
  @spec declared_inputs(module()) :: {:ok, [atom()]} | :error
  def declared_inputs(module) when is_atom(module) do
    # Named at run time, as in `solve/3`.
    hosted = Module.concat(__MODULE__, "Hosted")
    hosted.declared_inputs(module)
  end

  # An option a function does not know is refused where it is given: one
  # read by nobody changes nothing, and a caller that passes it (an
  # option since removed, a misspelling) goes on believing it does.
  defp known!(opts, known, function) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError,
            "Argus.FlowLog.#{function} takes its options as a keyword list, not " <>
              inspect(opts)
    end

    case Enum.uniq(Keyword.keys(opts)) -- known do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "Argus.FlowLog.#{function} takes no option " <>
                Enum.map_join(unknown, ", ", &"`#{inspect(&1)}`") <>
                ": its options are " <> Enum.map_join(known, ", ", &"`#{inspect(&1)}`")
    end
  end

  # Starts `built`'s engine (`engine/2`), linked to the caller, as `run/3`
  # starts it: with `:workers` threads (default `default_workers/0`),
  # logging to the toolchain's log for the program, and profiled into the
  # `:profile` file when one is named (a generic engine only).
  @doc false
  @spec start_engine(built(), keyword()) :: {:ok, Engine.t()} | {:error, term()}
  def start_engine(built, opts \\ []) do
    profile = if path = opts[:profile], do: ["--profile", Path.expand(path)], else: []

    Engine.start_link(
      executable: built.executable,
      args: built.args ++ profile,
      digest: built.digest,
      workers: Keyword.get(opts, :workers, default_workers()),
      log: Toolchain.run_log(built.toolchain, built.digest)
    )
  catch
    :exit, reason -> {:error, reason}
  end

  defp facts_inputs(facts_dir, manifest) do
    Enum.reduce_while(manifest.inputs, {:ok, %{}}, fn %{name: name, file: file}, {:ok, acc} ->
      path = Path.join(facts_dir, file)

      if File.regular?(path, [:raw]) do
        {:cont, {:ok, Map.put(acc, name, path)}}
      else
        {:halt,
         {:error, %Argus.MissingRelationError{relation: name, path: path, reason: :enoent}}}
      end
    end)
  end

  defp input_size(path) do
    case Argus.RawFile.stat(path) do
      {:ok, %File.Stat{size: size}} -> size
      {:error, reason} -> raise File.Error, reason: reason, action: "read file stats", path: path
    end
  end

  # The outputs a caller reads back: every `.csv` one. A program names an
  # output `.facts` to hand it to another program as an input (a stage's
  # call graph), and those stay files.
  defp read_outputs(dir, manifest) do
    manifest.outputs
    |> Enum.filter(&(Path.extname(&1.file) == ".csv"))
    |> Enum.reduce_while({:ok, %{}}, fn %{name: name, file: file}, {:ok, acc} ->
      path = Path.join(dir, file)

      case Argus.RawFile.read(path) do
        {:ok, content} ->
          {:cont, {:ok, Map.put(acc, Path.rootname(file), decode_output(content))}}

        {:error, reason} ->
          {:halt,
           {:error, %Argus.MissingRelationError{relation: name, path: path, reason: reason}}}
      end
    end)
  end

  defp copy_outputs(_dir, _manifest, nil), do: :ok

  defp copy_outputs(dir, manifest, output_dir) do
    for %{file: file} <- manifest.outputs do
      File.cp!(Path.join(dir, file), Path.join(output_dir, file))
    end

    :ok
  end

  defp scratch_dir, do: Argus.Store.scratch!("flowlog")

  @doc """
  The rows of one output file an engine wrote, sorted. An engine writes
  them sorted by their bytes already; decoding (`Argus.Tsv`) unescapes
  each field, and the sort is Elixir's, the order every caller reads.
  """
  @spec decode_output(binary()) :: [[String.t()]]
  def decode_output(content), do: content |> Argus.Tsv.decode() |> Enum.sort()
end
