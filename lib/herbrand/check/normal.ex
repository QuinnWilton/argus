defmodule Herbrand.Check.Normal do
  @moduledoc """
  A rule as FlowLog checks it: one head, one conjunction, no assignment.

  FlowLog does not check a rule as written. Its front end first rewrites
  it, and each of its checks reads the rewritten form, so what it accepts
  can only be told on that form. This module makes the same rewrites, in
  the same order:

    1. a rule of several heads or of a disjunction is one rule per head
       and alternative (`expand/1`);
    2. an aggregate in a comparison or a head becomes a binding of a
       fresh variable, placed before the literal it came from (after the
       body, for a head's);
    3. each `_` of a comparison or a head becomes a variable nothing else
       names;
    4. an equality of two tuples is one equality per component;
    5. an equality that gives an unbound variable its value is removed
       and the value written wherever the variable was, and an equality
       of a bound variable with a tuple takes the tuple apart
       (`substitute/1`);
    6. arithmetic and comparisons of constants are evaluated, and a rule
       that one of them makes impossible is dropped (`fold/1`).

  A body literal is a `t:pred/0`. Each keeps the path of the literal it
  came from (`t:Herbrand.IR.id/0`, below the rule), so a fault found on
  the rewritten rule is reported where it was written.
  """

  alias Herbrand.IR

  @typedoc "A comparison's operator; a string constraint carries whether it is negated."
  @type compare_op :: IR.compare_op() | {:match | :contains, negated :: boolean()}

  @typedoc """
  A value: an `t:Herbrand.IR.expr/0` with no aggregate and no wildcard
  outside an atom, or the component at an index of a tuple value.
  """
  @type value :: IR.expr() | {:proj, value(), non_neg_integer()}

  @type path :: IR.id()

  @type pred ::
          {:atom, :positive | :negative, relation :: String.t(), [value()], path()}
          | {:compare, compare_op(), value(), value(), path()}
          | {:aggregate, var :: String.t(), IR.aggregate_op(), value() | nil, [pred()], path()}

  @type rule :: %{
          relation: String.t(),
          args: [value()],
          head: path(),
          body: [pred()]
        }

  @doc "Whether a variable's name is one a rewrite made (an aggregate's, or a `_`'s)."
  @spec made?(String.t()) :: boolean()
  def made?(name), do: String.starts_with?(name, "@")

  @doc "Whether a variable's name stands for a `_`."
  @spec anonymous?(String.t()) :: boolean()
  def anonymous?(name), do: String.starts_with?(name, "@_")

  # ---------------------------------------------------------------------------
  # Expansion
  # ---------------------------------------------------------------------------

  @doc """
  The rules one written rule stands for, one per head and alternative of
  its body, with aggregates bound, placeholders named and tuple
  equalities split (steps 1 to 4).
  """
  @spec expand(IR.Rule.t()) :: [rule()]
  def expand(%IR.Rule{heads: heads, body: body}) do
    bodies = alternatives(body, [])

    for {%IR.Atom{relation: relation, args: args}, index} <- Enum.with_index(heads),
        literals <- bodies do
      head = [{:head, index}]
      {preds, next} = hoist_body(literals, 0)
      {args, {more, _next}} = Enum.map_reduce(args, {[], next}, &hoist(&1, head, &2))
      {preds, counter} = name_body(preds ++ Enum.reverse(more), 0)
      {args, _counter} = Enum.map_reduce(args, counter, &name/2)
      %{relation: relation, args: args, head: head, body: split(preds)}
    end
  end

  # Each alternative of a conjunction: the product of its disjunctions'
  # alternatives, in the order they are written, each literal with its path.
  defp alternatives(literals, prefix) do
    literals
    |> Enum.with_index()
    |> Enum.reduce([[]], fn
      {%IR.Or{alternatives: nested}, index}, acc ->
        path = prefix ++ [{:body, index}]

        suffixes =
          nested
          |> Enum.with_index()
          |> Enum.flat_map(fn {alternative, alt} ->
            alternatives(alternative, path ++ [{:alt, alt}])
          end)

        for body <- acc, suffix <- suffixes, do: Enum.reverse(suffix, body)

      {literal, index}, acc ->
        entry = {literal, prefix ++ [{:body, index}]}
        Enum.map(acc, &[entry | &1])
    end)
    |> Enum.map(&Enum.reverse/1)
  end

  # ---------------------------------------------------------------------------
  # Aggregates become bindings
  # ---------------------------------------------------------------------------

  defp hoist_body(literals, next) do
    {preds, next} =
      Enum.reduce(literals, {[], next}, fn {literal, path}, {acc, next} ->
        {pred, {acc, next}} = literal(literal, path, {acc, next})
        {[pred | acc], next}
      end)

    {Enum.reverse(preds), next}
  end

  defp literal(%IR.Atom{relation: relation, args: args}, path, state),
    do: {{:atom, :positive, relation, args, path}, state}

  defp literal(%IR.Not{literal: %IR.Atom{relation: relation, args: args}}, path, state),
    do: {{:atom, :negative, relation, args, path}, state}

  defp literal(%IR.Not{literal: %IR.StringConstraint{} = constraint}, path, state),
    do: constraint(constraint, true, path, state)

  defp literal(%IR.StringConstraint{} = constraint, path, state),
    do: constraint(constraint, false, path, state)

  defp literal(%IR.Compare{op: op, left: left, right: right}, path, state) do
    {left, state} = hoist(left, path, state)
    {right, state} = hoist(right, path, state)
    {{:compare, op, left, right, path}, state}
  end

  defp constraint(%IR.StringConstraint{op: op, left: left, right: right}, negated, path, state) do
    {left, state} = hoist(left, path, state)
    {right, state} = hoist(right, path, state)
    {{:compare, {op, negated}, left, right, path}, state}
  end

  # A value with each aggregate replaced by a fresh variable, bound in
  # `acc` before the literal the value belongs to.
  defp hoist(%IR.Aggregate{op: op, target: target, body: body}, path, {acc, next}) do
    var = "@agg_#{next}"
    {inner, next} = hoist_body(Enum.map(conjunction(body), &{&1, path}), next + 1)

    {target, {more, next}} =
      case target do
        nil -> {nil, {[], next}}
        target -> hoist(target, path, {[], next})
      end

    pred = {:aggregate, var, op, target, inner ++ Enum.reverse(more), path}
    {%IR.Var{name: var}, {[pred | acc], next}}
  end

  defp hoist(%IR.BinOp{left: left, right: right} = op, path, state) do
    {left, state} = hoist(left, path, state)
    {right, state} = hoist(right, path, state)
    {%{op | left: left, right: right}, state}
  end

  defp hoist(%IR.Call{args: args} = call, path, state) do
    {args, state} = Enum.map_reduce(args, state, &hoist(&1, path, &2))
    {%{call | args: args}, state}
  end

  defp hoist(%IR.Tuple{elements: elements} = tuple, path, state) do
    {elements, state} = Enum.map_reduce(elements, state, &hoist(&1, path, &2))
    {%{tuple | elements: elements}, state}
  end

  defp hoist(%IR.Cast{expr: inner} = cast, path, state) do
    {inner, state} = hoist(inner, path, state)
    {%{cast | expr: inner}, state}
  end

  defp hoist(other, _path, state), do: {other, state}

  # An aggregate's body is atoms and comparisons in FlowLog's grammar. A
  # disjunction there, which only hand-built IR can hold, reads as its
  # first alternative.
  defp conjunction(literals) do
    Enum.flat_map(literals, fn
      %IR.Or{alternatives: [first | _]} -> conjunction(first)
      literal -> [literal]
    end)
  end

  # ---------------------------------------------------------------------------
  # Placeholders become variables
  # ---------------------------------------------------------------------------

  # An atom's `_` reads no column and stays; anywhere else a `_` is a
  # variable nothing else names, numbered in source order.
  defp name_body(preds, counter) do
    Enum.map_reduce(preds, counter, fn
      {:atom, _sign, _relation, _args, _path} = atom, counter ->
        {atom, counter}

      {:compare, op, left, right, path}, counter ->
        {left, counter} = name(left, counter)
        {right, counter} = name(right, counter)
        {{:compare, op, left, right, path}, counter}

      {:aggregate, var, op, target, body, path}, counter ->
        {target, counter} = if target, do: name(target, counter), else: {nil, counter}
        {body, counter} = name_body(body, counter)
        {{:aggregate, var, op, target, body, path}, counter}
    end)
  end

  defp name(%IR.Wildcard{}, counter), do: {%IR.Var{name: "@_#{counter}"}, counter + 1}

  defp name(%IR.BinOp{left: left, right: right} = op, counter) do
    {left, counter} = name(left, counter)
    {right, counter} = name(right, counter)
    {%{op | left: left, right: right}, counter}
  end

  defp name(%IR.Call{args: args} = call, counter) do
    {args, counter} = Enum.map_reduce(args, counter, &name/2)
    {%{call | args: args}, counter}
  end

  defp name(%IR.Tuple{elements: elements} = tuple, counter) do
    {elements, counter} = Enum.map_reduce(elements, counter, &name/2)
    {%{tuple | elements: elements}, counter}
  end

  defp name(%IR.Cast{expr: inner} = cast, counter) do
    {inner, counter} = name(inner, counter)
    {%{cast | expr: inner}, counter}
  end

  defp name(other, counter), do: {other, counter}

  # ---------------------------------------------------------------------------
  # Tuple equalities, component by component
  # ---------------------------------------------------------------------------

  defp split(preds) do
    Enum.flat_map(preds, fn
      {:compare, :eq, %IR.Tuple{} = left, %IR.Tuple{} = right, path} ->
        zip(left, right, path)

      {:aggregate, var, op, target, body, path} ->
        [{:aggregate, var, op, target, split(body), path}]

      other ->
        [other]
    end)
  end

  # Tuples of different widths stay one comparison, which the type check
  # reports.
  defp zip(%IR.Tuple{elements: left} = l, %IR.Tuple{elements: right} = r, path) do
    if length(left) == length(right) do
      left
      |> Enum.zip(right)
      |> Enum.flat_map(fn
        {%IR.Tuple{} = a, %IR.Tuple{} = b} -> zip(a, b, path)
        {a, b} -> [{:compare, :eq, a, b, path}]
      end)
    else
      [{:compare, :eq, l, r, path}]
    end
  end

  # ---------------------------------------------------------------------------
  # Variables
  # ---------------------------------------------------------------------------

  @doc "The variables of a value, in the order written, each as often as it occurs."
  @spec vars(value() | nil) :: [String.t()]
  def vars(%IR.Var{name: name}), do: [name]
  def vars(%IR.BinOp{left: left, right: right}), do: vars(left) ++ vars(right)
  def vars(%IR.Call{args: args}), do: Enum.flat_map(args, &vars/1)
  def vars(%IR.Tuple{elements: elements}), do: Enum.flat_map(elements, &vars/1)
  def vars(%IR.Cast{expr: inner}), do: vars(inner)
  def vars({:proj, inner, _index}), do: vars(inner)
  def vars(_constant), do: []

  @doc """
  The variables a body binds: those of its positive atoms, and each
  aggregate's own. What an aggregate's body binds is bound there.
  """
  @spec bound([pred()]) :: %{String.t() => true}
  def bound(body) do
    Enum.reduce(body, %{}, fn
      {:atom, :positive, _relation, args, _path}, acc ->
        Enum.reduce(args, acc, fn arg, acc -> put_vars(acc, arg) end)

      {:aggregate, var, _op, _target, _body, _path}, acc ->
        Map.put(acc, var, true)

      _other, acc ->
        acc
    end)
  end

  defp put_vars(acc, value), do: Enum.reduce(vars(value), acc, &Map.put(&2, &1, true))

  # ---------------------------------------------------------------------------
  # Assignments are substituted away
  # ---------------------------------------------------------------------------

  @doc """
  The rule with every assignment removed (step 5): each variable an
  equality alone gives a value is replaced by that value, and a bound
  tuple variable set equal to a tuple is taken apart.

  An atom's argument is a variable or a constant, so a variable whose
  value is computed cannot stand in a negated atom or in an atom of an
  aggregate: `{:error, {:computed_in_atom, var, path}}`.
  """
  @spec substitute(rule()) :: {:ok, rule()} | {:error, {:computed_in_atom, String.t(), path()}}
  def substitute(%{args: args, body: body} = rule) do
    {body, resolved} = substitute_body(body, bound(body))
    {:ok, %{rule | body: body, args: Enum.map(args, &replace(&1, resolved))}}
  catch
    {:computed_in_atom, _var, _path} = fault -> {:error, fault}
  end

  defp substitute_body(body, bound) do
    indexed = Enum.with_index(body)
    found = discover(indexed, %{consumed: %{}, order: [], filters: [], bound: bound})
    resolved = resolve(Enum.reverse(found.order))

    body =
      if map_size(found.consumed) == 0 do
        body
      else
        kept = for {pred, index} <- indexed, not is_map_key(found.consumed, index), do: pred
        Enum.map(kept ++ Enum.reverse(found.filters), &replace_pred(&1, resolved))
      end

    body =
      Enum.map(body, fn
        {:aggregate, var, op, target, inner, path} ->
          {inner, inner_resolved} = substitute_body(inner, Map.merge(found.bound, bound(inner)))
          {:aggregate, var, op, target && replace(target, inner_resolved), inner, path}

        other ->
          other
      end)

    {body, resolved}
  end

  # Assignments are found to a fixpoint: one may give the value another
  # needs before it can be read as an assignment itself.
  defp discover(indexed, found) do
    next = Enum.reduce(indexed, found, &discover_one/2)

    if map_size(next.consumed) == map_size(found.consumed),
      do: next,
      else: discover(indexed, next)
  end

  defp discover_one({{:compare, :eq, left, right, path}, index}, found)
       when not is_map_key(found.consumed, index) do
    cond do
      assignment = assignment(left, right, found.bound) || assignment(right, left, found.bound) ->
        {var, _value} = assignment

        %{
          found
          | consumed: Map.put(found.consumed, index, true),
            order: [assignment | found.order],
            bound: Map.put(found.bound, var, true)
        }

      taken = destructure(left, right, found.bound) || destructure(right, left, found.bound) ->
        {tuple, elements} = taken
        found = %{found | consumed: Map.put(found.consumed, index, true)}

        elements
        |> Enum.with_index()
        |> Enum.reduce(found, &take_apart(&1, tuple, path, &2))

      true ->
        found
    end
  end

  defp discover_one(_other, found), do: found

  # `var = value`, where nothing binds `var` yet and everything `value`
  # reads is bound.
  defp assignment(%IR.Var{name: var}, value, bound) when not is_map_key(bound, var) do
    read = vars(value)
    if var not in read and Enum.all?(read, &is_map_key(bound, &1)), do: {var, value}
  end

  defp assignment(_side, _value, _bound), do: nil

  # `var = (a, b)`, where `var` is bound: the tuple is a pattern.
  defp destructure(%IR.Var{name: var}, %IR.Tuple{elements: elements}, bound)
       when is_map_key(bound, var),
       do: {var, elements}

  defp destructure(_side, _pattern, _bound), do: nil

  defp take_apart({element, index}, tuple, path, found) do
    projection = {:proj, %IR.Var{name: tuple}, index}

    case element do
      %IR.Var{name: name} when not is_map_key(found.bound, name) ->
        if anonymous?(name) do
          # Nothing reads a `_`, but the component must still exist: a
          # comparison keeps it in view of the type check.
          filter = {:compare, :eq, projection, projection, path}
          %{found | filters: [filter | found.filters]}
        else
          %{
            found
            | order: [{name, projection} | found.order],
              bound: Map.put(found.bound, name, true)
          }
        end

      other ->
        %{found | filters: [{:compare, :eq, projection, other, path} | found.filters]}
    end
  end

  # Each value in terms of what atoms and aggregates bind alone.
  defp resolve(order) do
    Enum.reduce(order, %{}, fn {var, value}, resolved ->
      Map.put(resolved, var, replace(value, resolved))
    end)
  end

  defp replace_pred({:atom, :positive, _relation, _args, _path} = atom, _resolved), do: atom

  defp replace_pred({:atom, :negative, relation, args, path}, resolved),
    do: {:atom, :negative, relation, replace_args(args, resolved, path), path}

  defp replace_pred({:compare, op, left, right, path}, resolved),
    do: {:compare, op, replace(left, resolved), replace(right, resolved), path}

  defp replace_pred({:aggregate, var, op, target, body, path}, resolved) do
    body =
      Enum.map(body, fn
        {:atom, sign, relation, args, at} ->
          {:atom, sign, relation, replace_args(args, resolved, at), at}

        other ->
          replace_pred(other, resolved)
      end)

    {:aggregate, var, op, target && replace(target, resolved), body, path}
  end

  defp replace_args(args, resolved, path) do
    Enum.map(args, fn
      %IR.Var{name: name} = var when is_map_key(resolved, name) ->
        case Map.fetch!(resolved, name) do
          %struct{} = value when struct in [IR.Var, IR.Int, IR.Str, IR.Bool, IR.Float] -> value
          _computed -> throw({:computed_in_atom, var.name, path})
        end

      other ->
        other
    end)
  end

  defp replace(value, resolved) when map_size(resolved) == 0, do: value
  defp replace(%IR.Var{name: name} = var, resolved), do: Map.get(resolved, name, var)

  defp replace(%IR.BinOp{left: left, right: right} = op, resolved),
    do: %{op | left: replace(left, resolved), right: replace(right, resolved)}

  defp replace(%IR.Call{args: args} = call, resolved),
    do: %{call | args: Enum.map(args, &replace(&1, resolved))}

  defp replace(%IR.Tuple{elements: elements} = tuple, resolved),
    do: %{tuple | elements: Enum.map(elements, &replace(&1, resolved))}

  defp replace(%IR.Cast{expr: inner} = cast, resolved),
    do: %{cast | expr: replace(inner, resolved)}

  defp replace({:proj, inner, index}, resolved), do: {:proj, replace(inner, resolved), index}
  defp replace(constant, _resolved), do: constant

  # ---------------------------------------------------------------------------
  # Constants are evaluated
  # ---------------------------------------------------------------------------

  @doc """
  What becomes of a rule once its constants are evaluated (step 6):

    * `{:keep, rule}` — a rule still;
    * `:drop` — a comparison of constants is false, so it derives nothing;
    * `:fact` — nothing is left to test and its head is constants, so it
      is a fact of its relation;
    * `:no_rows` — nothing is left to test and its head is not constants.
  """
  @spec fold(rule()) :: {:keep, rule()} | :drop | :fact | :no_rows
  def fold(%{args: args, body: body} = rule) do
    args = Enum.map(args, &fold_value/1)
    body = fold_body(body)
    verdicts = Enum.map(body, &constant_compare/1)
    constant_head? = Enum.all?(args, &constant?/1)

    cond do
      body == [] and constant_head? -> :fact
      body == [] -> :no_rows
      false in verdicts -> :drop
      Enum.all?(verdicts, &(&1 == true)) and constant_head? -> :fact
      true -> {:keep, %{rule | args: args, body: body}}
    end
  end

  defp fold_body(body) do
    Enum.map(body, fn
      {:compare, op, left, right, path} ->
        {:compare, op, fold_value(left), fold_value(right), path}

      {:aggregate, var, op, target, inner, path} ->
        {:aggregate, var, op, target && fold_value(target), fold_body(inner), path}

      atom ->
        atom
    end)
  end

  defp constant?(%struct{}), do: struct in [IR.Int, IR.Str, IR.Bool, IR.Float]
  defp constant?(_other), do: false

  defp fold_value(%IR.BinOp{op: op, left: left, right: right} = binop) do
    case {fold_value(left), fold_value(right)} do
      {%IR.Int{value: a}, %IR.Int{value: b}} = folded ->
        case arith(op, a, b) do
          nil -> rebuild(binop, folded)
          value -> %IR.Int{value: value}
        end

      folded ->
        rebuild(binop, folded)
    end
  end

  defp fold_value(%IR.Call{args: args} = call), do: %{call | args: Enum.map(args, &fold_value/1)}

  defp fold_value(%IR.Tuple{elements: elements} = tuple),
    do: %{tuple | elements: Enum.map(elements, &fold_value/1)}

  defp fold_value({:proj, inner, index}), do: {:proj, fold_value(inner), index}
  defp fold_value(other), do: other

  defp rebuild(binop, {left, right}), do: %{binop | left: left, right: right}

  # FlowLog folds only what cannot overflow or fail at the width the
  # constants were given; the widest it has is assumed here.
  @int64 -0x8000_0000_0000_0000..0x7FFF_FFFF_FFFF_FFFF

  defp arith(:add, a, b), do: in_range(a + b)
  defp arith(:sub, a, b), do: in_range(a - b)
  defp arith(:mul, a, b), do: in_range(a * b)
  defp arith(:div, _a, 0), do: nil
  defp arith(:div, a, b), do: in_range(Kernel.div(a, b))
  defp arith(:mod, _a, 0), do: nil
  defp arith(:mod, a, b), do: in_range(Kernel.rem(a, b))
  defp arith(:band, a, b), do: Bitwise.band(a, b)
  defp arith(:bor, a, b), do: Bitwise.bor(a, b)
  defp arith(:bxor, a, b), do: Bitwise.bxor(a, b)
  defp arith(_shift_or_power, _a, _b), do: nil

  defp in_range(value), do: if(value in @int64, do: value)

  # Whether a comparison of two constants holds; `nil` for any other
  # literal, and for a comparison FlowLog leaves to run time.
  defp constant_compare({:compare, op, %IR.Int{value: a}, %IR.Int{value: b}, _path})
       when is_atom(op),
       do: ordered(op, a, b)

  defp constant_compare({:compare, op, %struct{value: a}, %struct{value: b}, _path})
       when struct in [IR.Str, IR.Bool] and op in [:eq, :ne],
       do: ordered(op, a, b)

  defp constant_compare(_other), do: nil

  defp ordered(:eq, a, b), do: a == b
  defp ordered(:ne, a, b), do: a != b
  defp ordered(:lt, a, b), do: a < b
  defp ordered(:le, a, b), do: a <= b
  defp ordered(:gt, a, b), do: a > b
  defp ordered(:ge, a, b), do: a >= b
end
