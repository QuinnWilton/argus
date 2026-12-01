defmodule Argus.Test.Scenarios.Effects do
  @moduledoc """
  The scenario class of the effects analysis: a transaction whose body
  does what a rollback cannot take back.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:effect_in_transaction]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:effect_in_transaction) do
    [
      # What the body does: a request over the network, a message, a
      # row of a shared table, a file, a program, a call of a server,
      # a call on another node, a task started, which is a process the
      # rollback leaves running.
      effect: [:network, :send, :ets, :file, :command, :call, :rpc, :task],
      # How the transaction is opened: by the repo's own functions, on
      # a Postgrex connection, or by a wrapper handed the body: one of
      # the module's, a wrapper of that one, or another module's.
      open: [
        :transaction,
        :transaction_opts,
        :transact,
        :postgrex,
        :wrapper,
        :wrapper_of_wrapper,
        :remote_wrapper
      ],
      # The effect in the body, in a helper it calls, or in a helper a
      # higher-order call is handed by name.
      where: [:inline, :helper, :captured],
      # The repair: the effect after the commit, the same body handed
      # to a module that is no repo, or a body that only logs.
      repair: [:after_commit, :not_a_repo, :logs]
    ]
  end

  @categories %{
    network: "network",
    send: "process",
    ets: "ets",
    file: "io",
    command: "port",
    call: "process",
    rpc: "node",
    task: "process"
  }

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :effect_in_transaction, effect: effect}) do
    %{
      analysis: :effects,
      kind: "effect_in_context/" <> Map.fetch!(@categories, effect),
      family: "effect_in_context",
      function: {:create, 2}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :effect_in_transaction} = k, planted?, tag) do
    repair = if planted?, do: nil, else: k.repair
    behaviour = if repair == :not_a_repo, do: "", else: "    @behaviour Ecto.Repo\n"

    effect =
      if repair == :logs, do: "Logger.info(inspect({row, peer}))", else: effect(k.effect, tag)

    {work, helper} =
      case k.where do
        :inline ->
          {effect, ""}

        :helper ->
          {"notify({row, peer})", "  defp notify({row, peer}), do: #{effect}\n"}

        :captured ->
          {"Enum.each([{row, peer}], &notify/1)", "  defp notify({row, peer}), do: #{effect}\n"}
      end

    # A connection's transaction is Postgrex's by the module's name:
    # its repair is another module's.
    pool = if repair == :not_a_repo, do: "ScenarioLibrary.Pool", else: "Postgrex"

    open = fn body ->
      case k.open do
        :transaction -> "Repo.transaction(fn ->\n#{body}    end)"
        :transaction_opts -> "Repo.transaction(fn ->\n#{body}    end, timeout: 5_000)"
        :transact -> "Repo.transact(fn ->\n#{body}    end)"
        :postgrex -> "#{pool}.transaction(peer, fn _conn ->\n#{body}    end)"
        :wrapper -> "in_transaction(fn ->\n#{body}    end)"
        :wrapper_of_wrapper -> "in_transaction(fn ->\n#{body}    end)"
        :remote_wrapper -> "Unit.run(fn ->\n#{body}    end)"
      end
    end

    wrapper =
      case k.open do
        :wrapper ->
          "  defp in_transaction(fun), do: Repo.transaction(fun)\n"

        :wrapper_of_wrapper ->
          "  defp in_transaction(fun), do: retried(fun)\n" <>
            "  defp retried(fun), do: Repo.transaction(fun)\n"

        _other ->
          ""
      end

    create =
      if repair == :after_commit do
        "  def create(row, peer) do\n#{Scenarios.pre(k)}    made = " <>
          open.("      Repo.insert(row)\n") <> "\n    #{work}\n    made\n  end\n"
      else
        "  def create(row, peer) do\n#{Scenarios.pre(k)}    " <>
          open.("      Repo.insert(row)\n      #{work}\n") <> "\n  end\n"
      end

    """
      defmodule Repo do
        @moduledoc false
    #{behaviour}    def transaction(fun), do: fun.()
        def transaction(fun, _opts), do: fun.()
        def transact(fun), do: transaction(fun)
        def insert(row), do: {:ok, row}
      end

      defmodule Unit do
        @moduledoc false
        def run(fun), do: Repo.transaction(fun)
      end

    #{if repair == :logs, do: "  require Logger\n", else: ""}  @compile {:no_warn_undefined, [Postgrex, ScenarioLibrary.Pool]}

    """ <> create <> helper <> wrapper
  end

  defp effect(:network, _tag),
    do:
      ":httpc.request(:post, {~c\"http://\" ++ peer, [], ~c\"text/plain\", inspect(row)}, [], [])"

  defp effect(:send, _tag), do: "send(peer, {:made, row})"
  defp effect(:ets, tag), do: ":ets.insert(:made_#{String.downcase(tag)}, {row, peer})"
  defp effect(:file, _tag), do: "File.write(\"made.log\", inspect({row, peer}))"
  defp effect(:command, _tag), do: "System.cmd(\"logger\", [inspect({row, peer})])"
  defp effect(:call, _tag), do: "GenServer.call(peer, {:made, row})"
  defp effect(:rpc, _tag), do: ":rpc.call(peer, :erlang, :node, [row])"
  defp effect(:task, _tag), do: "Task.start(fn -> send(peer, {:made, row}) end)"
end
