defmodule Argus.Test.Fixtures.Kinds.YieldOnUnknownStart do
  @moduledoc """
  A yield on a linked task whose caller expects it to report a crash,
  which the link delivers first. Where the task's body is in view and
  nothing in it can fail, no crash comes, whichever form of
  `Task.Supervisor.async` starts it (a closure, or a module, a function
  and arguments with options after them). Where the start names a
  function that is not in view, the task may fail.
  """

  defmodule BodyCannotFail do
    @moduledoc "Quiet: the task only sends and receives."
    def stop(sup, pid) do
      task =
        Task.Supervisor.async(sup, fn ->
          send(pid, {:stop, self()})

          receive do
            reply -> reply
          end
        end)

      case Task.yield(task, 5_000) || Task.shutdown(task) do
        nil -> {:ok, :killed}
        {:exit, reason} -> {:error, reason}
        other -> other
      end
    end
  end

  defmodule OptionsAfterArguments do
    @moduledoc "Quiet: the start's function is named with options after it, and only sends and receives."
    def stop(sup, pid) do
      task = Task.Supervisor.async(sup, __MODULE__, :ask, [pid], shutdown: 1_000)

      case Task.yield(task, 5_000) || Task.shutdown(task) do
        nil -> {:ok, :killed}
        {:exit, reason} -> {:error, reason}
        other -> other
      end
    end

    def ask(pid) do
      send(pid, {:stop, self()})

      receive do
        reply -> reply
      end
    end
  end

  defmodule BodyNotRead do
    @moduledoc "Reported: the start runs a function of a module it is handed, which is not read."
    def stop(sup, pid, module) do
      task = Task.Supervisor.async(sup, module, :ask, [pid], shutdown: 1_000)

      case Task.yield(task, 5_000) || Task.shutdown(task) do
        nil -> {:ok, :killed}
        {:exit, reason} -> {:error, reason}
        other -> other
      end
    end
  end
end
