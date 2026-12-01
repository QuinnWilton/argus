defmodule Argus.Rules.Clientlib.ProcessKind do
  @moduledoc """
  Process kinds and mailbox handlers. Requires `Argus.Rules.Clientlib.Imports`,
  `Argus.Rules.Clientlib.Behaviours` and `Argus.Rules.Clientlib.Callbacks`, all included by
  `Argus.Rules.Clientlib.Otp`. Analyses that need gen_statem state-function entries also include
  `Argus.Rules.Clientlib.ProcessStatem`, which reads statem_event_clause.
  """

  use Herbrand.Rules

  @doc "A module that runs as a process (`Argus.Rules.Clientlib.Callbacks`)."
  relation process_module(mod: module_name)

  rule process_module(mod), do: process_behaviour_module(mod)

  @doc """
  Modules implementing any behaviour contract, including processes, plugs, types and
  workers.
  """
  relation behaviour_module(mod: module_name)

  rule behaviour_module(mod), do: behaves_as(mod: mod)

  @doc "Defines handle_info at any arity."
  relation has_handle_info(mod: module_name)

  rule has_handle_info(mod), do: function_def(mod: mod, name: "handle_info")

  @doc """
  A handle_info/2 with no catch-all: a message no clause matches is a
  FunctionClauseError, not the default log-and-continue.
  """
  relation partial_handle_info(mod: module_name, func: func_id)

  rule partial_handle_info(mod, func) do
    callback_function(mod, "handle_info", func)
    not callback_total(func, "handle_info")
  end

  @doc "Some clause of the handle_info/2 compares :EXIT: it takes some exits."
  relation takes_some_exits(handler: func_id)

  rule takes_some_exits(h), do: callback_tag(h, "handle_info", ":EXIT")

  # Server execution scopes
  # `server_side`: same-module code on the server's own stack.
  # `RunsInServer`: same-process code in any module, seeded by relevant functions.
  # Both start from process_entry. Client APIs run in their callers and are not
  # automatically server code; detached monitors belong to their new process even when
  # detached effects are server-caused.
  instance server_reach = Forward[root: module_name],
    edge: same_module_own_stack_edge,
    root: process_entry

  relation server_side(mod: module_name, func: func_id)

  rule server_side(mod, func), do: server_reach.reaches(mod, func)

  # The seeded function runs on a started server's stack, in any module. Exclude logging
  # and telemetry paths (side_call). Requires staged points-to facts via
  # Argus.Rules.Clientlib.StagedProcesses or Argus.Rules.Clientlib.Otp.
  component RunsInServer do
    relation seed(func: func_id)
    relation runs(mod: module_name, func: func_id)

    instance walk = Backward[target: func_id]

    rule walk.edge(f, g) do
      own_stack_edge(f, g)
      not side_call(f, g)
    end

    rule walk.seed(f, f), do: seed(f)

    rule runs(m, f) do
      process_entry(m, c)
      walk.reaches(c, f)
      server_process(mod: {:mod, m})
    end
  end
end
