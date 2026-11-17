defmodule Argus.Test.Fixtures.Kinds.ReadAfterAck do
  @moduledoc """
  A server `:proc_lib.start_link/3` starts that reads its socket with
  no timeout in `init/1`: before it acknowledges its start, and after.

  Before the acknowledgement the read holds the starter. After it the
  start has returned, and the read is the running server's.
  """

  defmodule ReadsBeforeAck do
    @moduledoc "Reported: the start waits on the socket, with no timeout."

    use GenServer

    def start_link(sock), do: :proc_lib.start_link(__MODULE__, :init, [sock])

    @impl true
    def init(sock) do
      {:ok, hello} = :gen_tcp.recv(sock, 0)
      :proc_lib.init_ack({:ok, self()})
      :gen_server.enter_loop(__MODULE__, [], {sock, hello})
    end
  end

  defmodule ReadsAfterAck do
    @moduledoc "Quiet: the read comes after the acknowledgement."

    use GenServer

    def start_link(sock), do: :proc_lib.start_link(__MODULE__, :init, [sock])

    @impl true
    def init(sock) do
      :proc_lib.init_ack({:ok, self()})
      {:ok, hello} = :gen_tcp.recv(sock, 0)
      :gen_server.enter_loop(__MODULE__, [], {sock, hello})
    end
  end
end
