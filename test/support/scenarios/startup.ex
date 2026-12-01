defmodule Argus.Test.Scenarios.Startup do
  @moduledoc """
  Scenario classes of the startup analysis beside the dropped start
  `Argus.Test.Scenarios` writes itself: a connect in `init/1` nothing
  tries again, a socket read that holds the start, and the
  application's environment written after the tree that reads it has
  started.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:connect_in_init, :read_holds_start, :late_config]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:connect_in_init) do
    [
      connect: [:gen_tcp4, :gen_tcp3, :ssl4, :ssl3],
      # The connect in `init/1`, or in a helper it calls.
      where: [:inline, :helper, :helper_works],
      # The repair: a timer whose handler connects again, started by
      # the failed connect or by `init/1`.
      repair: [:retry_on_error, :retry_from_init]
    ]
  end

  def shapes(:read_holds_start) do
    [
      recv: [:gen_tcp, :ssl, :gen_tcp_infinity],
      start: [:start_link, :start],
      # The read in `init/1`, or in a helper it calls.
      where: [:inline, :helper, :helper_works],
      # The repair: the read after the acknowledgement, or bounded.
      repair: [:after_ack, :bounded]
    ]
  end

  def shapes(:late_config) do
    [
      write: [:put_env3, :put_env4, :put_all_env1, :put_all_env2],
      start: [:supervisor, :supervisor_named],
      # The repair: the write before the start, or a read in its place.
      repair: [:before, :read]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :connect_in_init}) do
    %{
      analysis: :startup,
      kind: "unbounded_effect_in_init/connect",
      family: "unbounded_effect_in_init",
      function: {:init, 1}
    }
  end

  # A read is reported where it is made, a connect at `init/1`.
  def expectation(%{class: :read_holds_start, where: where}) do
    %{
      analysis: :startup,
      kind: "unbounded_effect_in_init/recv",
      family: "unbounded_effect_in_init",
      function: if(where == :inline, do: {:init, 1}, else: {:hello, 1})
    }
  end

  def expectation(%{class: :late_config}) do
    %{
      analysis: :startup,
      kind: "post_start_initialization",
      family: "post_start_initialization",
      function: {:start_link, 1}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  # A server that connects in `init/1`, whose one deferral never
  # connects: while the service is down every restart fails the same
  # way.
  def body(%{class: :connect_in_init} = k, planted?, _tag) do
    connect =
      case k.connect do
        :gen_tcp4 -> ":gen_tcp.connect(~c\"db.internal\", 5432, [], 5_000)"
        :gen_tcp3 -> ":gen_tcp.connect(~c\"db.internal\", 5432, [])"
        :ssl4 -> ":ssl.connect(~c\"db.internal\", 5432, [], 5_000)"
        :ssl3 -> ":ssl.connect(~c\"db.internal\", 5432, [])"
      end

    {connected, helper} =
      case k.where do
        :inline -> {connect, ""}
        shape -> {"open()", Scenarios.helper(shape, "open", connect)}
      end

    timer =
      cond do
        planted? -> "    Process.send_after(self(), :report, 1_000)\n"
        k.repair == :retry_from_init -> "    Process.send_after(self(), :reconnect, 60_000)\n"
        true -> ""
      end

    info =
      if planted? do
        "  def handle_info(:report, state) do\n    Process.send_after(self(), :report, 1_000)\n    {:noreply, state}\n  end\n"
      else
        """
          def handle_info(:reconnect, state) do
            case #{connected} do
              {:ok, sock} ->
                {:noreply, %{state | sock: sock}}

              {:error, _reason} ->
                Process.send_after(self(), :reconnect, 1_000)
                {:noreply, state}
            end
          end
        """
      end

    "  use GenServer\n" <>
      "  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)\n" <>
      "  def init(opts) do\n#{Scenarios.pre(k)}    {:ok, sock} = #{connected}\n#{timer}    {:ok, %{sock: sock, opts: opts}}\n  end\n" <>
      Scenarios.cast_clauses(k, "  def handle_cast(:poke, state), do: {:noreply, state}\n") <>
      info <>
      helper
  end

  # A server `:proc_lib` starts that reads its socket with no timeout
  # before it acknowledges its start: the starter waits on the socket.
  def body(%{class: :read_holds_start} = k, planted?, _tag) do
    bounded? = not planted? and k.repair == :bounded

    recv =
      case {k.recv, bounded?} do
        {:ssl, false} -> ":ssl.recv(sock, 0)"
        {:ssl, true} -> ":ssl.recv(sock, 0, 5_000)"
        {:gen_tcp, false} -> ":gen_tcp.recv(sock, 0)"
        {:gen_tcp_infinity, false} -> ":gen_tcp.recv(sock, 0, :infinity)"
        {_gen_tcp, true} -> ":gen_tcp.recv(sock, 0, 5_000)"
      end

    {read, helper} =
      case k.where do
        :inline -> {recv, ""}
        shape -> {"hello(sock)", Scenarios.helper(shape, "hello(sock)", recv)}
      end

    start =
      case k.start do
        :start_link -> ":proc_lib.start_link(__MODULE__, :init, [sock])"
        :start -> ":proc_lib.start(__MODULE__, :init, [sock])"
      end

    ack = "    :proc_lib.init_ack({:ok, self()})\n"
    read = "    {:ok, hello} = #{read}\n"

    order =
      if planted? or bounded?, do: read <> ack, else: ack <> read

    "  use GenServer\n" <>
      "  def start_link(sock), do: #{start}\n" <>
      "  def init(sock) do\n#{Scenarios.pre(k)}#{order}    :gen_server.enter_loop(__MODULE__, [], {sock, hello})\n  end\n" <>
      Scenarios.cast_clauses(k, "  def handle_cast(:poke, state), do: {:noreply, state}\n") <>
      helper
  end

  # A function that starts a supervision tree and then writes the
  # application's environment, which the tree's children read as they
  # start.
  def body(%{class: :late_config} = k, planted?, tag) do
    app = ":late_#{String.downcase(tag)}"

    write =
      case k.write do
        :put_env3 -> "Application.put_env(#{app}, :limits, limits)"
        :put_env4 -> "Application.put_env(#{app}, :limits, limits, persistent: true)"
        :put_all_env1 -> "Application.put_all_env([{#{app}, [limits: limits]}])"
        :put_all_env2 -> "Application.put_all_env([{#{app}, [limits: limits]}], persistent: true)"
      end

    start =
      case k.start do
        :supervisor ->
          "Supervisor.start_link([__MODULE__.Child], strategy: :one_for_one)"

        :supervisor_named ->
          "Supervisor.start_link([__MODULE__.Child], strategy: :one_for_one, name: __MODULE__)"
      end

    body =
      cond do
        planted? ->
          "    {:ok, pid} = #{start}\n    #{write}\n    {:ok, pid}\n"

        k.repair == :before ->
          "    #{write}\n    #{start}\n"

        true ->
          "    {:ok, pid} = #{start}\n    {:ok, pid, {limits, Application.get_env(#{app}, :limits)}}\n"
      end

    """
      defmodule Child do
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg)
        def init(_arg), do: {:ok, Application.get_env(#{app}, :limits)}
      end

      def start_link(limits) do
    #{Scenarios.pre(k)}#{body}  end
    """
  end
end
