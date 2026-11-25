# Reachability components over hand-written facts:
#
#     mix run examples/contributor/reachability.exs
#
# The rules are an Elixir module (`Herbrand.Rules`), as argus's own are
# under `lib/argus/rules/`. The script links the module with what it
# includes, lowers it, writes the program as the FlowLog text an engine reads, and
# solves it over the facts in `reachability/`.

defmodule Argus.Examples.Reachability do
  @moduledoc """
  An inline helper, a detached spawn and a task the caller waits for: the
  illustrative execution facts in reachability/, not BEAM extraction.
  """

  use Herbrand.Rules

  # An input is `mutable`: the engine keeps its results as the facts change.
  # The fields are named as argus names them, because the components
  # read them by name (`awaits_task(func: f, runs: g)`).
  input call_edge(caller: symbol, callee: symbol)
  input runs_elsewhere(func: symbol, callee: symbol)
  input awaits_task(func: symbol, start: symbol, runs: symbol)

  # The components read the relations above, which this module declares:
  # names resolve over the whole linked program, not module by module.
  include Argus.Rules.Clientlib.Reach

  relation asked(func: symbol, target: symbol)

  facts asked: [
          {"inline_helper", "inline"},
          {"spawned_helper", "spawned"},
          {"awaited_helper", "awaited"}
        ]

  # `component` defines reusable relations and rules; `instance` creates
  # an instance. Backward seed(func, target) finds callers of that
  # function. Each instance has its own seed and reaches relations.
  #
  # argus's `Backward` and `Forward` walk functions (`func_id`). The walks
  # themselves leave their columns' types to the component that extends
  # them, and these facts name functions by plain names, so the example
  # declares walks over names.
  component NamedBackward, extends: BackwardWalk do
    type node :: symbol
    type target :: symbol
  end

  component NamedForward, extends: ForwardWalk do
    type node :: symbol
    type root :: symbol
  end

  instance calls = NamedBackward
  instance own = NamedBackward
  instance held = NamedBackward

  # Each walk follows the edge its instance names. An edge is an inline
  # relation: its rule is written into the walk, and it is no relation of
  # the solved program. argus's own analyses read these two from
  # clientlib/runs_elsewhere.dl and clientlib/staged_processes.dl.
  relation own_stack_edge(func: symbol, callee: symbol), inline: true

  rule own_stack_edge(f, g) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
  end

  rule calls.edge(f, g), do: call_edge(f, g)
  rule own.edge(f, g), do: own_stack_edge(f, g)
  rule held.edge(f, g), do: own_stack_edge(f, g)
  rule held.edge(f, g), do: awaits_task(func: f, runs: g)
  rule calls.seed(f, t), do: asked(f, t)
  rule own.seed(f, t), do: asked(f, t)
  rule held.seed(f, t), do: asked(f, t)

  relation reachable(kind: symbol, target: symbol)
  output reachable
  rule reachable("call", t), do: calls.reaches("entry", t)
  rule reachable("same_process", t), do: own.reaches("entry", t)
  rule reachable("held", t), do: held.reaches("entry", t)

  # Forward root(root_identity, first_function) enumerates reached functions.
  # The root reaches itself.
  instance forward = NamedForward
  rule forward.edge(f, g), do: call_edge(f, g)
  fact forward.root("entry", "entry")

  # An instance's relation is read through a relation of the program's own.
  relation forward_reaches(root: symbol, func: symbol)
  output forward_reaches
  rule forward_reaches(r, f), do: forward.reaches(r, f)
end

out = System.get_env("ARGUS_TUTORIAL_OUT", "tmp/reach")
File.mkdir_p!(out)

# Linking splices the included modules in and puts every named argument
# at its field's position; a rule that does not resolve fails here, at
# its own line. Checking says what an engine would refuse, where it is
# written, and answers the program with its instances made.
# Lowering writes what FlowLog's text has no words for: here the inline
# edges, written into the walks that read them.
{:ok, checked} = Argus.Examples.Reachability |> Herbrand.Link.trace!() |> Herbrand.Check.check()
lowered = Herbrand.Pass.lower(checked, :flowlog)

path = Path.join(out, "reachability.dl")
File.write!(path, Herbrand.FlowLog.Emit.emit(lowered.program))

facts = Path.expand("reachability", __DIR__)

case Argus.FlowLog.run(facts, path, output_dir: out) do
  {:ok, results} ->
    for {relation, rows} <- Enum.sort(results) do
      IO.puts("#{relation}: #{length(rows)} row(s)")
      for row <- rows, do: IO.puts("  " <> Enum.join(row, "\t"))
    end

    expected = [["call", "awaited"], ["call", "inline"], ["call", "spawned"]]

    unless Enum.filter(results["reachable"], &(hd(&1) == "call")) == expected do
      raise "expected call reach to include all three, got: #{inspect(results["reachable"])}"
    end

    IO.puts("Wrote the program and its outputs to #{out}")

  {:error, reason} ->
    raise "the example did not solve: " <> Argus.FlowLog.describe_error(reason)
end
