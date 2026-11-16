defmodule Argus.Rules.Arguments do
  @moduledoc """
  The arguments stage: what the argument facts say of each call.

  The host says what every call is handed (`Argus.Schema.Arguments`) and
  names no analysis. This program joins those facts with the tables of
  calls and derives what the analyses read: the calls argus knows by
  name, what each call hands its callee, what each does by the effect
  model, the calls that act on a process or a socket. The analyses take
  the result as facts (the relations are declared once for both, in
  `Argus.Rules.Staged.Arguments`).

  It is a stage of its own, beside stage 0 and reading none of its
  outputs, because the two move with different edits. An edit that
  moves what a call is handed and none of stage 0's inputs solves this
  stage and not stage 0, nor any program that reads only the call
  graph; an edit that moves only what the call graph is derived from
  solves stage 0 and not this one. Both read the calls themselves, so
  an edit that moves a call solves both. Its outputs are as stable as
  stage 0's are: a solve that derives the same rows writes the same
  files, and a memoizing driver stops there.

  Outputs are written as `.facts`, as stage 0's are.
  """

  use Herbrand.Rules

  include Argus.Rules.Base
  include Argus.Rules.Layer2
  include Argus.Rules.Staged.Arguments

  # Each staged relation is declared, with what it means, in
  # Argus.Rules.Staged.Arguments; its rules are in the modules included
  # here and its output is here.

  # The calls argus knows by name: every call joined with the tables of
  # calls, its arguments read off the argument facts.
  include Argus.Rules.Clientlib.ApiCalls

  output sync_call, file: "sync_call.facts"
  output sync_call_timeout, file: "sync_call_timeout.facts"
  output sync_call_site, file: "sync_call_site.facts"
  output async_cast, file: "async_cast.facts"
  output async_cast_site, file: "async_cast_site.facts"
  output supervisor_call, file: "supervisor_call.facts"
  output unsafe_atom_creation, file: "unsafe_atom_creation.facts"
  output unsafe_deserialization, file: "unsafe_deserialization.facts"
  output unsafe_decompression, file: "unsafe_decompression.facts"
  output code_execution, file: "code_execution.facts"
  output rpc_call, file: "rpc_call.facts"
  output rpc_target, file: "rpc_target.facts"
  output rpc_timeout_param, file: "rpc_timeout_param.facts"
  output rpc_arity, file: "rpc_arity.facts"
  output rpc_callee, file: "rpc_callee.facts"
  output rpc_mfa_param, file: "rpc_mfa_param.facts"
  output global_register, file: "global_register.facts"
  output global_operation, file: "global_operation.facts"
  output node_operation, file: "node_operation.facts"
  output distributed_store_operation, file: "distributed_store_operation.facts"
  output call_imprecision, file: "call_imprecision.facts"
  output call_tag, file: "call_tag.facts"
  output call_tag_arity, file: "call_tag_arity.facts"

  # What each call hands its callee, by caller and callee.
  include Argus.Rules.Clientlib.CallArguments

  output call_arg, file: "call_arg.facts"
  output call_arg_forward, file: "call_arg_forward.facts"
  output call_arg_field, file: "call_arg_field.facts"
  output call_arg_element, file: "call_arg_element.facts"
  output call_arg_tuple, file: "call_arg_tuple.facts"
  output mfa_arg, file: "mfa_arg.facts"
  output infinity_arg, file: "infinity_arg.facts"

  # What each call does, by the effect model.
  include Argus.Rules.Clientlib.EffectCalls

  output impure_call, file: "impure_call.facts"
  output protocol_dispatch, file: "protocol_dispatch.facts"
  output unknown_call, file: "unknown_call.facts"
  output dispatch_call, file: "dispatch_call.facts"

  # The calls that act on a process.
  include Argus.Rules.Clientlib.ProcessCalls

  output trap_exit, file: "trap_exit.facts"
  output untrap_exit, file: "untrap_exit.facts"
  output trap_flag_unread, file: "trap_flag_unread.facts"
  output exit_call, file: "exit_call.facts"
  output exit_reason, file: "exit_reason.facts"
  output process_link, file: "process_link.facts"
  output started_as, file: "started_as.facts"
  output monitor_call, file: "monitor_call.facts"
  output monitor_type, file: "monitor_type.facts"

  include Argus.Rules.Clientlib.SocketCalls

  output socket_active, file: "socket_active.facts"
  output socket_options_arg, file: "socket_options_arg.facts"
  output socket_wait, file: "socket_wait.facts"

  # The tables of calls that host code alone asks today: no rule here
  # reads them, and FlowLog prunes them from the program. They stand
  # with the tables the rules join so that each has one source, and so
  # that a rule which comes to ask the same question reads the same
  # facts.
  include Argus.Rules.Clientlib.RaiseTables
  include Argus.Rules.Clientlib.RowReads
  include Argus.Rules.Clientlib.StartTables
  include Argus.Rules.Clientlib.KeyedReads
  include Argus.Rules.Clientlib.CallbackTables
  include Argus.Rules.Clientlib.PropagatorTables
  include Argus.Rules.Clientlib.ProcessTables
  include Argus.Rules.Clientlib.HandleTables
  include Argus.Rules.Clientlib.TlsTables
  include Argus.Rules.Clientlib.FileTables
  include Argus.Rules.Clientlib.ConfigTables
  include Argus.Rules.Clientlib.MessageTables
  include Argus.Rules.Clientlib.LogTables
  include Argus.Rules.Clientlib.SqlTables
  include Argus.Rules.Clientlib.CryptoTables
  include Argus.Rules.Clientlib.SupervisorOptions
  include Argus.Rules.Clientlib.StatemTables
  include Argus.Rules.Clientlib.StoreTables
  include Argus.Rules.Clientlib.ToolingTables
  include Argus.Rules.Clientlib.CommandTables
end
