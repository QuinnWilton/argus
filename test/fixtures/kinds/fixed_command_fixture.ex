defmodule Argus.Test.Fixtures.Kinds.FixedCommand do
  @moduledoc """
  A subprocess a LiveView's event starts with no data of the request's.
  Where its program is a literal or a configured name, the request
  chooses nothing of what runs. Where it is what a configured function
  answers, something does.
  """

  defmodule Live do
    @moduledoc "The LiveView whose events reach the modules below."
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.FixedCommand, as: Command

    def handle_event("configured", _params, socket),
      do: {:noreply, Map.put(socket, :version, Command.Configured.version())}

    def handle_event("answered", _params, socket),
      do: {:noreply, Map.put(socket, :version, Command.Answered.version())}
  end

  defmodule Configured do
    @moduledoc "Quiet: the program is a configured name."
    def version, do: System.cmd(Application.get_env(:argus_fixture, :git, "git"), ["--version"])
  end

  defmodule Answered do
    @moduledoc "Reported: the program is what a configured function answers."
    def version do
      locate = Application.get_env(:argus_fixture, :locate_git)
      System.cmd(locate.(), ["--version"])
    end
  end
end
