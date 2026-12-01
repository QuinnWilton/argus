defmodule Argus.Test.Scenarios.Failure do
  @moduledoc """
  Scenario classes of the failure analysis: a looked-up name used with
  no test for there being none, an rpc's answer matched with no clause
  for its failure, a pid that may be on another node asked whether it
  is alive, and one site of a call whose exit every other site catches.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:lookup_unchecked, :rpc_unmatched, :remote_probe, :exit_uncaught]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:lookup_unchecked) do
    [
      lookup: [:process_whereis, :erlang_whereis],
      # What becomes of the answer: a call to it, or handed back.
      use: [:call, :returned],
      # The repair: the handler that takes what a missing name raises
      # there, or a test of the answer against nil.
      repair: [:caught, :tested]
    ]
  end

  def shapes(:rpc_unmatched) do
    [
      rpc: [:rpc_call4, :rpc_call5, :erpc_call4_caught],
      match: [:ok_tuple, :case_one_clause],
      # The repair: a clause for the failure, the answer handed back
      # as it came, or a multicall in the call's place, whose answer is
      # always the pair that is taken apart.
      repair: [:clause, :handed_back, :multicall]
    ]
  end

  def shapes(:remote_probe) do
    [
      holder: [:global_whereis, :pg_first],
      probe: [:alive, :info],
      # The pid probed where it is looked up, kept in a field and
      # probed by a helper, or by a helper's helper.
      depth: [0, 1, 2]
    ]
  end

  def shapes(:exit_uncaught) do
    [
      call: [:call2, :call3, :erlang_call2],
      # The site that differs: under a rescue of its own, or in a
      # helper whose only caller rescues.
      where: [:inline, :helper, :helper_works]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :lookup_unchecked}) do
    %{
      analysis: :failure,
      kind: "unchecked_result/whereis",
      family: "unchecked_result",
      function: {:ask, 0}
    }
  end

  def expectation(%{class: :rpc_unmatched}) do
    %{
      analysis: :failure,
      kind: "unhandled_failure/rpc",
      family: "unhandled_failure",
      function: {:ping, 1}
    }
  end

  def expectation(%{class: :remote_probe}) do
    %{
      analysis: :failure,
      kind: "remote_pid_probe",
      family: "remote_pid_probe",
      function: :any,
      # The repair's local process is spawned with no link.
      also: [repaired: "orphan_process/spawn"]
    }
  end

  def expectation(%{class: :exit_uncaught, where: where}) do
    %{
      analysis: :failure,
      # The kind says where the guard for the other class is: around
      # the call, or in every caller of its helper. The helper builds
      # the request it hands the call, so it is a function in either
      # shape.
      kind:
        "inconsistent_handling/exception_guarded/" <>
          if(where == :inline, do: "try", else: "callers") <> "/exit",
      family: "inconsistent_handling",
      function: if(where == :inline, do: {:d, 1}, else: {:fetch, 1})
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  # A name looked up and used as if it were always registered.
  def body(%{class: :lookup_unchecked} = k, planted?, tag) do
    name = ":lookup_#{String.downcase(tag)}"

    lookup =
      case k.lookup do
        :process_whereis -> "Process.whereis(#{name})"
        :erlang_whereis -> ":erlang.whereis(#{name})"
      end

    tested? = not planted? and k.repair == :tested

    {work, handlers} =
      case {k.use, tested?} do
        {:call, true} ->
          {"    case #{lookup} do\n      nil -> :down\n      pid -> GenServer.call(pid, :ping)\n    end\n",
           "  catch\n    :exit, _ -> :down\n"}

        {:call, false} ->
          {"    GenServer.call(#{lookup}, :ping)\n",
           if(planted?,
             do: "  rescue\n    ArgumentError -> :down\n",
             else: "  catch\n    :exit, _ -> :down\n"
           )}

        {:returned, true} ->
          {"    case #{lookup} do\n      nil -> :down\n      pid -> {:ok, pid}\n    end\n", ""}

        {:returned, false} ->
          {"    #{lookup}\n",
           if(planted?,
             do: "  catch\n    :exit, _ -> nil\n",
             else: "  rescue\n    ArgumentError -> nil\n  catch\n    :exit, _ -> nil\n"
           )}
      end

    "  def ask do\n#{Scenarios.pre(k)}#{work}#{handlers}  end\n"
  end

  # An rpc's answer matched by the shape of its success alone.
  def body(%{class: :rpc_unmatched} = k, planted?, _tag) do
    rpc =
      case k.rpc do
        :rpc_call4 -> ":rpc.call(node, __MODULE__.Remote, :ping, [])"
        :rpc_call5 -> ":rpc.call(node, __MODULE__.Remote, :ping, [], 5_000)"
        :erpc_call4_caught -> ":rpc.block_call(node, __MODULE__.Remote, :ping, [])"
      end

    work =
      cond do
        not planted? and k.repair == :handed_back ->
          "    #{rpc}\n"

        not planted? and k.repair == :multicall ->
          "    {replies, bad_nodes} = :rpc.multicall([node], __MODULE__.Remote, :ping, [])\n" <>
            "    {replies, bad_nodes}\n"

        k.match == :ok_tuple and planted? ->
          "    {:ok, reply} = #{rpc}\n    reply\n"

        k.match == :ok_tuple ->
          "    case #{rpc} do\n      {:ok, reply} -> reply\n      {:badrpc, reason} -> {:down, reason}\n    end\n"

        planted? ->
          "    case #{rpc} do\n      {:ok, reply} -> reply\n    end\n"

        true ->
          "    case #{rpc} do\n      {:ok, reply} -> reply\n      {:badrpc, reason} -> {:down, reason}\n    end\n"
      end

    """
      defmodule Remote do
        def ping, do: {:ok, :pong}
      end

      def ping(node) do
    #{Scenarios.pre(k)}#{work}  end
    """
  end

  # A pid that may be on another node, asked what only a local pid can
  # be asked. Repaired by probing a process this function spawned.
  def body(%{class: :remote_probe} = k, planted?, _tag) do
    holder =
      cond do
        not planted? -> "spawn(fn -> :ok end)"
        k.holder == :global_whereis -> ":global.whereis_name(name)"
        true -> "hd(:pg.get_members(name))"
      end

    probe = fn pid ->
      case k.probe do
        :alive -> "if(Process.alive?(#{pid}), do: Process.exit(#{pid}, :shutdown))"
        :info -> "if(Process.info(#{pid}) != nil, do: Process.exit(#{pid}, :shutdown))"
      end
    end

    case k.depth do
      0 ->
        "  def check(name) do\n#{Scenarios.pre(k)}    holder = #{holder}\n    {name, #{probe.("holder")}}\n  end\n"

      1 ->
        "  def check(name) do\n#{Scenarios.pre(k)}    session = %{holder: #{holder}, name: name}\n    stop_if_alive(session)\n  end\n" <>
          "  defp stop_if_alive(session) do\n    #{probe.("session.holder")}\n  end\n"

      2 ->
        "  def check(name) do\n#{Scenarios.pre(k)}    session = %{holder: #{holder}, name: name}\n    cleanup(session)\n  end\n" <>
          "  defp cleanup(session), do: stop_if_alive(session)\n" <>
          "  defp stop_if_alive(session) do\n    #{probe.("session.holder")}\n  end\n"
    end
  end

  # A call whose exit three sites catch, and a fourth that every way in
  # guards for errors alone.
  def body(%{class: :exit_uncaught} = k, planted?, tag) do
    name = ":registry_#{String.downcase(tag)}"

    call = fn n ->
      case k.call do
        :call2 -> "GenServer.call(#{name}, {:get, key, #{n}})"
        :call3 -> "GenServer.call(#{name}, {:get, key, #{n}}, 5_000)"
        :erlang_call2 -> ":gen_server.call(#{name}, {:get, key, #{n}})"
      end
    end

    caught =
      for f <- ["a", "b", "c"], into: "" do
        "  def #{f}(key) do\n    #{call.(f |> String.to_charlist() |> hd())}\n  catch\n    :exit, _ -> nil\n  end\n"
      end

    handler =
      if planted?,
        do: "  rescue\n    ArgumentError -> nil\n",
        else: "  catch\n    :exit, _ -> nil\n"

    {last, helper} =
      case k.where do
        :inline -> {"{:ok, #{call.(4)}}", ""}
        shape -> {"{:ok, fetch(key)}", Scenarios.helper(shape, "fetch(key)", call.(4))}
      end

    caught <> "  def d(key) do\n#{Scenarios.pre(k)}    #{last}\n#{handler}  end\n" <> helper
  end
end
