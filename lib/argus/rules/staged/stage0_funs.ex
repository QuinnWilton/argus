defmodule Argus.Rules.Staged.Stage0Funs do
  @moduledoc """
  The relations stage 0 publishes about funs (`Argus.Rules.Stage0`),
  each declared once for the stage and for its readers, as
  `Argus.Rules.Staged.Stage0` declares the call graph.

  They are a module of their own for one reason. FlowLog lists a
  program's inputs in the order they are declared, and that order is
  part of the plan each program is pinned to
  (`test/herbrand/plan_pins.exs`). The analyses have always declared
  these two after the values stage's relations
  (`Argus.Rules.Clientlib.Imports`), so they are included after them.
  Fold them into `Argus.Rules.Staged.Stage0` when the plans are next
  recorded.
  """

  use Herbrand.Rules

  @doc """
  Which function each call a fun is handed to calls (fun_handed names
  the call by its instruction): the caller, the fun, and the callee
  (`mod:func/arity`: `Enum:each/2`, `:telemetry:attach/4`, a local
  helper). runs_elsewhere asks it whether that call runs the fun on the
  caller's stack, starts a process on it or keeps it for later. Staged,
  so the analyses read neither remote_call nor local_call for it.
  """
  relation fun_handed_to(caller: func_id, fun: func_id, callee: symbol), shared: true

  @doc """
  The funs a function builds with make_fun3: a closure, or a local
  capture (`&helper/1`), which names the function itself rather than a
  `-fun-N-` lambda. Their call-graph edges are call_edge's; staged apart
  so runs_elsewhere can tell a fun func builds from a call it makes
  without reading closure_def, and as stable as call_edge.
  """
  relation fun_built(caller: func_id, fun: func_id), shared: true
end
