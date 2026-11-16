defmodule Argus.Test.Fixtures.Kinds.SpecialProcess do
  @moduledoc """
  A special process (`:proc_lib` and `:sys`): the `system_*` functions
  `:sys.handle_system_msg/6` calls back run in the process the module's
  start made, as its loop does. In a module that starts no process they
  are ordinary exports.
  """

  defmodule Looping do
    @moduledoc "Starts its own process, whose loop hands system messages to `:sys`."
    def start_link(arg), do: :proc_lib.start_link(__MODULE__, :init, [self(), arg])

    def init(parent, arg) do
      :proc_lib.init_ack(parent, {:ok, self()})
      loop(parent, :sys.debug_options([]), arg)
    end

    defp loop(parent, debug, state) do
      receive do
        {:system, from, request} ->
          :sys.handle_system_msg(request, from, parent, __MODULE__, debug, state)

        other ->
          loop(parent, debug, [other | state])
      end
    end

    def system_continue(parent, debug, state), do: loop(parent, debug, state)
    def system_terminate(reason, _parent, _debug, _state), do: exit(reason)
    def system_get_state(state), do: {:ok, state}
  end

  defmodule NamedAlike do
    @moduledoc "Beside it: functions of the same names in a module that starts nothing."
    def system_continue(_parent, _debug, state), do: state
    def system_get_state(state), do: {:ok, state}
  end
end
