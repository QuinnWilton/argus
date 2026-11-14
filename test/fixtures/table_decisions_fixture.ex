defmodule Argus.Test.Fixtures.TableDecisions do
  @moduledoc """
  One small module for each decision about the tables of calls: code
  that the decision changes the reading of, and beside it code whose
  reading it must leave alone.
  """

  defmodule Reraises do
    @moduledoc """
    A handler that raises again what it caught: with `error/3`, which
    the table counts as it counts `error/1`; and a handler that answers
    instead, which is a catch.

    Raising again is raising what was caught: the same class and the
    caught value. A handler that raises something else has taken what
    it caught and failed in its own way, so each handler of the first
    kind stands beside one of the second.
    """

    @doc "Raises the reason again, with the arguments."
    @spec with_arguments(String.t()) :: integer()
    def with_arguments(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error(reason, [text], [])
    end

    @doc "Raises the reason again."
    @spec plain(String.t()) :: integer()
    def plain(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error(reason)
    end

    @doc "Answers a default: the error is caught here."
    @spec swallowed(String.t()) :: integer()
    def swallowed(text) do
      String.to_integer(text)
    catch
      :error, _reason -> 0
    end

    @doc "Raises the exception it rescued."
    @spec rescued_again(String.t()) :: integer()
    def rescued_again(text) do
      String.to_integer(text)
    rescue
      error -> raise error
    end

    @doc "Raises the exception it rescued, with the stacktrace it had."
    @spec with_stacktrace(String.t()) :: integer()
    def with_stacktrace(text) do
      String.to_integer(text)
    rescue
      error -> reraise error, __STACKTRACE__
    end

    @doc "Exits again with the reason an exit carried."
    @spec unwrapped(pid()) :: term()
    def unwrapped(server) do
      GenServer.call(server, :read)
    catch
      :exit, {reason, _call} -> exit(reason)
    end

    @doc "Raises what the rescued ErlangError was made of: the reason it caught."
    @spec original(String.t()) :: integer()
    def original(text) do
      String.to_integer(text)
    rescue
      error in ErlangError -> reraise error.original, __STACKTRACE__
    end

    @doc "Takes the exit and raises an error of its own, built from it."
    @spec converted(pid()) :: term()
    def converted(server) do
      GenServer.call(server, :read)
    catch
      :exit, reason -> raise ArgumentError, "the server is gone: #{inspect(reason)}"
    end

    @doc "Takes the exit and raises its reason as an error: another class."
    @spec as_error(pid()) :: term()
    def as_error(server) do
      GenServer.call(server, :read)
    catch
      :exit, reason -> :erlang.error(reason)
    end

    @doc "Takes the error and raises another, with the first inside it."
    @spec wrapped(String.t()) :: integer()
    def wrapped(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error({:not_a_number, reason}, [text], [])
    end

    @doc "Rescues and raises a clearer exception with the stacktrace it had."
    @spec clearer(String.t()) :: integer()
    def clearer(text) do
      String.to_integer(text)
    rescue
      _error -> reraise ArgumentError, [message: "not a number: " <> text], __STACKTRACE__
    end

    @doc "Raises a clearer exception where it can say more, the rescued one where not."
    @spec clearer_or_again(String.t(), boolean()) :: integer()
    def clearer_or_again(text, known?) do
      String.to_integer(text)
    rescue
      error ->
        if known?,
          do: raise("not a number: " <> text),
          else: reraise(error, __STACKTRACE__)
    end
  end

  defmodule RaisesWithArguments do
    @moduledoc """
    A GenServer whose handlers end, on one path, in a raise that takes
    its arguments: `error/3` and `nif_error/2`, which raise as
    `error/1` and `nif_error/1` do. A path that ends so hands the
    behaviour no state.
    """

    use GenServer

    @impl true
    def init(_opts), do: {:ok, %{mode: :off, count: 0}}

    @impl true
    def handle_call({:switch, mode}, _from, state) when mode in [:on, :off] do
      {:reply, :ok, %{state | mode: mode}}
    end

    def handle_call(request, _from, state) do
      unsupported(request, state)
    end

    @impl true
    def handle_cast(:tick, state), do: {:noreply, %{state | count: state.count + 1}}
    def handle_cast(request, _state), do: :erlang.nif_error(:not_loaded, [request])

    @impl true
    def handle_info(:reset, state), do: {:noreply, %{state | count: 0}}
    def handle_info(message, _state), do: :erlang.error(:unexpected, [message])

    defp unsupported(request, state), do: :erlang.error(:unsupported, [request, state], [])
  end

  defmodule StubState do
    @moduledoc """
    A gen_statem whose state function ends, for an event it does not
    take, in the stub a NIF's body calls.
    """

    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_opts), do: {:ok, :idle, %{}}

    @doc false
    def idle(:cast, :go, data), do: {:next_state, :busy, data}
    def idle(_type, _event, _data), do: :erlang.nif_error(:not_loaded)

    @doc false
    def busy(:cast, :stop, data), do: {:next_state, :idle, data}
    def busy(_type, _event, _data), do: :erlang.error(:busy)
  end

  defmodule SendsExitSignal do
    @moduledoc """
    A server that sends another process an exit signal with `exit/2`,
    which returns: the path through it goes on, where a path through
    `exit/1` ends.
    """

    use GenServer

    @impl true
    def init(worker), do: {:ok, %{worker: worker, stopped: false}}

    @impl true
    def handle_cast(:stop_worker, state) do
      Process.exit(state.worker, :shutdown)
      {:noreply, %{state | stopped: true}}
    end

    def handle_cast(:give_up, _state), do: exit(:gave_up)

    @impl true
    def handle_info({:replace, worker}, state) do
      if state.stopped, do: signal(worker), else: note(worker)
      {:noreply, %{state | worker: worker}}
    end

    @doc "Sends the signal: its answer is `true`."
    @spec signal(pid()) :: true
    def signal(pid), do: :erlang.exit(pid, :kill)

    @doc "Ends the calling process."
    @spec leave(term()) :: no_return()
    def leave(reason), do: exit(reason)

    @doc "Kills the process registered under `name`: the signal is sent whenever the lookup answers."
    @spec stop(atom()) :: true
    def stop(name) do
      {:ok, pid} = lookup(name)
      :erlang.exit(pid, :kill)
    end

    @doc "Ends the calling process with the pid registered under `name`."
    @spec leave_for(atom()) :: no_return()
    def leave_for(name) do
      {:ok, pid} = lookup(name)
      exit({:left_for, pid})
    end

    defp lookup(name) do
      case Process.whereis(name) do
        nil -> :error
        pid -> {:ok, pid}
      end
    end

    defp note(worker), do: send(self(), {:noted, worker})
  end

  defmodule DecodesWithAshHelper do
    @moduledoc """
    Decodes the external term format through Ash's copy of the
    non-executable decoder, which refuses what would run, beside the
    plain decoder, which refuses nothing.
    """

    @compile {:no_warn_undefined, [Ash.Helpers]}

    @doc "Decodes with the wrapper: a decoder, and a validated one."
    @spec wrapped(binary()) :: term()
    def wrapped(bytes), do: Ash.Helpers.non_executable_binary_to_term(bytes, [:safe])

    @doc "Decodes with nothing refused."
    @spec raw(binary()) :: term()
    def raw(bytes), do: :erlang.binary_to_term(bytes)
  end

  defmodule MonitorsWithOptions do
    @moduledoc """
    A server that monitors every subscriber with options and keeps
    nothing, beside one that keeps the ref it is handed: a monitor
    taken with options is a monitor. What the options say is read
    where they are a literal list (an alias, a tag), and is unknown
    where the caller sends them.
    """

    use GenServer

    @impl true
    def init(_opts), do: {:ok, %{refs: %{}}}

    @impl true
    def handle_call({:subscribe, pid}, _from, state) do
      Process.monitor(pid, alias: :demonitor)
      {:reply, :ok, state}
    end

    def handle_call({:watch, pid}, _from, state) do
      ref = :erlang.monitor(:process, pid, [{:tag, :watched}])
      {:reply, :ok, %{state | refs: Map.put(state.refs, ref, pid)}}
    end

    def handle_call({:follow, pid, options}, _from, state) do
      ref = Process.monitor(pid, options)
      {:reply, :ok, %{state | refs: Map.put(state.refs, ref, pid)}}
    end

    @impl true
    def handle_info({:watched, ref, :process, _pid, _reason}, state),
      do: {:noreply, %{state | refs: Map.delete(state.refs, ref)}}

    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}
  end

  defmodule FollowsErpcResults do
    @moduledoc """
    Calls another node every way `rpc` and `erpc` offer: how the caller
    treats the result is followed for each, as it is for `rpc:call/4`.
    """

    @doc "Tests the answer of an `erpc` call that takes a fun as a boolean."
    @spec ready?(node()) :: :yes | :no
    def ready?(node) do
      if :erpc.call(node, fn -> Process.whereis(:ready) end), do: :yes, else: :no
    end

    @doc "Hands back what every node answered."
    @spec names([node()]) :: [term()]
    def names(nodes), do: :erpc.multicall(nodes, :erlang, :node, [], 5_000)

    @doc "Collects an answer asked for earlier."
    @spec collect(term()) :: term()
    def collect(key) do
      case :rpc.nb_yield(key, 100) do
        {:value, value} -> value
        :timeout -> nil
      end
    end

    @doc "The call that was followed before: its answer is tested as a boolean."
    @spec alive?(node()) :: :yes | :no
    def alive?(node) do
      if :rpc.call(node, :erlang, :is_alive, []), do: :yes, else: :no
    end
  end

  defmodule GuardsMoreCalls do
    @moduledoc """
    Guards a call into another process with a `try`, for each kind of
    call that can fail with the other side's state: an Agent's, a
    GenStage's, an rpc's, beside a GenServer's.
    """

    @compile {:no_warn_undefined, [GenStage]}

    @doc "Reads an Agent's state, or a default when the Agent is gone."
    @spec peek(Agent.agent()) :: term()
    def peek(agent) do
      Agent.get(agent, & &1)
    catch
      :exit, _reason -> nil
    end

    @doc "Asks a stage, or answers a default when the stage is gone."
    @spec ask(GenServer.server()) :: term()
    def ask(stage) do
      GenStage.call(stage, :ask)
    catch
      :exit, _reason -> nil
    end

    @doc "Calls another node and blocks its rpc server, or answers a default."
    @spec block(node()) :: term()
    def block(node) do
      :rpc.block_call(node, :erlang, :node, [])
    catch
      :exit, _reason -> nil
    end

    @doc "Calls a server, or answers a default when the server is gone."
    @spec call(GenServer.server()) :: term()
    def call(server) do
      GenServer.call(server, :ask)
    catch
      :exit, _reason -> nil
    end
  end

  defmodule StageReply do
    @moduledoc """
    A stage whose `handle_call/3` replies a pid it holds, and a client
    that signals what a `GenStage.call/2` answered: the reply is
    followed to the call's result, as a `GenServer.call/2`'s is.
    """

    @compile {:no_warn_undefined, [GenStage]}

    @doc false
    def init(worker), do: {:producer, %{worker: worker}}

    @doc false
    def handle_call(:worker, _from, state), do: {:reply, state.worker, [], state}

    @doc false
    def handle_demand(_demand, state), do: {:noreply, [], state}

    @doc "Stops the worker the stage answers with."
    @spec stop_worker(GenServer.server()) :: true
    def stop_worker(stage) do
      worker = GenStage.call(stage, :worker)
      Process.exit(worker, :shutdown)
    end
  end

  defmodule ServerReply do
    @moduledoc "The same shape through a GenServer, whose reply was followed before."

    use GenServer

    @impl true
    def init(worker), do: {:ok, %{worker: worker}}

    @impl true
    def handle_call(:worker, _from, state), do: {:reply, state.worker, state}

    @doc "Stops the worker the server answers with."
    @spec stop_worker(GenServer.server()) :: true
    def stop_worker(server) do
      worker = GenServer.call(server, :worker)
      Process.exit(worker, :shutdown)
    end
  end

  defmodule UsesLookedUpStage do
    @moduledoc """
    Looks a name up and uses the answer unchecked, in a call and a
    cast to a stage beside a call to a server: on an unregistered name
    a call exits and a cast drops its message, whichever behaviour's.
    """

    @compile {:no_warn_undefined, [GenStage]}

    @doc "Asks the stage registered under `name`."
    @spec ask(atom()) :: term()
    def ask(name), do: GenStage.call(Process.whereis(name), :ask)

    @doc "Tells the stage registered under `name`."
    @spec tell(atom()) :: :ok
    def tell(name), do: GenStage.cast(Process.whereis(name), :go)

    @doc "Asks the server registered under `name`."
    @spec call(atom()) :: term()
    def call(name), do: GenServer.call(Process.whereis(name), :ask)
  end

  defmodule AsksWithIn do
    @moduledoc """
    Monitors a watcher only where the list `watched` lacks it, asked
    with `in`: `Enum.member?/2` up to Elixir 1.19, `Enum.__in__/2` from
    1.20. The next watch of the same pid finds it in `watched`.
    """

    use GenServer

    @impl true
    def init(_opts), do: {:ok, %{watched: [], refs: %{}}}

    @impl true
    def handle_call({:watch, pid}, _from, state) do
      state =
        if pid in state.watched do
          state
        else
          ref = Process.monitor(pid)
          %{state | watched: [pid | state.watched], refs: Map.put(state.refs, ref, pid)}
        end

      {:reply, :ok, state}
    end
  end

  defmodule RunsOtherShells do
    @moduledoc """
    Runs a script its caller hands it with `mksh -c`, a POSIX shell,
    beside a program that runs only itself with its caller's argument.
    """

    @doc "Runs the script: the shell runs what its argument says."
    @spec run(String.t()) :: {Collectable.t(), non_neg_integer()}
    def run(script), do: System.cmd("mksh", ["-c", script])

    @doc "Shows a path's status: `git` runs itself, whatever the path."
    @spec status(String.t()) :: {Collectable.t(), non_neg_integer()}
    def status(path), do: System.cmd("git", ["status", path])
  end
end
