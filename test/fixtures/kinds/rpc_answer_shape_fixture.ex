defmodule Argus.Test.Fixtures.Kinds.RpcAnswerShape do
  @moduledoc """
  The answer of an rpc matched by shape, with no clause for a failure:
  a call's, which is `{:badrpc, reason}` when the node is gone, and a
  multicall's, which is always the pair `{results, bad_nodes}`.
  """

  defmodule Remote do
    @moduledoc "What the other nodes are asked to run."

    def ping, do: {:ok, :pong}
  end

  defmodule MatchesACall do
    @moduledoc "Reported: the match has no clause for the `{:badrpc, _}` a gone node answers."

    alias Argus.Test.Fixtures.Kinds.RpcAnswerShape.Remote

    def ping(node) do
      {:ok, reply} = :rpc.call(node, Remote, :ping, [])
      reply
    end
  end

  defmodule TakesAMulticallApart do
    @moduledoc "Quiet: the pair a multicall answers is taken apart, and its failures are in the pair."

    alias Argus.Test.Fixtures.Kinds.RpcAnswerShape.Remote

    def ping_all(nodes) do
      {replies, bad_nodes} = :rpc.multicall(nodes, Remote, :ping, [])
      {replies, bad_nodes}
    end
  end
end
