defmodule Argus.Kinds.RequestReachTest do
  @moduledoc """
  A sink that a request entry reaches through its calls is reported at
  the sink, by sink, reach and entry; the same entry with the safe call,
  or the same sink with no entry that calls it, is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RequestReach, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  for {reported, function, kind, quiet} <- [
        {LiveAtoms, {:intern, 0}, "atom/transitive/live_view", LiveExistingAtoms},
        {LiveCode, {:evaluate, 0}, "code/transitive/live_view", LiveCodeUnreached},
        {PipelineAtoms, {:intern, 0}, "atom/transitive/broadway", PipelineExistingAtoms},
        {PipelineDecodes, {:handle_message, 3}, "deserialization_safe/fed/broadway",
         NotAPipeline},
        {PlugAtoms, {:intern, 0}, "atom/transitive/plug", PlugExistingAtoms},
        {ControllerAtoms, {:intern, 0}, "atom/transitive/controller", ControllerQuiet},
        {ControllerDecodes, {:decode, 0}, "deserialization/transitive/controller",
         ControllerQuiet},
        {WorkerCode, {:evaluate, 0}, "code/transitive/oban_job", WorkerCodeUnreached},
        {ComponentAtoms, {:handle_event, 3}, "atom/fed/live_component", ComponentExistingAtoms},
        {FrameAtoms, {:handle_in, 2}, "atom/fed/websocket", FrameExistingAtoms},
        {FrameAtoms, {:handle_in, 2}, "atom/fed/websocket", NotAWebSock}
      ] do
    test "#{kind}: #{inspect(reported)} and not #{inspect(quiet)}", %{found: found} do
      kind = "sink_reachable/" <> unquote(kind)
      assert_reports(found, Module.concat(Fixture, unquote(reported)), unquote(function), kind)

      # The neighbour may be reported as a sink an exported function
      # reaches; it is not one a request reaches.
      refute_reports(found, Module.concat(Fixture, unquote(quiet)), "sink_reachable")
    end
  end

  test "an evaluation no request reaches is reported as an exported function's, parsing is not",
       %{found: found} do
    assert_reports(found, Fixture.Evaluates, {:run, 0}, "sink_without_request_path/code")
    refute_reports(found, Fixture.Parses)
  end

  test "what the sinks are handed is reported nowhere", %{found: found} do
    refute_reports(found, Fixture.Settings)
  end
end
