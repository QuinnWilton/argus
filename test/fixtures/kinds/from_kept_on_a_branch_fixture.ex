defmodule Argus.Test.Fixtures.Kinds.FromKeptOnABranch do
  @moduledoc """
  A `handle_call/3` that defers its reply after a call of its own, on
  two branches: one keeps `from`, the other returns without it.

  `from` is live across the first call, so the compiler moves it to the
  stack in the clause's prologue. That move is a copy, not a use: the
  branch that returns `{:noreply, state}` without `from` leaves the
  caller waiting for ever, whatever its sibling keeps.
  """

  defmodule OneBranchDrops do
    @moduledoc "Reported: the branch that is not asynchronous defers a reply nobody can send."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:work, from, state) do
      plan = plan(state)

      if plan.async do
        {:noreply, %{state | waiting: from}}
      else
        {:noreply, state}
      end
    end

    defp plan(state), do: Map.get(state, :plan, %{async: true})
  end

  defmodule BothBranchesKeep do
    @moduledoc "Quiet: each branch keeps `from` in the state it returns."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:work, from, state) do
      plan = plan(state)

      if plan.async do
        {:noreply, %{state | waiting: from}}
      else
        {:noreply, %{state | later: from}}
      end
    end

    defp plan(state), do: Map.get(state, :plan, %{async: true})
  end

  defmodule RepliesFromTheStack do
    @moduledoc "Quiet: the reply is sent to the `from` the clause saved across its first call."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:work, from, state) do
      plan = plan(state)
      GenServer.reply(from, plan)
      {:noreply, state}
    end

    defp plan(state), do: Map.get(state, :plan, %{async: true})
  end
end
