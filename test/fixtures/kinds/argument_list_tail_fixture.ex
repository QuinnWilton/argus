defmodule Argus.Test.Fixtures.Kinds.ArgumentListTail do
  @moduledoc """
  A task started by module, function and argument list: the list
  spelled out, or consed onto a tail the function was handed.

  The first runs `run/2`. The second runs `run` of an arity nobody
  here knows: one more than however long the tail is.
  """

  defmodule SpelledList do
    @moduledoc "The task runs `Worker.run/2`: its argument list is two cells."

    alias Argus.Test.Fixtures.Kinds.ArgumentListTail.Worker

    def start(job, extra), do: Task.start(Worker, :run, [job, extra])
  end

  defmodule UnknownTail do
    @moduledoc "The task runs no known function: its argument list ends in a tail handed in."

    alias Argus.Test.Fixtures.Kinds.ArgumentListTail.Worker

    def start(job, extra), do: Task.start(Worker, :run, [job | extra])
  end

  defmodule Worker do
    @moduledoc "What the tasks run."

    def run(_job, _extra), do: :ok
  end
end
