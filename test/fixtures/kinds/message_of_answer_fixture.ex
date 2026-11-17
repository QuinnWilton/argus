defmodule Argus.Test.Fixtures.Kinds.MessageOfAnswer do
  @moduledoc """
  A server that sends itself a message it has no clause for: spelled
  where it is sent, and taken out of another call's answer.

  The second is a message nothing here can read. It was once read as a
  literal, the tuple the instruction walk names an element of a call's
  result by, and the server was reported for having no clause for that
  tuple.
  """

  defmodule TimerOfLiteral do
    @moduledoc "Reported: the timer's message is spelled, and no clause takes it."

    use GenServer

    def start_link(conf), do: GenServer.start_link(__MODULE__, conf)

    def init(conf) do
      Process.send_after(self(), :tock, 1_000)
      {:ok, conf}
    end

    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule TimerOfAnswer do
    @moduledoc "Quiet: the timer's message is whatever the configuration holds."

    use GenServer

    def start_link(conf), do: GenServer.start_link(__MODULE__, conf)

    def init(conf) do
      {:ok, message} = Keyword.fetch(conf, :message)
      Process.send_after(self(), message, 1_000)
      {:ok, conf}
    end

    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule SendOfLiteral do
    @moduledoc "Reported: the message sent is spelled, and no clause takes it."

    use GenServer

    def start_link(conf), do: GenServer.start_link(__MODULE__, conf)

    def init(conf) do
      send(self(), {:loaded, :defaults})
      {:ok, conf}
    end

    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule SendOfAnswer do
    @moduledoc "Quiet: the message sent is whatever the configuration holds."

    use GenServer

    def start_link(conf), do: GenServer.start_link(__MODULE__, conf)

    def init(conf) do
      {:ok, message} = Keyword.fetch(conf, :message)
      send(self(), message)
      {:ok, conf}
    end

    def handle_info(:tick, state), do: {:noreply, state}
  end
end
