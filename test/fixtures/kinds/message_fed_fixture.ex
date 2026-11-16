defmodule Argus.Test.Fixtures.Kinds.MessageFed do
  @moduledoc """
  A server that evaluates, or runs, what a message holds. Where the
  module's client function puts its caller's argument in the message,
  the program's users decide what runs. Where the client spells the
  message itself, they do not.
  """

  defmodule EvaluatesCallers do
    @moduledoc "Reported as fed by a caller: `run/1` sends its argument to be evaluated."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
    def run(script), do: GenServer.call(__MODULE__, {:eval, script})

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call({:eval, script}, _from, state) do
      {result, _binding} = Code.eval_string(script)
      {:reply, result, state}
    end
  end

  defmodule EvaluatesItsOwn do
    @moduledoc "Not fed by a caller: `run/0` sends a script the module spells."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
    def run, do: GenServer.call(__MODULE__, {:eval, "1 + 1"})

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call({:eval, script}, _from, state) do
      {result, _binding} = Code.eval_string(script)
      {:reply, result, state}
    end
  end

  defmodule RunsCallers do
    @moduledoc "Reported as fed by a caller: `run/1` casts the program to run."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
    def run(program), do: GenServer.cast(__MODULE__, {:run, program})

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_cast({:run, program}, state) do
      System.cmd(program, [])
      {:noreply, state}
    end
  end

  defmodule RunsItsOwn do
    @moduledoc "Not fed by a caller: `run/0` casts a program the module spells."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
    def run, do: GenServer.cast(__MODULE__, {:run, "uptime"})

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_cast({:run, program}, state) do
      System.cmd(program, [])
      {:noreply, state}
    end
  end
end
