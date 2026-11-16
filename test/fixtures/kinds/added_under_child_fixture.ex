defmodule Argus.Test.Fixtures.Kinds.AddedUnderChild do
  @moduledoc """
  A child added with a spec of its own (`Supervisor.start_child/2`) to
  a supervisor that is itself a child: it is in the subtree of that
  supervisor's parent, under the branch the supervisor heads. A child
  added to a supervisor nothing in view starts is in no other's.
  """

  defmodule Top do
    @moduledoc "The root: its one child is `Mid`."
    use Supervisor

    def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(_arg),
      do: Supervisor.init([Argus.Test.Fixtures.Kinds.AddedUnderChild.Mid], strategy: :one_for_one)
  end

  defmodule Mid do
    @moduledoc "A supervisor that starts with no children and is given them later."
    use Supervisor

    def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(_arg), do: Supervisor.init([], strategy: :one_for_one)
  end

  defmodule Loose do
    @moduledoc "A supervisor nothing in view starts."
    use Supervisor

    def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(_arg), do: Supervisor.init([], strategy: :one_for_one)
  end

  defmodule Leaf do
    @moduledoc "The worker added to `Mid`."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}
  end

  defmodule Stray do
    @moduledoc "The worker added to `Loose`."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}
  end

  defmodule Adds do
    @moduledoc "Adds each worker to its supervisor, with a spec written out."
    alias Argus.Test.Fixtures.Kinds.AddedUnderChild.{Leaf, Loose, Mid, Stray}

    def leaf(arg),
      do: Supervisor.start_child(Mid, %{id: Leaf, start: {Leaf, :start_link, [arg]}})

    def stray(arg),
      do: Supervisor.start_child(Loose, %{id: Stray, start: {Stray, :start_link, [arg]}})
  end
end
