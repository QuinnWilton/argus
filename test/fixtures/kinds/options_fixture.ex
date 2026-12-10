defmodule Argus.Test.Fixtures.Kinds.Options do
  @moduledoc """
  Calls handing keyword options, each beside the nearest call whose
  options are read: a misspelt key, a setting threaded to a function that
  does not take it, and the lists a function hands where any key may be
  read.
  """

  defmodule Runner do
    @moduledoc "Reads `timeout:` and `retries:`."
    def run(job, opts \\ []) do
      timeout = Keyword.get(opts, :timeout, 5_000)
      {job, timeout, opts[:retries]}
    end
  end

  defmodule Misspells do
    @moduledoc "Hands `Runner.run/2` a key it does not read."
    def go(job), do: Runner.run(job, timout: 100)
  end

  defmodule Spells do
    @moduledoc "Hands `Runner.run/2` the keys it reads."
    def go(job), do: Runner.run(job, timeout: 100, retries: 3)
  end

  defmodule Front do
    @moduledoc "Reads `name:` and hands its options on to `Back`, which reads `limit:`."
    def start(opts) do
      name = Keyword.fetch!(opts, :name)
      {name, Argus.Test.Fixtures.Kinds.Options.Back.solve(opts)}
    end
  end

  defmodule Back do
    @moduledoc "Reads `limit:` of options with defaults merged in."
    @defaults [limit: 10]
    def solve(opts) do
      opts = Keyword.merge(@defaults, opts)
      {value, _rest} = Keyword.pop(opts, :limit)
      value
    end
  end

  defmodule ThreadsWrong do
    @moduledoc "Hands `Front.start/1` a setting no function down the line reads."
    def go, do: Front.start(name: :a, store: "/tmp/x")
  end

  defmodule ThreadsRight do
    @moduledoc "Hands `Front.start/1` a key the function it hands its options to reads."
    def go(n), do: Front.start(name: :a, limit: n)
  end

  defmodule Forwards do
    @moduledoc "Reads `name:` and hands its options to a library, which may read any."
    use GenServer
    def start_link(opts), do: GenServer.start_link(__MODULE__, Keyword.get(opts, :name), opts)
    def init(name), do: {:ok, name}
  end

  defmodule StartsForwarder do
    @moduledoc "Hands `Forwards.start_link/1` a key a library reads."
    def go, do: Forwards.start_link(name: :x, hibernate_after: 100)
  end

  defmodule Captures do
    @moduledoc "Reads `a:` and captures the options in a closure."
    def run(opts), do: {Keyword.get(opts, :a), fn -> opts end}
  end

  defmodule HandsCaptured do
    @moduledoc "Hands `Captures.run/1` a key the closure may read."
    def go, do: Captures.run(a: 1, b: 2)
  end

  defmodule Returns do
    @moduledoc "Reads `a:`, and answers the options merged, in a tail call."
    def run(opts) do
      _ = Keyword.get(opts, :a)
      Keyword.merge(opts, b: 2)
    end
  end

  defmodule HandsReturned do
    @moduledoc "Hands `Returns.run/1` a key its caller may read of the answer."
    def go, do: Returns.run(a: 1, c: 3)
  end

  defmodule Validates do
    @moduledoc "Validates its options against the keys it takes."
    def run(opts) do
      opts = Keyword.validate!(opts, [:mode, depth: 1])
      opts[:mode]
    end
  end

  defmodule HandsValidated do
    @moduledoc "Hands `Validates.run/1` a key it validates, and one it does not."
    def go, do: Validates.run(depth: 2)
    def wrong, do: Validates.run(deep: 2)
  end

  defmodule SharesBag do
    @moduledoc "Hands one list of options to two functions, each reading its own keys."
    def go(host) do
      opts = [verify: :verify_peer, server_name: host]
      {Runner.run(:connect, opts), Argus.Test.Fixtures.Kinds.Options.Peer.check(opts)}
    end
  end

  defmodule Peer do
    @moduledoc "Reads `verify:` and `server_name:`."
    def check(opts), do: {opts[:verify], opts[:server_name]}
  end

  defmodule Generates do
    @moduledoc "A hook a macro would write, handing on what a `use` was given."
    def __hook__(job), do: Runner.run(job, extensions: [], timeout: 1)
  end
end
