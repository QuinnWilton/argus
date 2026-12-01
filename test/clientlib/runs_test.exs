defmodule Argus.Clientlib.RunsTest.Rules do
  @moduledoc "The :timeout messages a process sends itself, by the function that arms them."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.Runs

  relation timeout(func: func_id)
  output timeout
  rule timeout(f), do: self_message(func: f, kind: "info", tag: {:tag, ":timeout"})
end

defmodule Argus.Clientlib.RunsTest do
  @moduledoc """
  clientlib/runs.dl's messages a process sends itself, solved over
  fixtures and read directly: what the once/again split and the mailbox
  rules take as the process's own messages.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline
  alias Argus.Test.Files
  alias Argus.Test.Fixtures, as: F
  alias Argus.Test.Soundness.Runs, as: R

  @modules [R.TimeoutAgain, F.StatemDataFromArgs, F.MyEventHandler]

  setup_all do
    dir = Files.tmp_dir!("argus_runs")
    facts = Path.join(dir, "facts")
    {:ok, _} = Pipeline.run(@modules, facts, extractors: Argus.Analyses.Mailbox.extractors())
    Argus.Test.Stages.derive!(facts)

    {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts)
    %{timeouts: results["timeout"] |> Enum.map(&hd/1) |> Enum.sort()}
  end

  # gen_server's {:ok, state, ms} and {:noreply, state, ms} arm its idle
  # timeout. A gen_statem's {ok, State, Data} with Data its argument, and a
  # gen_event handler's {ok, Reply, State}, are the same three-element :ok
  # tuple, which the OTP extractor reads alike, and arm none.
  test "the :timeout a gen_server's idle timeout sends, and only it", %{timeouts: timeouts} do
    assert timeouts == [
             inspect(R.TimeoutAgain) <> ":handle_cast/2",
             inspect(R.TimeoutAgain) <> ":init/1"
           ]
  end
end
