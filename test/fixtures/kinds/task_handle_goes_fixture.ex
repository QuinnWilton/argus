defmodule Argus.Test.Fixtures.Kinds.TaskHandleGoes do
  @moduledoc """
  A linked task nothing awaits, by where its handle goes. Where every
  use is in view and none collects it, the task is never awaited. Where
  the handle goes somewhere value flow does not follow (a function the
  program does not define, a read of the map holding it under a key
  the code does not show, a server's reply), whether it is collected
  is not known.
  """

  defmodule HandedToOwnHelper do
    @moduledoc "Reported: the handle goes to a function of the module that drops it."
    def run(x), do: note(Task.async(fn -> x end))

    defp note(_task), do: :ok
  end

  defmodule HandedOutOfTheProgram do
    @moduledoc "Quiet: the handle goes to a function of a module the program does not define."
    @compile {:no_warn_undefined, :job_board}

    def run(x), do: :job_board.post(Task.async(fn -> x end))
  end

  defmodule ReadByItsKey do
    @moduledoc "Reported: a helper reads the handle back by the key it was put under, and drops it."
    def run(x) do
      _ = pick(build(x))
      :ok
    end

    defp build(x), do: %{job: Task.async(fn -> x end), label: x}
    defp pick(jobs), do: Map.get(jobs, :job)
  end

  defmodule ReadByAnyKey do
    @moduledoc "Quiet: a helper reads the map by a key its caller chooses, so what it answers is not followed."
    def run(x, key) do
      _ = pick(build(x), key)
      :ok
    end

    defp build(x), do: %{job: Task.async(fn -> x end), label: x}
    defp pick(jobs, key), do: Map.get(jobs, key)
  end

  defmodule KeptInState do
    @moduledoc "Reported: the server keeps the handle in its state, and no callback collects it."
    use GenServer

    @impl true
    def init(x), do: {:ok, %{task: nil, x: x}}

    @impl true
    def handle_call(:start, _from, state),
      do: {:reply, :ok, %{state | task: Task.async(fn -> state.x end)}}
  end

  defmodule AnsweredInReply do
    @moduledoc "Quiet: the server answers the handle to its caller."
    use GenServer

    @impl true
    def init(x), do: {:ok, %{x: x}}

    @impl true
    def handle_call(:start, _from, state),
      do: {:reply, Task.async(fn -> state.x end), state}
  end
end
