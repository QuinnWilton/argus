defmodule Argus.Test.Fixtures.Kinds.LookupCaught do
  @moduledoc """
  A `Process.whereis/1` whose answer is used with no test against
  `nil`, where the use is a call to the process, or goes where the code
  does not show: what the handler around it must take for a name
  nothing has registered to be harmless.
  """

  defmodule CallCatchingExit do
    @moduledoc "Quiet: a call to no process exits, and the exit is caught."
    def ask do
      GenServer.call(Process.whereis(:lookup_caught_exit), :ping)
    catch
      :exit, _ -> :down
    end
  end

  defmodule CallRescuingError do
    @moduledoc "Reported: a rescue of the `ArgumentError` takes no exit."
    def ask do
      GenServer.call(Process.whereis(:lookup_caught_error), :ping)
    rescue
      ArgumentError -> :down
    end
  end

  defmodule ReturnedCatchingBoth do
    @moduledoc """
    Quiet: the answer is handed back to callers out of view through a
    function that takes both a `badarg` and an exit around it.
    """
    def find do
      Process.whereis(:lookup_caught_both)
    rescue
      ArgumentError -> nil
    catch
      :exit, _ -> nil
    end
  end

  defmodule ReturnedCatchingExit do
    @moduledoc "Reported: handed back the same way, with only the exit taken."
    def find do
      Process.whereis(:lookup_caught_one)
    catch
      :exit, _ -> nil
    end
  end
end
