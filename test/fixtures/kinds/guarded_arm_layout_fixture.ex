defmodule Argus.Test.Fixtures.Kinds.GuardedArmLayout do
  @moduledoc """
  A `try` around a call of a peer that catches `:noproc` and not the
  peer's own stop, the call in an arm that ends by raising.

  The compiler lays an arm that never returns out after the `try_end`,
  so the call is in the try's region and not between `try` and
  `try_end` in the listing.
  """

  defmodule RaisingArm do
    @moduledoc "Reported: the guarded call sits in an arm that throws its answer."

    def ask(mode, peer) do
      try do
        case mode do
          :quiet -> :ok
          _other -> throw(GenServer.call(peer, :stop))
        end
      catch
        :exit, {:noproc, _} -> :down
      end
    end
  end

  defmodule RaisingArmTakesStop do
    @moduledoc "Quiet: the same call, with clauses for the peer's normal stop and its shutdown."

    def ask(mode, peer) do
      try do
        case mode do
          :quiet -> :ok
          _other -> throw(GenServer.call(peer, :stop))
        end
      catch
        :exit, {:noproc, _} -> :down
        :exit, {:normal, _} -> :down
        :exit, {{:shutdown, _}, _} -> :down
      end
    end
  end
end
