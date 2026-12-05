defmodule Argus.PropagatorTable do
  @moduledoc false

  # What host code asks of the tables of calls whose result is made of
  # their arguments (`Argus.Rules.Clientlib.PropagatorTables`): each
  # function answers the view of the facts one walk reads.
  #
  # The views are computed from the tables' facts when argus is
  # compiled.

  alias Argus.Tables

  tables = Tables.rows(Argus.Rules.Clientlib.PropagatorTables)
  calls = fn relation -> Enum.map(tables[relation], &Tables.call/1) end

  # The rows of a relation by call, each call with the last column of
  # its rows in the order the facts state them.
  positions = fn relation ->
    tables[relation]
    |> Enum.chunk_by(&Enum.take(&1, 3))
    |> Map.new(fn [row | _] = rows -> {Tables.call(row), Enum.map(rows, &List.last/1)} end)
  end

  elements =
    Map.new(Tables.rows(Argus.Rules.Clientlib.ApiTables)["element_call_api"], fn row ->
      [_m, _n, _a, collection, fun] = row
      {Tables.call(row), {collection, fun}}
    end)

  @typedoc "A propagator entry: a module, its functions or every one, an arity or every one, positions."
  @type entry :: {module(), [atom()] | :any, arity() | :any, [non_neg_integer()]}

  @doc """
  The propagators, one entry for each module, function and arity
  `propagator_api` names, in the table's order, and then one for each
  module `propagator_module` names: the positions whose data reaches
  the result. `:any` stands for every function of the module, and for
  every arity.
  """
  @spec propagators() :: [entry()]
  def propagators do
    unquote(
      Macro.escape(
        (tables["propagator_api"]
         |> Enum.chunk_by(&Enum.take(&1, 3))
         |> Enum.map(fn [[mod, name, arities, _from] | _] = rows ->
           arity =
             case arities do
               {:any_arity} -> :any
               {:arity, arity} -> arity
             end

           {Tables.module(mod), [String.to_atom(name)], arity, Enum.map(rows, &List.last/1)}
         end)) ++
          (tables["propagator_module"]
           |> Enum.chunk_by(&hd/1)
           |> Enum.map(fn [[mod, _from] | _] = rows ->
             {Tables.module(mod), :any, :any, Enum.map(rows, &List.last/1)}
           end))
      )
    )
  end

  @doc """
  The `:erlang` BIFs that compile to instructions and carry an
  operand's data (`propagator_bif`), by name and arity: the operands
  carried.
  """
  @spec bifs() :: %{{String.t(), arity()} => [non_neg_integer()]}
  def bifs do
    unquote(
      Macro.escape(
        tables["propagator_bif"]
        |> Enum.chunk_by(&Enum.take(&1, 2))
        |> Map.new(fn [[name, arity, _from] | _] = rows ->
          {{name, arity}, Enum.map(rows, &List.last/1)}
        end)
      )
    )
  end

  @doc """
  The enumerations that pair each element with a counter
  (`counted_call_api`): the counter's field in each pair, and the
  arguments that must be integer literals (`counted_call_literal`).
  """
  @spec counted_calls() :: %{mfa() => {non_neg_integer(), [non_neg_integer()]}}
  def counted_calls do
    unquote(
      Macro.escape(
        Map.new(tables["counted_call_api"], fn [_m, _n, _a, counter] = row ->
          {Tables.call(row),
           {counter, Map.get(positions.("counted_call_literal"), Tables.call(row), [])}}
        end)
      )
    )
  end

  @doc """
  The higher-order calls whose result is made of what their fun
  returns (`fun_result_api`, with the collection and the fun of
  `element_call_api`): the fun's position, the arguments its
  parameters are made of, and the other arguments the result is made
  of.
  """
  @spec fun_results() :: %{mfa() => {non_neg_integer(), [non_neg_integer()], [non_neg_integer()]}}
  def fun_results do
    unquote(
      Macro.escape(
        Map.new(tables["fun_result_api"], fn [_m, _n, _a, accumulator, base] = row ->
          {collection, fun} = Map.fetch!(elements, Tables.call(row))

          {Tables.call(row),
           {fun, [collection | for({:arg, pos} <- [accumulator], do: pos)],
            for({:arg, pos} <- [base], do: pos)}}
        end)
      )
    )
  end

  @doc """
  The higher-order calls that run their fun on each element for what
  it does (`each_call_api`): the collection's and the fun's positions
  (`element_call_api`).
  """
  @spec each_calls() :: %{mfa() => {non_neg_integer(), non_neg_integer()}}
  def each_calls do
    unquote(Macro.escape(Map.new(calls.("each_call_api"), &{&1, Map.fetch!(elements, &1)})))
  end

  @doc "The modules a call into which is a function of its arguments alone (`argument_only_module`)."
  @spec argument_only_modules() :: [module()]
  def argument_only_modules,
    do: unquote(for [mod] <- tables["argument_only_module"], do: Tables.module(mod))

  @doc """
  The calls outside the pure modules whose result is bounded by their
  arguments (`bounded_call_api`), of one kind: `:conversion` or
  `:atom_name`.
  """
  @spec bounded_calls(:conversion | :atom_name) :: [mfa()]
  for kind <- ["conversion", "atom_name"] do
    def bounded_calls(unquote(String.to_atom(kind))) do
      unquote(
        Macro.escape(
          for [_m, _n, _a, ^kind] = row <- tables["bounded_call_api"], do: Tables.call(row)
        )
      )
    end
  end

  @doc "The conversions that keep a statement's text (`text_conversion_api`)."
  @spec text_conversions() :: [mfa()]
  def text_conversions, do: unquote(Macro.escape(calls.("text_conversion_api")))

  @doc "The encodings a digest goes through before it is compared (`digest_encoding_api`)."
  @spec digest_encodings() :: [mfa()]
  def digest_encodings, do: unquote(Macro.escape(calls.("digest_encoding_api")))

  @doc "The transformations of bytes made of their input alone (`byte_transform_api`)."
  @spec byte_transforms() :: [mfa()]
  def byte_transforms, do: unquote(Macro.escape(calls.("byte_transform_api")))

  @doc """
  The calls that hand back elements of a collection a fun only chooses
  or orders (`selection_api`): the arguments the result is made of.
  """
  @spec selections() :: %{mfa() => [non_neg_integer()]}
  def selections, do: unquote(Macro.escape(positions.("selection_api")))

  @doc "The calls that answer a value no atom is (`nonatom_call_api`)."
  @spec nonatom_calls() :: [mfa()]
  def nonatom_calls, do: unquote(Macro.escape(calls.("nonatom_call_api")))
end
