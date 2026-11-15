defmodule Argus.Test.Fixtures.Kinds.CapturedCommand do
  @moduledoc """
  A named function the program makes a fun of runs with whatever its
  holder hands it, so its parameter is a caller's input as an exported
  function's is. A compiler-named function (`-runner/0-fun-0-`) is told
  from a named one by its name.
  """

  defmodule Captured do
    @moduledoc "Reported: `&run/1` leaves the module, and its argument is the program run."
    def runner, do: &run/1
    defp run(program), do: System.cmd(program, [])
  end

  defmodule CalledWithLiteral do
    @moduledoc "Quiet: the same private function, only ever called with a literal."
    def start, do: run("ls")
    defp run(program), do: System.cmd(program, [])
  end
end
