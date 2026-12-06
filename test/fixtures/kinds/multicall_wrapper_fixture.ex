defmodule Argus.Test.Fixtures.Kinds.MulticallWrapper do
  @moduledoc """
  A wrapper that hands its own parameters to `:rpc.multicall/3`, the
  arity that asks every node and names its module first: a caller that
  asks through it for a function the remote module does not define is
  asking for it. And `Node.monitor/3`, which takes options after the
  flag, is the node operation `Node.monitor/2` is.
  """

  defmodule Remote do
    @moduledoc "What the other nodes are asked to run."
    def flush(table), do: {:flushed, table}
  end

  defmodule Cluster do
    @moduledoc "The wrapper: every node runs what it is handed."
    def everywhere(module, function, arguments),
      do: :rpc.multicall(module, function, arguments)
  end

  defmodule AsksForUndefined do
    @moduledoc "Reported: `purge/1` is no function of the remote module."
    alias Argus.Test.Fixtures.Kinds.MulticallWrapper.{Cluster, Remote}

    def purge(table), do: Cluster.everywhere(Remote, :purge, [table])
  end

  defmodule AsksForDefined do
    @moduledoc "Quiet: the remote module defines `flush/1`."
    alias Argus.Test.Fixtures.Kinds.MulticallWrapper.{Cluster, Remote}

    def flush(table), do: Cluster.everywhere(Remote, :flush, [table])
  end

  defmodule Watches do
    @moduledoc "A monitor of a node taken with options, beside a call that asks no node."
    def watch(node), do: Node.monitor(node, true, [:allow_passive_connect])
    def known, do: Node.list(:connected)
  end
end
