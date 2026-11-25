defmodule Argus.Apis do
  @moduledoc """
  What host code asks of the tables of calls: whether a call is a sink,
  a synchronous call, a call that runs a fun on each element.

  The tables are data, the facts of `Argus.Rules.Clientlib.ApiTables`,
  which the rules of the arguments stage join with every call
  (`Argus.Rules.Clientlib.ApiCalls`). The clauses here are generated
  from the same facts when argus is compiled, so an extractor that
  follows a value to a sink and a rule that reports the sink read one
  list of calls.
  """

  alias Argus.Extractor.CallSites

  table = Argus.Tables.rows(Argus.Rules.Clientlib.ApiTables)
  pattern = &Argus.Tables.call_pattern/1

  atom_sinks = Enum.map(table["atom_creation_api"], pattern)
  decoders = Enum.map(table["deserialization_api"], pattern)

  sinks =
    Enum.uniq(
      atom_sinks ++
        decoders ++
        Enum.map(table["decompression_api"], pattern) ++
        Enum.map(table["code_execution_api"], pattern)
    )

  # The sinks whose rows read no argument: the ones a higher-order call
  # runs on each element are reported at that call, whose registers are
  # its own and not the sink's. A source that is harmless when literal
  # is one of them: an element is no literal.
  element_sinks =
    Enum.uniq(
      atom_sinks ++
        for(
          [_m, _n, _a, safety] = row <- table["deserialization_api"],
          safety != "options",
          do: pattern.(row)
        ) ++
        Enum.map(table["decompression_api"], pattern) ++
        for(
          [_m, _n, _a, unless] = row <- table["code_execution_api"],
          unless in ["always", "literal_source"],
          do: pattern.(row)
        )
    )

  @doc """
  Whether a concrete `{mod, fun, arity}` is an unsafe-input sink: atom
  creation, deserialization, one-shot decompression or code execution.
  """
  @spec sink?({module(), atom(), arity()}) :: boolean()
  for call <- sinks do
    def sink?(unquote(call)), do: true
  end

  def sink?({_mod, _fun, _arity}), do: false

  @doc """
  Whether a concrete `{mod, fun, arity}` creates atoms. Its risk depends
  on the number of possible argument values, rather than their contents.
  """
  @spec atom_sink?({module(), atom(), arity()}) :: boolean()
  for call <- atom_sinks do
    def atom_sink?(unquote(call)), do: true
  end

  def atom_sink?({_mod, _fun, _arity}), do: false

  @doc """
  Whether a concrete `{mod, fun, arity}` decodes the external term format
  its first argument holds (`unsafe_deserialization`'s calls).
  """
  @spec deserialization_sink?({module(), atom(), arity()}) :: boolean()
  for call <- decoders do
    def deserialization_sink?(unquote(call)), do: true
  end

  def deserialization_sink?({_mod, _fun, _arity}), do: false

  @doc """
  Whether a concrete `{mod, fun, arity}` decodes the external term format
  and validates nothing of what it decodes: the rows of
  `deserialization_api` that are not `validated`. What such a call
  returns is whatever the bytes said.
  """
  @spec raw_decoder?({module(), atom(), arity()}) :: boolean()
  for [_m, _n, _a, safety] = row <- table["deserialization_api"], safety != "validated" do
    def raw_decoder?(unquote(pattern.(row))), do: true
  end

  def raw_decoder?({_mod, _fun, _arity}), do: false

  @doc """
  The decoders whose allocation the host bounds (`allocation_decoder_api`),
  each with the name a finding calls it by: `Mod.fun/arity`.
  """
  @spec allocation_decoders() :: %{mfa() => String.t()}
  def allocation_decoders do
    unquote(
      Macro.escape(
        Map.new(table["allocation_decoder_api"], fn row ->
          {mod, fun, arity} = call = Argus.Tables.call(row)
          {call, "#{inspect(mod)}.#{fun}/#{arity}"}
        end)
      )
    )
  end

  @doc """
  Whether a concrete `{mod, fun, arity}` is a sink whose facts read none
  of its arguments' values: not one that a literal command or a literal
  template makes harmless.
  """
  @spec element_sink?({module(), atom(), arity()}) :: boolean()
  for call <- element_sinks do
    def element_sink?(unquote(call)), do: true
  end

  def element_sink?({_mod, _fun, _arity}), do: false

  @doc """
  The module's higher-order calls that run a sink on each element
  (`Enum.map(names, &String.to_atom/1)`), each as a call site of the sink
  (`Argus.Extractor.CallSites.element_sites/1`): its `mfa` the sink's,
  `element` the register its one argument reads. Only an
  `element_sink?/1`.
  """
  @spec element_sink_sites(map()) :: [map()]
  def element_sink_sites(module_data) do
    for site <- CallSites.element_sites(module_data), element_sink?(site.mfa), do: site
  end

  @doc """
  Whether a concrete `{mod, fun, arity}` is a synchronous call (`:call`) or
  an asynchronous cast (`:cast`) to the process its first argument names,
  from the tables `sync_call` and `async_cast` come from; `nil`
  otherwise. `multi_call` is left out: its first argument is nodes.
  """
  @spec process_call_kind({module(), atom(), arity()}) :: :call | :cast | nil
  for [_m, name | _columns] = row <- table["sync_call_api"], name != "multi_call" do
    def process_call_kind(unquote(pattern.(row))), do: :call
  end

  for call <- Enum.map(table["async_cast_api"], pattern) do
    def process_call_kind(unquote(call)), do: :cast
  end

  def process_call_kind({_mod, _fun, _arity}), do: nil

  @doc """
  Whether a concrete `{mod, fun, arity}` runs a program that is code
  execution unless host code shows the program fixed
  (`Argus.Extractor.Commands`): the `static_command` rows of
  `code_execution_api`.
  """
  @spec command_call?({module(), atom(), arity()}) :: boolean()
  for [_m, _n, _a, "static_command"] = row <- table["code_execution_api"] do
    def command_call?(unquote(pattern.(row))), do: true
  end

  def command_call?({_mod, _fun, _arity}), do: false

  @doc """
  The argument of a concrete `{mod, fun, arity}` that holds a list of
  nodes, for the `:global` operations that take one
  (`global_operation_api`), or `nil`.
  """
  @spec node_list_position({module(), atom(), arity()}) :: non_neg_integer() | nil
  for [_m, _n, _a, _operation, _retries, _default, nodes, _nodes_default] = row <-
        table["global_operation_api"],
      nodes >= 0 do
    def node_list_position(unquote(pattern.(row))), do: unquote(nodes)
  end

  def node_list_position({_mod, _fun, _arity}), do: nil

  @doc """
  The collection and fun positions of a higher-order call that runs its
  fun on each element of its collection, the element as the fun's first
  parameter (`element_call_api`).
  """
  @spec element_call(mfa()) :: {:ok, {non_neg_integer(), non_neg_integer()}} | :error
  for [_m, _n, _a, collection, fun] = row <- table["element_call_api"] do
    def element_call(unquote(pattern.(row))), do: {:ok, {unquote(collection), unquote(fun)}}
  end

  def element_call({_mod, _fun, _arity}), do: :error

  @doc """
  Whether a concrete `{mod, fun, arity}` sets a flag of the calling
  process or sends an exit signal (`process_flag_api`, `exit_api`): a
  call made for what it does, whose result is no answer to check.
  """
  @spec process_signal?({module(), atom(), arity()}) :: boolean()
  for row <- table["process_flag_api"] ++ table["exit_api"] do
    def process_signal?(unquote(pattern.(row))), do: true
  end

  def process_signal?({_mod, _fun, _arity}), do: false

  @doc """
  The argument of a concrete `{mod, fun, arity}` that names what the
  call monitors, for the calls that take a monitor (`monitor_api`), or
  `nil`.
  """
  @spec monitor_target({module(), atom(), arity()}) :: non_neg_integer() | nil
  for [_m, _n, _a, target, _type, _options] = row <- table["monitor_api"] do
    def monitor_target(unquote(pattern.(row))), do: unquote(target)
  end

  def monitor_target({_mod, _fun, _arity}), do: nil

  @doc """
  The argument of a concrete `{mod, fun, arity}` that holds a monitor's
  options, for the calls that take a monitor with options
  (`monitor_api`), or `nil`: the call takes none, or is no monitor.
  """
  @spec monitor_options({module(), atom(), arity()}) :: non_neg_integer() | nil
  for [_m, _n, _a, _target, _type, options] = row <- table["monitor_api"], options >= 0 do
    def monitor_options(unquote(pattern.(row))), do: unquote(options)
  end

  def monitor_options({_mod, _fun, _arity}), do: nil

  @doc """
  Whether a concrete `{mod, fun, arity}` takes a monitor, with options
  or without (`monitor_api`).
  """
  @spec monitor?({module(), atom(), arity()}) :: boolean()
  for row <- table["monitor_api"] do
    def monitor?(unquote(pattern.(row))), do: true
  end

  def monitor?({_mod, _fun, _arity}), do: false

  @doc """
  Whether a concrete `{mod, fun, arity}` is a remote procedure call
  (`rpc_api`): the host follows its result to how the caller treats
  it.
  """
  @spec rpc_result?({module(), atom(), arity()}) :: boolean()
  for row <- table["rpc_api"] do
    def rpc_result?(unquote(pattern.(row))), do: true
  end

  def rpc_result?({_mod, _fun, _arity}), do: false

  @doc """
  Whether a concrete `{mod, fun, arity}` is a synchronous call that
  returns what the server's `handle_call/3` replies (`reply_call_api`).
  """
  @spec reply_call?({module(), atom(), arity()}) :: boolean()
  for row <- table["reply_call_api"] do
    def reply_call?(unquote(pattern.(row))), do: true
  end

  def reply_call?({_mod, _fun, _arity}), do: false

  @doc """
  Whether a concrete `{mod, fun, arity}` is a call whose failure
  arrives as an exit or an error that a handler around it is expected
  to classify: a synchronous call or a remote procedure call
  (`sync_call_api`, `rpc_api`). The calls a `try` guards that are
  recorded (`try_call`).
  """
  @spec guarded_call?({module(), atom(), arity()}) :: boolean()
  for row <- table["sync_call_api"] ++ table["rpc_api"] do
    def guarded_call?(unquote(pattern.(row))), do: true
  end

  def guarded_call?({_mod, _fun, _arity}), do: false
end
