defmodule Argus.Extractors.ParamFlow.Propagators do
  @moduledoc false

  # The calls whose result carries their argument's data.
  #
  # A call's result is derived from a parameter only when the callee is
  # known to hand the argument's data through: a decoder, an accessor, a
  # string or collection operation. Everything else — a database read, a
  # process call, a size, a boolean — yields a result the extractor treats
  # as fresh. Same-module helpers and supported callback returns use their
  # actual return summaries in `ParamFlow.Returns`, separately from this
  # table. Missing an entry therefore costs a finding, not a false one.
  #
  # Callees are spelled as the bytecode spells them: `Kernel.to_string/1`
  # is `String.Chars.to_string/1`, `conn.params` outside a pattern is
  # `:elixir_erl_pass.no_parens_remote/2`, and `Map.get/2` in a pipeline is
  # often `:maps.get/2` after inlining.

  @typedoc "The argument positions whose data reaches the result."
  @type positions :: [non_neg_integer()]

  # {module, functions, arities, positions}: `:any` matches every function
  # of the module or every arity of the function. The positions are the
  # OTP and Elixir signatures' — `:maps.get(Key, Map)` carries its map,
  # position 1 — and `Argus.Extractors.ParamFlow.PropagatorsTest` checks
  # every entry against the documented argument names.
  @spec_table Argus.PropagatorTable.propagators()

  # The enumerations that pair each element with its position: {the
  # counter's field in each pair, the argument positions that must be
  # integer literals}. The counter starts at the offset and steps by the
  # step, both literals, so it is made of no argument's data. A fun in
  # Enum.with_index/2's offset position makes the elements its results
  # instead, which is why the offset must be a literal.
  @counted_calls Argus.PropagatorTable.counted_calls()

  @doc """
  The collection and fun positions of a higher-order call that runs its
  fun on each element of its collection, the element as the fun's first
  parameter.
  """
  @spec element_call(mfa()) :: {:ok, {non_neg_integer(), non_neg_integer()}} | :error
  defdelegate element_call(mfa), to: Argus.Extractor.CallSites

  @doc """
  For an enumeration pairing each element with a counter
  (`Enum.with_index/1,2`, `Stream.with_index/1,2`, `:lists.enumerate/1,2,3`):
  the counter's field in each pair, and the argument positions that must
  hold integer literals for it to be one.
  """
  @spec counted_call(mfa()) :: {:ok, {non_neg_integer(), [non_neg_integer()]}} | :error
  def counted_call(mfa), do: Map.fetch(@counted_calls, mfa)

  @doc """
  The table: `{module, functions, arities, positions}`, where `functions`
  and `arities` are lists or `:any`.
  """
  @spec entries() :: [Argus.PropagatorTable.entry()]
  def entries, do: @spec_table

  # `element/2` and `hd/1` and friends compile to BIF instructions rather
  # than calls, with their operands in the signature's order.
  @bifs Argus.PropagatorTable.bifs()

  # Indexed as the facts spell the callee: an inspected module and a
  # function name, both strings.
  @by_callee Enum.reduce(@spec_table, %{}, fn {mod, funs, arities, positions}, acc ->
               Enum.reduce(List.wrap(funs), acc, fn fun, inner ->
                 Map.update(
                   inner,
                   {inspect(mod), to_string(fun)},
                   [{arities, positions}],
                   &(&1 ++ [{arities, positions}])
                 )
               end)
             end)

  @doc """
  The argument positions of `mod.fun/arity` whose data reaches its result,
  or `nil` when the call is not a propagator. `mod` and `fun` are the
  strings the `remote_call` fact carries.
  """
  @spec positions(String.t(), String.t(), non_neg_integer()) :: positions() | nil
  def positions(mod, fun, arity) do
    entries = Map.get(@by_callee, {mod, fun}, []) ++ Map.get(@by_callee, {mod, "any"}, [])

    entries
    |> Enum.filter(fn {arities, _positions} -> arity_matches?(arities, arity) end)
    |> Enum.flat_map(fn {_arities, positions} -> positions end)
    |> Enum.filter(&(&1 < arity))
    |> case do
      [] -> nil
      positions -> Enum.uniq(positions)
    end
  end

  @doc """
  The operand positions of the `:erlang` BIF `fun`/`arity` whose data
  reaches its result — `map_get(Key, Map)` carries its map — or `nil` when
  the BIF is not a propagator.
  """
  @spec bif_positions(String.t(), non_neg_integer()) :: positions() | nil
  def bif_positions(fun, arity), do: Map.get(@bifs, {fun, arity})

  defp arity_matches?(:any, _arity), do: true
  defp arity_matches?(arities, arity) when is_list(arities), do: arity in arities
  defp arity_matches?(arity, arity), do: true
  defp arity_matches?(_arities, _arity), do: false
end
