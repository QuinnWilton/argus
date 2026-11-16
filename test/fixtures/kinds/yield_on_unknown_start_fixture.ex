defmodule Argus.Test.Fixtures.Kinds.YieldOnUnknownStart do
  @moduledoc """
  A yield on a linked task whose caller expects it to report a crash,
  which the link delivers first. Where the task's body is in view and
  nothing in it can fail, no crash comes. Where the start is one whose
  body is not read (the form of `Task.Supervisor.async` that takes
  options after the arguments), the task may fail.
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

  defmodule BodyNotRead do
    @moduledoc "Reported: the start's function is named with options after it, and is not read."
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
end
