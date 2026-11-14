defmodule Argus.Test.Fixtures.TableDecisions do
  @moduledoc """
  One small module for each decision about the tables of calls: code
  that the decision changes the reading of, and beside it code whose
  reading it must leave alone.
  """

  defmodule Reraises do
    @moduledoc """
    A handler that raises again what it caught: with `error/3`, which
    the table counts as it counts `error/1`; and a handler that answers
    instead, which is a catch.
    """

    @doc "Raises the reason again, with the arguments."
    @spec with_arguments(String.t()) :: integer()
    def with_arguments(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error(reason, [text], [])
    end

    @doc "Raises the reason again."
    @spec plain(String.t()) :: integer()
    def plain(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error(reason)
    end

    @doc "Answers a default: the error is caught here."
    @spec swallowed(String.t()) :: integer()
    def swallowed(text) do
      String.to_integer(text)
    catch
      :error, _reason -> 0
    end
  end

  defmodule RaisesWithArguments do
    @moduledoc """
    A GenServer whose handlers end, on one path, in a raise that takes
    its arguments: `error/3` and `nif_error/2`, which raise as
    `error/1` and `nif_error/1` do. A path that ends so hands the
    behaviour no state.
    """

    use GenServer

    @impl true
    def init(_opts), do: {:ok, %{mode: :off, count: 0}}

    @impl true
    def handle_call({:switch, mode}, _from, state) when mode in [:on, :off] do
      {:reply, :ok, %{state | mode: mode}}
    end

    def handle_call(request, _from, state) do
      unsupported(request, state)
    end

    @impl true
    def handle_cast(:tick, state), do: {:noreply, %{state | count: state.count + 1}}
    def handle_cast(request, _state), do: :erlang.nif_error(:not_loaded, [request])

    @impl true
    def handle_info(:reset, state), do: {:noreply, %{state | count: 0}}
    def handle_info(message, _state), do: :erlang.error(:unexpected, [message])

    defp unsupported(request, state), do: :erlang.error(:unsupported, [request, state], [])
  end

  defmodule StubState do
    @moduledoc """
    A gen_statem whose state function ends, for an event it does not
    take, in the stub a NIF's body calls.
    """

    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_opts), do: {:ok, :idle, %{}}

    @doc false
    def idle(:cast, :go, data), do: {:next_state, :busy, data}
    def idle(_type, _event, _data), do: :erlang.nif_error(:not_loaded)

    @doc false
    def busy(:cast, :stop, data), do: {:next_state, :idle, data}
    def busy(_type, _event, _data), do: :erlang.error(:busy)
  end
end
