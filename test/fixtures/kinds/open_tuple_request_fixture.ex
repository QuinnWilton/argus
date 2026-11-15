defmodule Argus.Test.Fixtures.Kinds.OpenTupleRequest do
  @moduledoc """
  A server whose API sends it a tuple no clause names. Distilled from
  Anubis's session server, whose last clauses take a request by its
  shape and hand it on.
  """

  defmodule TakesAnyTuple do
    @moduledoc "Quiet: the last clause takes a tuple of any size."
    use GenServer

    def configure(pid, key, value), do: GenServer.call(pid, {:configure, key, value})

    @impl true
    def init(_arg), do: {:ok, %{}}

    @impl true
    def handle_call({:get, key}, _from, state), do: {:reply, Map.get(state, key), state}

    def handle_call(request, _from, state) when is_tuple(request),
      do: {:reply, run(request), state}

    defp run(request), do: Application.get_env(:argus_fixture, :runner, request)
  end

  defmodule TakesPairs do
    @moduledoc "Reported: the open clause takes a pair, and the API sends three elements."
    use GenServer

    def configure(pid, key, value), do: GenServer.call(pid, {:configure, key, value})

    @impl true
    def init(_arg), do: {:ok, %{}}

    @impl true
    def handle_call({:get, key}, _from, state), do: {:reply, Map.get(state, key), state}

    def handle_call({op, arg}, _from, state) when is_atom(op),
      do: {:reply, run({op, arg}), state}

    defp run(request), do: Application.get_env(:argus_fixture, :runner, request)
  end
end
