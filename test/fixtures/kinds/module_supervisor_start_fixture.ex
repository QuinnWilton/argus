defmodule Argus.Test.Fixtures.Kinds.ModuleSupervisorStart do
  @moduledoc """
  The two forms of `Supervisor.start_link/2`: a callback module and its
  init argument, which starts a process running that module, and a
  list of children with options, which names no module.
  """

  defmodule Tree do
    @moduledoc "The supervisor started by module."
    use Supervisor

    @impl true
    def init(children), do: Supervisor.init(children, strategy: :one_for_one)
  end

  defmodule ByModule do
    @moduledoc "Starts `Tree`: the module is the first argument."
    alias Argus.Test.Fixtures.Kinds.ModuleSupervisorStart.Tree

    def start(children), do: Supervisor.start_link(Tree, children)
  end

  defmodule ByChildren do
    @moduledoc "Starts a supervisor of no module of its own."
    def start(children), do: Supervisor.start_link(children, strategy: :one_for_one)
  end
end
