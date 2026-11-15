defmodule Argus.Test.Fixtures.Kinds.HandsOff do
  @moduledoc """
  A server that opens a port, or connects an active TLS socket, takes
  the messages it sends, unless it hands it to another process: with
  `Port.connect/2` or `:ssl.controlling_process/2`, called where the
  port is opened, in the function a closure that opens it is written
  in, or by a call that runs the handoff on each of several.
  """

  defmodule KeepsPort do
    @moduledoc "Reported: the port's data arrives here, and no clause takes it."
    use GenServer

    def start_link(command), do: GenServer.start_link(__MODULE__, command)

    @impl true
    def init(command), do: {:ok, Port.open({:spawn, command}, [:binary])}

    @impl true
    def handle_info(:tick, port), do: {:noreply, port}
  end

  defmodule HandsPortOff do
    @moduledoc "Quiet: the port is connected to its owner where it is opened."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init({command, owner}) do
      port = Port.open({:spawn, command}, [:binary])
      Port.connect(port, owner)
      {:ok, owner}
    end

    @impl true
    def handle_info(:tick, owner), do: {:noreply, owner}
  end

  defmodule KeepsPortsOfClosure do
    @moduledoc "Reported: a closure opens the ports, and the server keeps them."
    use GenServer

    def start_link(commands), do: GenServer.start_link(__MODULE__, commands)

    @impl true
    def init(commands) do
      ports = Enum.map(commands, fn command -> Port.open({:spawn, command}, [:binary]) end)
      {:ok, ports}
    end

    @impl true
    def handle_info(:tick, ports), do: {:noreply, ports}
  end

  defmodule OpensInClosure do
    @moduledoc "Quiet: a closure opens the port, and the function it is written in hands it off."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init({commands, owner}) do
      ports = Enum.map(commands, fn command -> Port.open({:spawn, command}, [:binary]) end)
      Enum.each(ports, fn port -> Port.connect(port, owner) end)
      {:ok, owner}
    end

    @impl true
    def handle_info(:tick, owner), do: {:noreply, owner}
  end

  defmodule HandsEachPortOff do
    @moduledoc "Quiet: the handoff is handed by name to a call that runs it on each port."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init({command, owners}) do
      ports = for _owner <- owners, do: Port.open({:spawn, command}, [:binary])
      Enum.zip_with(ports, owners, &Port.connect/2)
      {:ok, owners}
    end

    @impl true
    def handle_info(:tick, owners), do: {:noreply, owners}
  end

  defmodule KeepsTls do
    @moduledoc "Reported: the socket's close arrives here, and no clause takes it."
    use GenServer

    def start_link(host), do: GenServer.start_link(__MODULE__, host)

    @impl true
    def init(host) do
      {:ok, socket} = :ssl.connect(host, 443, active: true)
      {:ok, socket}
    end

    @impl true
    def handle_info({:ssl, _socket, _data}, socket), do: {:noreply, socket}
  end

  defmodule HandsTlsOff do
    @moduledoc "Quiet: the socket is handed to its owner where it is connected."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init({host, owner}) do
      {:ok, socket} = :ssl.connect(host, 443, active: true)
      :ok = :ssl.controlling_process(socket, owner)
      {:ok, owner}
    end

    @impl true
    def handle_info({:ssl, _socket, _data}, owner), do: {:noreply, owner}
  end

  defmodule HandsEachTlsOff do
    @moduledoc "Quiet: the handoff is handed by name to a call that runs it on each socket."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init({host, owners}) do
      sockets =
        for _owner <- owners do
          {:ok, socket} = :ssl.connect(host, 443, active: true)
          socket
        end

      Enum.zip_with(sockets, owners, &:ssl.controlling_process/2)
      {:ok, owners}
    end

    @impl true
    def handle_info({:ssl, _socket, _data}, owners), do: {:noreply, owners}
  end
end
