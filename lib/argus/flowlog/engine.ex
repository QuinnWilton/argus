defmodule Argus.FlowLog.Engine do
  @moduledoc """
  One running engine: a FlowLog program's dataflow in an OS process of
  its own, owned by this process through a port.

  The port is opened without stdio (`:nouse_stdio`): requests go out on
  the engine's descriptor 3 and replies come back on 4, as 4-byte
  length-prefixed JSON objects, so nothing the engine's runtime prints
  can be read as a reply. The engine logs to a file in the toolchain's
  `logs/` directory, which an error report names.

  The engine ends when the port closes: when this process stops, when it
  is killed (a commit that outlived its timeout), and when the VM exits
  by any means, a SIGKILL included. A reader thread in the engine watches
  the request descriptor, so even a commit still computing is abandoned.

  `start_link/1` checks the engine before handing it out: it must speak
  the protocol argus speaks and must have been built from the program
  digest argus asked for (`hello`). A stale engine, or one built from
  other sources, is refused.

  An engine holds every input relation's rows as of its last commit, in
  its dataflow; of the files they came from it keeps only a digest.
  `commit/6` names the inputs that changed, each by a file of all its
  rows (`Argus.Tsv`) and, for an input the engine holds, the file it was
  last committed from: the engine checks that file against its digest
  (a stale one fails the commit as `"stale_previous"`), diffs the two,
  applies the difference as one epoch, and writes each output whose rows
  changed into the commit's output directory. This process remembers
  what each input was last committed as (`snapshot/1`), so a caller sends
  only the relations whose identity moved, and the file each was last
  committed from, which it names for a caller that names none.

  ## A commit a limit stops

  A relation that outgrows its `.limitsize` stops the commit, and the
  commit still ends: the engine cuts every loop at a round, derives the
  rest of the program once from what the loops held, and writes it.
  `commit/6` answers `{:stopped, stop}` (`t:stop/0`): the relation, and
  each output's *standing*, which is all a reader may take the output's
  file for.

    * `:whole` — the output's rows, all of them;
    * `:prefix` — rows of the output and no others; some may be missing;
    * `:bound` — a lattice output: each row's value is one the rules
      derived for its key, where the fixpoint holds that or a better one;
    * `:withheld` — the output's rules negate or aggregate a relation cut
      short. The engine wrote no file for it, and removed an earlier
      commit's.

  Nothing follows from a row's absence, a file's size or its being
  empty in an output that is not `:whole`. The engine takes no commit
  afterwards. The contract is the fork's (`docs/design/limitsize.md`
  there).

  ## Telemetry

    * `[:argus, :flowlog, :engine, :start]` — an engine started and
      answered `hello`: `%{duration: native_time}`, `%{digest: digest}`;
    * `[:argus, :flowlog, :engine, :commit]` — a commit the engine
      answered: `%{duration: native_time}`, `%{digest: digest, inputs:
      count, written: count}` (the inputs it was told of, the outputs it
      wrote).
  """

  use GenServer

  @protocol 2

  @typedoc "An engine process."
  @type t :: pid()

  @typedoc "What a commit reports."
  @type commit_result :: %{
          epoch: non_neg_integer(),
          written: [String.t()],
          sizes: %{String.t() => non_neg_integer()},
          inputs: %{String.t() => map()},
          micros: map()
        }

  @typedoc "What an output's file holds after a commit a limit stopped (see the moduledoc)."
  @type standing :: :whole | :prefix | :bound | :withheld

  @typedoc """
  A commit a relation's `.limitsize` stopped: the relation, the rows it
  held in the round the engine stopped at, its limit, the output files
  written, their rows, and every output's standing by its file.
  """
  @type stop :: %{
          relation: String.t(),
          rows: non_neg_integer(),
          limit: non_neg_integer(),
          written: [String.t()],
          sizes: %{String.t() => non_neg_integer()},
          standing: %{String.t() => standing()}
        }

  # ── Client ───────────────────────────────────────────────────────────

  @doc """
  Starts an engine and checks it. Options:

    * `:executable` (required) — the engine binary;
    * `:args` — what it is run with before the host's own flags: the
      generic engine's `serve` and its program (default none);
    * `:digest` (required) — the program digest it must report;
    * `:workers` — dataflow worker threads (default 1);
    * `:log` — the file the engine logs to.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @typedoc """
  An input a commit replaces: the file of all its rows, or that file and
  the one the input was last committed from, when that one may have
  moved since (a scratch file, gone); a bare file is diffed against the
  last one this process committed it from.
  """
  @type input :: Path.t() | {Path.t(), previous :: Path.t()}

  @doc """
  Commits `inputs` (`%{relation => input}`), writing changed outputs into
  `out_dir`; `identities` (`%{relation => term}`) are what this process
  remembers the inputs as afterwards. A commit that does not finish
  within `timeout` kills the engine and is `{:error, :flowlog_timeout}`.
  A commit a limit stops is `{:stopped, stop}`, with what it wrote in
  `out_dir` (see the moduledoc); the engine answers no commit after it.
  """
  @spec commit(
          t(),
          Path.t(),
          %{String.t() => input()},
          %{String.t() => term()},
          timeout(),
          keyword()
        ) ::
          {:ok, commit_result()} | {:stopped, stop()} | {:error, term()}
  def commit(engine, out_dir, inputs, identities, timeout, opts \\ []) do
    GenServer.call(
      engine,
      {:commit, out_dir, inputs, identities, Keyword.get(opts, :rewrite, false)},
      call_timeout(timeout)
    )
  catch
    :exit, {:timeout, _} ->
      stop(engine)
      {:error, :flowlog_timeout}

    :exit, {reason, _} ->
      {:error, {:flowlog_engine_down, reason}}
  end

  defp call_timeout(:infinity), do: :infinity
  defp call_timeout(timeout), do: timeout

  @doc """
  The limit a stopped commit names, as the error of a solve that has no
  answer for it: `{:limitsize, relation, rows, limit}`.
  """
  @spec limit(stop()) :: {:limitsize, String.t(), non_neg_integer(), non_neg_integer()}
  def limit(%{relation: relation, rows: rows, limit: limit}),
    do: {:limitsize, relation, rows, limit}

  @doc """
  What each input was last committed as (`%{relation => identity}`) and
  the outputs as last recorded (`put_outputs/2`), or an error when the
  engine is down.
  """
  @spec snapshot(t()) ::
          {:ok, {%{String.t() => term()}, %{String.t() => term()}}} | {:error, term()}
  def snapshot(engine) do
    GenServer.call(engine, :snapshot, :infinity)
  catch
    :exit, {reason, _} -> {:error, {:flowlog_engine_down, reason}}
  end

  @doc "Records `outputs` as the engine's current outputs."
  @spec put_outputs(t(), %{String.t() => term()}) :: :ok
  def put_outputs(engine, outputs), do: GenServer.call(engine, {:put_outputs, outputs}, :infinity)

  @typedoc """
  The physical memory an engine holds now and has held at most, in bytes:
  on macOS its footprint (what `vmmap` and Activity Monitor report),
  elsewhere its resident set.
  """
  @type usage :: %{bytes: non_neg_integer(), peak_bytes: non_neg_integer()}

  @doc """
  The memory the engine holds (`t:usage/0`), or an error when the engine
  is down or its platform reports none. An engine that does not answer
  within 30 seconds stops: its late answer would be read as the reply
  to the next request.
  """
  @spec usage(t()) :: {:ok, usage()} | {:error, term()}
  def usage(engine) do
    GenServer.call(engine, :usage, :infinity)
  catch
    :exit, {reason, _} -> {:error, {:flowlog_engine_down, reason}}
  end

  @doc "The engine's OS process id, for diagnostics."
  @spec os_pid(t()) :: non_neg_integer() | nil
  def os_pid(engine), do: GenServer.call(engine, :os_pid, :infinity)

  @doc """
  Stops the engine (and its OS process, as its port closes). Unlinks it
  first: the caller that started it outlives it.
  """
  @spec stop(t()) :: :ok
  def stop(engine) do
    Process.unlink(engine)
    Process.exit(engine, :kill)
    :ok
  end

  # ── Server ───────────────────────────────────────────────────────────

  @impl GenServer
  def init(opts) do
    # The port's death arrives as a message: an engine that exits before
    # it reads a request kills its port as the request is written
    # (`:epipe`), which would otherwise take this process with it and lose
    # what the engine logged.
    Process.flag(:trap_exit, true)
    started = System.monotonic_time()
    executable = Keyword.fetch!(opts, :executable)
    digest = Keyword.fetch!(opts, :digest)
    workers = Keyword.get(opts, :workers, 1)

    args =
      Keyword.get(opts, :args, []) ++
        ["--workers", Integer.to_string(workers)] ++
        case Keyword.get(opts, :log) do
          nil -> []
          log -> ["--log", log]
        end

    port =
      Port.open({:spawn_executable, executable}, [
        :binary,
        :nouse_stdio,
        :exit_status,
        {:packet, 4},
        args: args
      ])

    state = %{
      port: port,
      log: Keyword.get(opts, :log),
      digest: digest,
      held: %{},
      files: %{},
      outputs: %{}
    }

    case request(state, %{op: "hello"}, 30_000) do
      {:ok, %{"protocol" => @protocol, "digest" => ^digest}} ->
        :telemetry.execute(
          [:argus, :flowlog, :engine, :start],
          %{duration: System.monotonic_time() - started},
          %{digest: digest}
        )

        {:ok, state}

      {:ok, %{"protocol" => @protocol, "digest" => other}} ->
        Port.close(port)
        {:stop, {:flowlog_stale_engine, executable, digest, other}}

      {:ok, %{"protocol" => other}} ->
        Port.close(port)
        {:stop, {:flowlog_protocol, executable, @protocol, other}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl GenServer
  def handle_call({:commit, out_dir, inputs, identities, rewrite}, _from, state) do
    files = Map.new(inputs, fn {name, input} -> {name, file(input)} end)

    wire =
      Map.new(inputs, fn {name, input} -> {name, wire(input, Map.get(state.files, name))} end)

    request = %{op: "commit", out: out_dir, inputs: wire, rewrite: rewrite}
    started = System.monotonic_time()

    case request(state, request, :infinity) do
      {:ok, reply} ->
        :telemetry.execute(
          [:argus, :flowlog, :engine, :commit],
          %{duration: System.monotonic_time() - started},
          %{digest: state.digest, inputs: map_size(inputs), written: length(reply["written"])}
        )

        result = %{
          epoch: reply["epoch"],
          written: reply["written"],
          sizes: reply["sizes"],
          inputs: reply["inputs"],
          micros: reply["micros"]
        }

        {:reply, {:ok, result},
         %{
           state
           | held: Map.merge(state.held, identities),
             files: Map.merge(state.files, files)
         }}

      # The engine holds one round of each loop it cut, and nothing of
      # what was committed: what this process remembers of it is as it
      # was, and the engine refuses whatever it is asked next.
      {:stopped, stop} ->
        {:reply, {:stopped, stop}, state}

      {:error, {:flowlog_engine_exit, _, _} = reason} ->
        {:stop, :normal, {:error, reason}, state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:snapshot, _from, state),
    do: {:reply, {:ok, {state.held, state.outputs}}, state}

  def handle_call({:put_outputs, outputs}, _from, state),
    do: {:reply, :ok, %{state | outputs: outputs}}

  def handle_call(:usage, _from, state) do
    case request(state, %{op: "usage"}, 30_000) do
      {:ok, %{"bytes" => bytes, "peak_bytes" => peak}} ->
        {:reply, {:ok, %{bytes: bytes, peak_bytes: peak}}, state}

      # The reply is still to come, and the next request would read it as
      # its own: an engine out of step with its requests stops.
      {:error, :flowlog_timeout} = error ->
        {:stop, :normal, error, state}

      {:error, {:flowlog_engine_exit, _, _} = reason} ->
        {:stop, :normal, {:error, reason}, state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:os_pid, _from, state) do
    os_pid =
      case Port.info(state.port, :os_pid) do
        {:os_pid, pid} -> pid
        nil -> nil
      end

    {:reply, os_pid, state}
  end

  @impl GenServer
  def handle_info({port, {:exit_status, status}}, %{port: port} = state) do
    {:stop, {:flowlog_engine_exit, status, log_tail(state.log)}, state}
  end

  def handle_info({:EXIT, port, reason}, %{port: port} = state) do
    {:stop, {:flowlog_engine_exit, reason, log_tail(state.log)}, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp file({path, _previous}), do: path
  defp file(path), do: path

  # An input as the engine reads it: a file, with the one it was last
  # committed from when the engine holds it.
  defp wire({path, previous}, _last), do: %{path: path, previous: previous}
  defp wire(path, nil), do: path
  defp wire(path, last), do: %{path: path, previous: last}

  # One request and its reply. The engine answers requests in order, one
  # at a time, and only this process talks to it.
  defp request(%{port: port} = state, request, timeout) do
    # A port already closed raises; its exit is in the mailbox, read below.
    try do
      Port.command(port, :json.encode(request))
    rescue
      ArgumentError -> :ok
    end

    receive do
      {^port, {:data, data}} ->
        case :json.decode(data) do
          %{"ok" => true} = reply ->
            {:ok, reply}

          %{
            "ok" => false,
            "kind" => "limitsize",
            "detail" => %{"relation" => relation, "rows" => rows, "limit" => limit},
            "stopped" => %{"written" => written, "sizes" => sizes, "standing" => standing}
          } ->
            {:stopped,
             %{
               relation: relation,
               rows: rows,
               limit: limit,
               written: written,
               sizes: sizes,
               standing: Map.new(standing, fn {file, word} -> {file, standing(word)} end)
             }}

          # A commit refused after an earlier stop: nothing was written.
          %{
            "ok" => false,
            "kind" => "limitsize",
            "detail" => %{"relation" => relation, "rows" => rows, "limit" => limit}
          } ->
            {:error, {:limitsize, relation, rows, limit}}

          %{"ok" => false, "kind" => kind, "message" => message} ->
            {:error, {:flowlog_error, kind, message}}
        end

      {^port, {:exit_status, status}} ->
        {:error, {:flowlog_engine_exit, status, log_tail(state.log)}}

      {:EXIT, ^port, reason} ->
        {:error, {:flowlog_engine_exit, reason, log_tail(state.log)}}
    after
      timeout -> {:error, :flowlog_timeout}
    end
  end

  defp standing("whole"), do: :whole
  defp standing("prefix"), do: :prefix
  defp standing("bound"), do: :bound
  defp standing("withheld"), do: :withheld

  defp log_tail(nil), do: ""

  defp log_tail(log) do
    case File.read(log) do
      {:ok, text} -> text |> String.split("\n") |> Enum.take(-20) |> Enum.join("\n")
      {:error, _} -> ""
    end
  end
end
