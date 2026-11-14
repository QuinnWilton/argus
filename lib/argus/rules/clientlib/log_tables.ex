defmodule Argus.Rules.Clientlib.LogTables do
  @moduledoc """
  The modules and functions that log or print, as facts: what the
  host's walks read to tell a handler that reports a failure from one
  that takes it (`Argus.Extractors.ErrorHandling.Boundary`,
  `Argus.Extractors.CallbackTag.MessageClauses`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both.
  """

  use Herbrand.Rules, library: true

  @doc """
  A module a catch-all clause may hand a message to without taking it:
  one that logs it or prints it. `Kernel.inspect/2` is named in the
  walk on its own.
  """
  relation reporter_module(mod: symbol)

  facts reporter_module: [
          {"Logger"},
          {":logger"},
          {":error_logger"},
          {"IO"},
          {"Inspect"},
          {"Inspect.Algebra"},
          {"String.Chars"},
          {"List.Chars"},
          {":io"},
          {":io_lib"},
          {":unicode"}
        ]

  @doc "A log level, as `:logger` and `Logger` name it."
  relation log_level(name: symbol)

  facts log_level: [
          {"emergency"},
          {"alert"},
          {"critical"},
          {"error"},
          {"warning"},
          {"warn"},
          {"notice"},
          {"info"},
          {"debug"}
        ]

  @doc """
  A function of a logging module that emits a line (and what Elixir's
  `Logger` macros expand to), not one that configures the logger.
  `:logger`'s are `log`, `macro_log` and a function for each
  `log_level`.
  """
  relation log_emit_function(mod: symbol, name: symbol)

  facts log_emit_function: [
          {":error_logger", "error_msg"},
          {":error_logger", "info_msg"},
          {":error_logger", "warning_msg"},
          {":error_logger", "error_report"},
          {":error_logger", "info_report"},
          {":error_logger", "warning_report"},
          {":error_logger", "format"},
          {":logger", "log"},
          {":logger", "macro_log"},
          {":logger", "emergency"},
          {":logger", "alert"},
          {":logger", "critical"},
          {":logger", "error"},
          {":logger", "warning"},
          {":logger", "warn"},
          {":logger", "notice"},
          {":logger", "info"},
          {":logger", "debug"},
          {"Logger", "bare_log"},
          {"Logger", "__do_log__"}
        ]

  @doc """
  The level gate of Elixir's `Logger` macros: it answers the level the
  line is logged at, or `nil` when it is not.
  """
  relation log_gate_api(mod: symbol, name: symbol, arity: number)

  facts log_gate_api: [{"Logger", "__should_log__", 2}]
end
