defmodule Argus.Test.Fixtures.Kinds.RpcAnswers do
  @moduledoc """
  An rpc with no timeout, by what it runs on the peer: a function that
  answers from the file system, or a closure whose body bounds its own
  waits, beside the nearest one that may wait for as long as the peer
  likes.
  """

  defmodule FileOnPeer do
    @moduledoc "Quiet: `File.exists?/1` answers from the peer's file system."
    def there?(node, path), do: :rpc.call(node, File, :exists?, [path])
  end

  defmodule ReadOnPeer do
    @moduledoc "Reported: `File.read/1` is not among the calls vetted to answer at once."
    def read(node, path), do: :rpc.call(node, File, :read, [path])
  end

  defmodule AppsOnPeer do
    @moduledoc "Quiet: the closure asks the application controller, which bounds the wait itself."
    def apps(node), do: :erpc.call(node, fn -> Application.started_applications() end)
  end

  defmodule AppsWithinOnPeer do
    @moduledoc "Reported: the same question with a timeout of the caller's, which may be `:infinity`."
    def apps(node, timeout),
      do: :erpc.call(node, fn -> Application.started_applications(timeout) end)
  end

  defmodule RelaysWithin do
    @moduledoc "Quiet: the closure's own rpc to a third node has a timeout."
    def peers(node, other),
      do: :erpc.call(node, fn -> :rpc.call(other, :peer_directory, :peers, [], 5_000) end)
  end

  defmodule AppliesHanded do
    @moduledoc "Reported: the closure applies a function it was handed, which may wait."
    def run(node, work), do: :erpc.call(node, fn -> work.() end)
  end
end
