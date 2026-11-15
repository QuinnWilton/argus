defmodule Argus.Test.Fixtures.Kinds.MulticallForms do
  @moduledoc """
  The two forms of `:rpc.multicall/4`, which its arguments tell apart:
  `multicall(nodes, module, function, arguments)`, as Cachex's and
  Nebulex's cluster calls are written, and `multicall(module, function,
  arguments, timeout)`. Which argument names the module, and whether
  the call is bounded, follows the form. Each module also asks for
  `purge/1`, which the remote module does not define.
  """

  defmodule Remote do
    @moduledoc "What the other nodes are asked to run."
    def flush(table), do: {:flushed, table}
  end

  defmodule AcrossNodes do
    @moduledoc "The nodes form: the module is the second argument."
    alias Argus.Test.Fixtures.Kinds.MulticallForms.Remote

    def flush(nodes, table), do: :rpc.multicall(nodes, Remote, :flush, [table])
    def purge(nodes, table), do: :rpc.multicall(nodes, Remote, :purge, [table])
  end

  defmodule WithTimeout do
    @moduledoc "The timeout form: the module is the first argument."
    alias Argus.Test.Fixtures.Kinds.MulticallForms.Remote

    def flush(table), do: :rpc.multicall(Remote, :flush, [table], 5_000)
    def purge(table), do: :rpc.multicall(Remote, :purge, [table], 5_000)
  end
end
