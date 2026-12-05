defmodule Argus.Tables do
  @moduledoc false

  # A table of the rules as host code reads it: the facts a rule module
  # states, by relation.
  #
  # What argus knows by name (which call is a sink, which starts a
  # process, what a call does to the world) is stated once, as facts of
  # relations the rules join and a package extends. Host code that walks
  # bytecode asks the same questions of one call at a time, so its
  # predicates are generated from those facts when argus is compiled
  # (`Argus.Apis`, `Argus.EffectModel`): a module reads a table here, in
  # its body, and defines a clause for each row.
  #
  # A fact a package adds reaches the rules and not these clauses, which
  # are argus's own compiled code.
  #
  # A join of a module's tables is a rule of the module, and `derived/1`
  # reads its rows (`Argus.Raises`).

  @typedoc "A fact's columns, in the order its relation declares them."
  @type row :: [column()]

  @typedoc """
  A column of a fact: text, a number, a function as its ID, or any other
  union's value as the tuple a rule writes (`{:arg, 2}`, `{:forever}`).
  """
  @type column :: String.t() | integer() | tuple()

  @doc """
  The facts `module` states, by relation: each fact's columns as a list,
  in the order the module states them.
  """
  @spec rows(module()) :: %{String.t() => [row()]}
  def rows(module) when is_atom(module) do
    module.__herbrand__(:ir).statements
    |> Enum.flat_map(fn
      %Herbrand.IR.Fact{relation: relation, args: args} ->
        [{relation, Enum.map(args, &column/1)}]

      _other ->
        []
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The rows of each output of `program`, a rule module that includes
  table modules and reads no input: solved when the caller is compiled,
  each row's columns in the order its relation declares them and the
  rows of a relation in order.

  A table module that states a join of its tables as a rule (which
  calls a reader counts: the table, its readers by class, less what a
  reader leaves out) has the join's rows here, so host code reads the
  relation the rules read and states the join nowhere. The caller's
  program includes the table module and declares the relation an
  output: a table module declares none, since every program that
  includes it would answer it. Herbrand's reference engine solves it,
  which needs no native code. The columns of an output read this way
  are text and numbers.

  Raises `ArgumentError` where the program does not check or its solve
  does not finish: either is a fault of the build.
  """
  @spec derived(module()) :: %{String.t() => [row()]}
  def derived(program) when is_atom(program) do
    # The caller's file may define the program just above the call, and
    # a module the compiler has not been asked for is not yet loaded.
    Code.ensure_compiled!(program)

    case Herbrand.solve(program, %{}) do
      {:ok, rows} ->
        rows

      other ->
        raise ArgumentError,
              "#{inspect(program)} could not be solved: #{inspect(other, limit: 5)}"
    end
  end

  # A function a fact names (`{:mfa, mod, name, arity}`) is read as its
  # ID, the text host code holds a function as (`Argus.InstrId`).
  defp column(%Herbrand.IR.Construct{
         constructor: "mfa",
         args: [
           %Herbrand.IR.Str{value: mod},
           %Herbrand.IR.Str{value: name},
           %Herbrand.IR.Int{value: arity}
         ]
       }),
       do: Argus.InstrId.func_id(mod, name, arity)

  # Any other value is read as a rule writes it: a tuple that opens with
  # its constructor's name (`{:arg, 2}`, `{:forever}`).
  defp column(%Herbrand.IR.Construct{constructor: constructor, args: args}),
    do: List.to_tuple([String.to_atom(constructor) | Enum.map(args, &column/1)])

  defp column(%{value: value}), do: value

  @doc """
  The module a table names, read back from how `inspect/1` spells it and
  every fact column holds it.

      iex> Argus.Tables.module(":gen_server")
      :gen_server

      iex> Argus.Tables.module("Task.Supervisor")
      Task.Supervisor
  """
  @spec module(String.t()) :: module()
  def module(":" <> erlang), do: String.to_atom(erlang)
  def module(elixir) when is_binary(elixir), do: Module.concat([elixir])

  @doc """
  The call a row names in its first three columns (module, function,
  arity) as a quoted pattern over `{module, function, arity}`: a row of
  every arity (`{:any_arity}`) matches the function at any.
  """
  @spec call_pattern(row()) :: Macro.t()
  def call_pattern([mod, name, arity | _columns]) do
    arity =
      case arity do
        {:any_arity} -> quote(do: _)
        {:arity, arity} -> arity
        arity when is_integer(arity) and arity >= 0 -> arity
      end

    quote(do: {unquote(module(mod)), unquote(String.to_atom(name)), unquote(arity)})
  end

  @doc "The call a row names in its first three columns, as a value: no row of every arity."
  @spec call(row()) :: mfa()
  def call([mod, name, {:arity, arity} | _columns]),
    do: {module(mod), String.to_atom(name), arity}

  def call([mod, name, arity | _columns]) when is_integer(arity) and arity >= 0,
    do: {module(mod), String.to_atom(name), arity}

  @doc """
  The calls a relation of `module` names in the first three columns of
  its facts, in the order the module states them.
  """
  @spec calls(module(), String.t()) :: [mfa()]
  def calls(module, relation) when is_atom(module) and is_binary(relation),
    do: Enum.map(Map.fetch!(rows(module), relation), &call/1)

  @doc """
  The facts of a relation of `module` by the call each names in its
  first three columns: the call, and the fact's other columns.
  """
  @spec by_call(module(), String.t()) :: [{mfa(), row()}]
  def by_call(module, relation) when is_atom(module) and is_binary(relation),
    do: Enum.map(Map.fetch!(rows(module), relation), &{call(&1), Enum.drop(&1, 3)})
end
