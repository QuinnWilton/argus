defmodule Argus.Test.Fixtures.Kinds.RemotePidField do
  @moduledoc """
  A pid kept in a field of a term, probed two calls down by a helper
  that reads the field of its parameter. Distilled from Anubis's
  supervised shell, whose cleanup helpers are handed the session's
  state and ask whether the pids it holds are alive.
  """

  defmodule GlobalHolder do
    @moduledoc "Reported: the field holds whatever `:global` names, which may be on another node."
    def check(name) do
      session = %{holder: :global.whereis_name(name), name: name}
      cleanup(session)
    end

    defp cleanup(session), do: stop_if_alive(session)

    defp stop_if_alive(session) do
      if Process.alive?(session.holder), do: Process.exit(session.holder, :shutdown)
    end
  end

  defmodule LocalHolder do
    @moduledoc "Quiet: the same helpers, the field holding a process this function spawned."
    def check(name) do
      session = %{holder: spawn(fn -> :ok end), name: name}
      cleanup(session)
    end

    defp cleanup(session), do: stop_if_alive(session)

    defp stop_if_alive(session) do
      if Process.alive?(session.holder), do: Process.exit(session.holder, :shutdown)
    end
  end
end
