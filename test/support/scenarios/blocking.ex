defmodule Argus.Test.Scenarios.Blocking do
  @moduledoc """
  Scenario classes of the blocking analysis: a call of a peer whose
  handler takes the peer's absence and not its stop, a call whose
  timeout is shorter than what its callee may wait, and an rpc with no
  timeout that runs what may wait for ever.
  """

  alias Argus.Test.Scenarios

  @classes [:noproc_partial, :budget_exceeded, :rpc_unbounded]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:noproc_partial) do
    [
      call: [:call2, :call3, :erlang_call2],
      # The call the try's last expression, or in an arm that ends by
      # throwing, which the compiler lays out after the try's end.
      layout: [:plain, :raising_arm],
      # The repair: clauses for the peer's stop and shutdown, or one
      # for any exit.
      repair: [:takes_stop, :any_exit]
    ]
  end

  def shapes(:budget_exceeded) do
    [
      # How the middle server waits on the slow one: by a call of its
      # own, or by a task it awaits with no bound.
      middle: [:calls, :awaits_task],
      # The form of the call that waits thirty seconds.
      slow: [:genserver_call, :gen_server_call],
      # The repair: the front's timeout raised over the callee's, or
      # the callee's wait bounded below the front's.
      repair: [:front_raised, :callee_bounded]
    ]
  end

  def shapes(:rpc_unbounded) do
    [
      rpc: [:rpc_call, :erpc_call_fun, :rpc_block_call],
      # The repair: a timeout, or a function vetted to answer at once.
      repair: [:timeout, :answers_at_once]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :noproc_partial}) do
    %{
      analysis: :blocking,
      kind: "partial_noproc_catch",
      family: "partial_noproc_catch",
      function: {:ask, 2}
    }
  end

  def expectation(%{class: :budget_exceeded}) do
    %{
      analysis: :blocking,
      kind: "call_chain/budget",
      family: "call_chain/budget",
      function: {:handle_call, 3}
    }
  end

  def expectation(%{class: :rpc_unbounded}) do
    %{
      analysis: :blocking,
      kind: "unbounded_wait/rpc",
      family: "unbounded_wait",
      function: {:read, 2}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :noproc_partial} = k, planted?, _tag) do
    call =
      case k.call do
        :call2 -> "GenServer.call(peer, :stop)"
        :call3 -> "GenServer.call(peer, :stop, 5_000)"
        :erlang_call2 -> ":gen_server.call(peer, :stop)"
      end

    guarded =
      case k.layout do
        :plain ->
          "      {mode, #{call}}\n"

        :raising_arm ->
          "      case mode do\n        :quiet -> :ok\n        _other -> throw(#{call})\n      end\n"
      end

    clauses =
      cond do
        planted? ->
          "      :exit, {:noproc, _} -> :down\n"

        k.repair == :takes_stop ->
          "      :exit, {:noproc, _} -> :down\n      :exit, {:normal, _} -> :down\n      :exit, {{:shutdown, _}, _} -> :down\n"

        true ->
          "      :exit, _ -> :down\n"
      end

    "  def ask(mode, peer) do\n#{Scenarios.pre(k)}    try do\n#{guarded}    catch\n#{clauses}    end\n  end\n"
  end

  # A front server that calls a middle one with a second's timeout,
  # where the middle one's handler waits thirty on a third.
  def body(%{class: :budget_exceeded} = k, planted?, _tag) do
    front_timeout = if not planted? and k.repair == :front_raised, do: "60_000", else: "1_000"
    bounded? = not planted? and k.repair == :callee_bounded

    middle =
      case {k.middle, bounded?} do
        {:calls, false} ->
          "{:reply, GenServer.call(Slow, :slow, 30_000), state}"

        {:calls, true} ->
          "{:reply, GenServer.call(Slow, :slow, 500), state}"

        {:awaits_task, false} ->
          "task = Task.async(fn -> GenServer.call(Slow, :slow, 30_000) end)\n      {:reply, Task.await(task, :infinity), state}"

        {:awaits_task, true} ->
          "task = Task.async(fn -> GenServer.call(Slow, :slow, 30_000) end)\n      {:reply, Task.await(task, 500), state}"
      end

    ask = "GenServer.call(Middle, :sync, #{front_timeout})"

    middle =
      if k.slow == :gen_server_call,
        do: String.replace(middle, "GenServer.call(Slow", ":gen_server.call(Slow"),
        else: middle

    call =
      "  def handle_call(:go, _from, state) do\n#{Scenarios.pre(k)}    {:reply, #{ask}, state}\n  end\n"

    cast = "  def handle_cast(:poke, state), do: {:noreply, state}\n"

    """
      defmodule Slow do
        use GenServer
        def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
        def init(state), do: {:ok, state}
        def handle_call(:slow, _from, state), do: {:reply, :ok, state}
      end

      defmodule Middle do
        use GenServer
        def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
        def init(state), do: {:ok, state}
        def handle_call(:sync, _from, state) do
          #{middle}
        end
      end

      use GenServer
      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
      def init(state), do: {:ok, state}
    """ <>
      call <> Scenarios.cast_clauses(k, cast)
  end

  # An rpc with no timeout whose function on the peer may wait for as
  # long as the peer likes.
  def body(%{class: :rpc_unbounded} = k, planted?, _tag) do
    function = if not planted? and k.repair == :answers_at_once, do: "exists?", else: "read"
    timeout = if not planted? and k.repair == :timeout, do: ", 5_000", else: ""

    rpc =
      case k.rpc do
        :rpc_call -> ":rpc.call(node, File, :#{function}, [path]#{timeout})"
        :erpc_call_fun -> ":erpc.call(node, fn -> File.#{function}(path) end#{timeout})"
        :rpc_block_call -> ":rpc.block_call(node, File, :#{function}, [path]#{timeout})"
      end

    "  def read(node, path) do\n#{Scenarios.pre(k)}    #{rpc}\n  end\n"
  end
end
