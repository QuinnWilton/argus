defmodule Argus.Test.Scenarios.Effects do
  @moduledoc """
  The scenario class of the effects analysis: a transaction whose body
  does what a rollback cannot take back.
  """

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
      # a call on another node.
      effect: [:network, :send, :ets, :file, :command, :call, :rpc],
      # How the transaction is opened: by the repo's own functions, or
      # by a wrapper of the module's handed the body.
      open: [:transaction, :transaction_opts, :transact, :wrapper],
      # The effect in the body, in a helper it calls, or in a helper a
      # higher-order call is handed by name.
      where: [:inline, :helper, :captured],
      # The repair: the effect after the commit, or the same body
      # handed to a module that is no repo.
      repair: [:after_commit, :not_a_repo]
    ]
  end

  @categories %{
    network: "network",
    send: "process",
    ets: "ets",
    file: "io",
    command: "port",
    call: "process",
    rpc: "node"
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
    behaviour =
      if planted? or k.repair != :not_a_repo, do: "    @behaviour Ecto.Repo\n", else: ""

    effect =
      case k.effect do
        :network ->
          ":httpc.request(:post, {~c\"http://\" ++ peer, [], ~c\"text/plain\", inspect(row)}, [], [])"

        :send ->
          "send(peer, {:made, row})"

        :ets ->
          ":ets.insert(:made_#{String.downcase(tag)}, {row, peer})"

        :file ->
          "File.write(\"made.log\", inspect({row, peer}))"

        :command ->
          "System.cmd(\"logger\", [inspect({row, peer})])"

        :call ->
          "GenServer.call(peer, {:made, row})"

        :rpc ->
          ":rpc.call(peer, :erlang, :node, [row])"
      end

    {work, helper} =
      case k.where do
        :inline ->
          {effect, ""}

        :helper ->
          {"notify({row, peer})", "  defp notify({row, peer}), do: #{effect}\n"}

        :captured ->
          {"Enum.each([{row, peer}], &notify/1)", "  defp notify({row, peer}), do: #{effect}\n"}
      end

    open = fn body ->
      case k.open do
        :transaction -> "Repo.transaction(fn ->\n#{body}    end)"
        :transaction_opts -> "Repo.transaction(fn ->\n#{body}    end, timeout: 5_000)"
        :transact -> "Repo.transact(fn ->\n#{body}    end)"
        :wrapper -> "in_transaction(fn ->\n#{body}    end)"
      end
    end

    wrapper =
      if k.open == :wrapper,
        do: "  defp in_transaction(fun), do: Repo.transaction(fun)\n",
        else: ""

    create =
      if planted? or k.repair == :not_a_repo do
        "  def create(row, peer) do\n#{Scenarios.pre(k)}    " <>
          open.("      Repo.insert(row)\n      #{work}\n") <> "\n  end\n"
      else
        "  def create(row, peer) do\n#{Scenarios.pre(k)}    made = " <>
          open.("      Repo.insert(row)\n") <> "\n    #{work}\n    made\n  end\n"
      end

    """
      defmodule Repo do
        @moduledoc false
    #{behaviour}    def transaction(fun), do: fun.()
        def transaction(fun, _opts), do: fun.()
        def transact(fun), do: transaction(fun)
        def insert(row), do: {:ok, row}
      end

    """ <> create <> helper <> wrapper
  end
end
