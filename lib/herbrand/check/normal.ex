defmodule Herbrand.Check.Normal do
  @moduledoc false

  # A rule as FlowLog checks it: one head, one conjunction, no assignment.
  #
  # FlowLog does not check a rule as written. Its front end first rewrites
  # it, and each of its checks reads the rewritten form, so what it accepts
  # can only be told on that form. This module makes the same rewrites, in
  # the same order:
  #
  #   1. a rule of several heads or of a disjunction is one rule per head
  #      and alternative (`expand/1`);
  #   2. an aggregate in a comparison or a head becomes a binding of a
  #      fresh variable, placed before the literal it came from (after the
  #      body, for a head's);
  #   3. each `_` of a comparison or a head becomes a variable nothing else
  #      names, but for those of a constructor's term that `!=` holds a
  #      value apart from (below);
  #   4. an equality of two tuples is one equality per component;
  #   5. an equality that gives an unbound variable its value is removed
  #      and the value written wherever the variable was, and an equality
  #      of a bound variable with a tuple takes the tuple apart
  #      (`substitute/1`);
  #   6. arithmetic and comparisons of constants are evaluated, and a rule
  #      that one of them makes impossible is dropped (`fold/1`).
  #
  # Union values and lists are not FlowLog's, and are rewritten here to
  # what the checks can read, as `docs/herbrand/semantics.md` gives them
  # their meaning:
  #
  #   * a term that names a variable or holds `_`, as a positive atom's
  #     argument, is a variable nothing else names and an equality of
  #     that variable with the term (step 2). A term of constants stays
  #     in its atom, as a constant does, and so does any term of a
  #     negated atom;
  #   * an equality of two terms of one shape is one equality per field
  #     (step 4);
  #   * an equality of a value that is bound with a term that names a
  #     variable nothing has bound yet, or holds `_`, is a match: the
  #     comparison `:unify`, which binds the term's variables as a
  #     positive atom binds its own (step 5);
  #   * `value != term`, where the term is a constructor's and holds `_`
  #     and the value holds none, says the value is none the term spells
  #     (`apart?/2`). It stays the comparison `:ne` with the term's `_`
  #     left in it: they are no variables, and nothing need bind them.
  #
  # `range` gives many values where every other function gives one, and
  # is no FlowLog function at all (`Herbrand.Pass.Range`): a value held
  # equal to a whole `range` is the comparison `:range`. Where the value
  # is a variable, `x = range(a, b)`, the comparison binds it as a
  # positive atom binds its own, and is no assignment to substitute
  # away; any other value is tested against the range's numbers.
  #
  # A body literal is a `t:pred/0`. Each keeps the path of the literal it
  # came from (`t:Herbrand.IR.id/0`, below the rule), so a fault found on
  # the rewritten rule is reported where it was written.

  alias Herbrand.IR
  alias Herbrand.Pass.Inline

  @typedoc """
  A comparison's operator; a string constraint carries whether it is
  negated. `:unify` holds a bound value on its left to the term on its
  right, and binds the term's variables. `:range` holds the value on its
  left to each number of the `range` on its right, and binds it where
  it is a variable.
  """
  @type compare_op ::
          IR.compare_op() | :unify | :range | {:match | :contains, negated :: boolean()}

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
          required(:relation) => String.t(),
          required(:args) => [value()],
          required(:head) => path(),
          required(:body) => [pred()],
          optional(:idle) => [pred()],
          optional(:arguments) => %{String.t() => String.t()}
        }

  @doc "Whether a variable's name is one a rewrite made (an aggregate's, a term's, or a `_`'s)."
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
  equalities split (steps 1 to 4). Given the program's inline relations
  (`Herbrand.Pass.Inline.env/1`), each positive atom of one is its
  rules written in, a rule that cannot hold of the atom's constants
  among them: the rule it makes is dropped by `fold/1`, checked.
  """
  @spec expand(IR.Rule.t(), Inline.env() | nil) :: [rule()]
  def expand(%IR.Rule{heads: heads, body: body} = rule, inline \\ nil) do
    # With inline relations the rule is read as written out, each
    # literal of an inline relation's rule at the atom that read it.
    bodies =
      if inline != nil and Inline.reads?(body, inline) do
        # A rule of an inline relation that no row of the atom's
        # constants can match is written in all the same: its reader's
        # literals are checked, and the rule is dropped as one a
        # comparison of constants makes impossible (`fold/1`).
        for {literals, paths} <- Inline.written(rule, inline, impossible: :kept),
            do: Enum.zip(literals, paths)
      else
        alternatives(body, [])
      end

    for {%IR.Atom{relation: relation, args: args}, index} <- Enum.with_index(heads),
        literals <- bodies do
      head = [{:head, index}]
      {preds, next} = hoist_body(literals, 0)
      {args, {more, _next}} = Enum.map_reduce(args, {[], next}, &hoist(&1, head, &2))
      {preds, counter} = name_body(preds ++ Enum.reverse(more), 0)
      {args, _counter} = Enum.map_reduce(args, counter, &name/2)

      %{
        relation: relation,
        args: args,
        head: head,
        body: split(preds),
        arguments: literals |> Enum.map(&elem(&1, 0)) |> arguments()
      }
    end
  end

  # The variables that stand for an atom's computed argument
  # (`Herbrand.IR.Compare`), an aggregate's body's among them, each with
  # the argument as written: a variable is named for one argument alone.
  defp arguments(literals) when is_list(literals) do
    Enum.reduce(literals, %{}, fn
      %IR.Compare{argument: written, left: %IR.Var{name: name}, right: right}, found
      when is_binary(written) ->
        found |> Map.put(name, written) |> Map.merge(arguments(right))

      %IR.Compare{left: left, right: right}, found ->
        found |> Map.merge(arguments(left)) |> Map.merge(arguments(right))

      %IR.Atom{args: args}, found ->
        Enum.reduce(IR.values(args), found, &Map.merge(&2, arguments(&1)))

      %IR.Not{literal: literal}, found ->
        Map.merge(found, arguments([literal]))

      _other, found ->
        found
    end)
  end

  defp arguments(%IR.Aggregate{target: target, body: body}),
    do: Map.merge(arguments(body), if(target, do: arguments(target), else: %{}))

  defp arguments(%_{} = value),
    do: value |> IR.parts() |> Enum.reduce(%{}, &Map.merge(&2, arguments(&1)))

  defp arguments(_leaf), do: %{}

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
        {after_atom, next} = matches(pred, next)
        {Enum.reverse(after_atom, acc), next}
      end)

    {Enum.reverse(preds), next}
  end

  # A positive atom with each argument that is a term naming a variable
  # or holding `_` read into a variable of its own, and the equality
  # that holds the variable to the term after it.
  defp matches({:atom, :positive, relation, args, path}, next) do
    if Enum.any?(args, &pattern?/1) do
      {args, {equalities, next}} =
        Enum.map_reduce(args, {[], next}, fn arg, {equalities, next} ->
          if pattern?(arg) do
            var = %IR.Var{name: "@term_#{next}"}
            {var, {[{:compare, :eq, var, arg, path} | equalities], next + 1}}
          else
            {arg, {equalities, next}}
          end
        end)

      {[{:atom, :positive, relation, args, path} | Enum.reverse(equalities)], next}
    else
      {[{:atom, :positive, relation, args, path}], next}
    end
  end

  defp matches(pred, next), do: {[pred], next}

  defp pattern?(arg), do: IR.term?(arg) and not ground?(arg)

  @doc """
  Whether a value is a constant: a number, a string, a boolean, or a
  term or a tuple of constants. A computed value is none, whatever it
  reads.
  """
  @spec ground?(value()) :: boolean()
  def ground?(%struct{}) when struct in [IR.Int, IR.Str, IR.Bool, IR.Float, IR.Nil], do: true

  def ground?(%struct{} = value) when struct in [IR.Tuple, IR.Construct, IR.Cons],
    do: value |> IR.parts() |> Enum.all?(&ground?/1)

  def ground?(_other), do: false

  @doc """
  The first computed value among a term's fields, at any depth: one
  that is neither a variable, a constant, `_`, a term nor a tuple.
  """
  @spec computed(value()) :: value() | nil
  def computed(%struct{} = value) when struct in [IR.Tuple, IR.Construct, IR.Cons],
    do: value |> IR.parts() |> Enum.find_value(&computed/1)

  def computed(%struct{})
      when struct in [IR.Var, IR.Wildcard, IR.Int, IR.Str, IR.Bool, IR.Float, IR.Nil],
      do: nil

  def computed(other), do: other

  defp literal(%IR.Atom{relation: relation, args: args}, path, state),
    do: {{:atom, :positive, relation, args, path}, state}

  defp literal(%IR.Not{literal: %IR.Atom{relation: relation, args: args}}, path, state),
    do: {{:atom, :negative, relation, args, path}, state}

  defp literal(%IR.Not{literal: %IR.StringConstraint{} = constraint}, path, state),
    do: constraint(constraint, true, path, state)

  defp literal(%IR.StringConstraint{} = constraint, path, state),
    do: constraint(constraint, false, path, state)

  defp literal(
         %IR.Compare{op: :eq, left: value, right: %IR.Call{name: "range"} = range},
         path,
         state
       ),
       do: ranged(value, range, path, state)

  defp literal(
         %IR.Compare{op: :eq, left: %IR.Call{name: "range"} = range, right: value},
         path,
         state
       ),
       do: ranged(value, range, path, state)

  defp literal(%IR.Compare{op: op, left: left, right: right}, path, state) do
    {left, state} = hoist(left, path, state)
    {right, state} = hoist(right, path, state)
    {{:compare, op, left, right, path}, state}
  end

  defp ranged(value, range, path, state) do
    {value, state} = hoist(value, path, state)
    {range, state} = hoist(range, path, state)
    {{:compare, :range, value, range, path}, state}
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

  defp hoist(%IR.Construct{args: args} = term, path, state) do
    {args, state} = Enum.map_reduce(args, state, &hoist(&1, path, &2))
    {%{term | args: args}, state}
  end

  defp hoist(%IR.Cons{head: head, tail: tail} = cell, path, state) do
    {head, state} = hoist(head, path, state)
    {tail, state} = hoist(tail, path, state)
    {%{cell | head: head, tail: tail}, state}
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
        if op == :ne and (apart?(left, right) or apart?(right, left)) do
          {{:compare, op, left, right, path}, counter}
        else
          {left, counter} = name(left, counter)
          {right, counter} = name(right, counter)
          {{:compare, op, left, right, path}, counter}
        end

      {:aggregate, var, op, target, body, path}, counter ->
        {target, counter} = if target, do: name(target, counter), else: {nil, counter}
        {body, counter} = name_body(body, counter)
        {{:aggregate, var, op, target, body, path}, counter}
    end)
  end

  @doc """
  Whether `value != pattern` holds a value apart from a constructor's
  term with `_` in it: the pattern is a constructor's term, each `_` of
  it stands as a field of a constructor or a component of a record
  there (at any depth, and not inside a list), and the value holds no
  `_`. Such a comparison holds where the value is none the term spells.
  """
  @spec apart?(IR.expr(), IR.expr()) :: boolean()
  def apart?(value, %IR.Construct{} = pattern),
    do: wild?(pattern) and shaped?(pattern) and not wild?(value)

  def apart?(_value, _pattern), do: false

  @doc "Whether `_` stands anywhere in a value."
  @spec wild?(IR.expr()) :: boolean()
  def wild?(%IR.Wildcard{}), do: true
  def wild?(%IR.Aggregate{}), do: false
  def wild?(value), do: value |> IR.parts() |> Enum.any?(&wild?/1)

  # Every `_` is reached through constructors' fields and records'
  # components alone.
  defp shaped?(%IR.Wildcard{}), do: true

  defp shaped?(%struct{} = term) when struct in [IR.Construct, IR.Tuple],
    do: term |> IR.parts() |> Enum.all?(&shaped?/1)

  defp shaped?(other), do: not wild?(other)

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

  defp name(%IR.Construct{args: args} = term, counter) do
    {args, counter} = Enum.map_reduce(args, counter, &name/2)
    {%{term | args: args}, counter}
  end

  defp name(%IR.Cons{head: head, tail: tail} = cell, counter) do
    {head, counter} = name(head, counter)
    {tail, counter} = name(tail, counter)
    {%{cell | head: head, tail: tail}, counter}
  end

  defp name(other, counter), do: {other, counter}

  # ---------------------------------------------------------------------------
  # Tuple equalities, component by component
  # ---------------------------------------------------------------------------

  defp split(preds) do
    Enum.flat_map(preds, fn
      {:compare, :eq, %IR.Tuple{} = left, %IR.Tuple{} = right, path} ->
        zip(left, right, path)

      {:compare, :eq, %left_shape{} = left, %right_shape{} = right, path}
      when left_shape in [IR.Construct, IR.Cons, IR.Nil] and
             right_shape in [IR.Construct, IR.Cons, IR.Nil] ->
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
    if length(left) == length(right),
      do: zip_parts(left, right, path),
      else: [{:compare, :eq, l, r, path}]
  end

  # Two terms of one shape are equal when their fields are. Terms of two
  # shapes are never equal: the comparison stays, for the type check to
  # read and for a solve to find false.
  defp zip(
         %IR.Construct{constructor: name, args: left},
         %IR.Construct{constructor: name, args: right},
         path
       )
       when length(left) == length(right),
       do: zip_parts(left, right, path)

  defp zip(%IR.Cons{head: h1, tail: t1}, %IR.Cons{head: h2, tail: t2}, path),
    do: zip_parts([h1, t1], [h2, t2], path)

  defp zip(%IR.Nil{}, %IR.Nil{}, _path), do: []
  defp zip(left, right, path), do: [{:compare, :eq, left, right, path}]

  defp zip_parts(left, right, path) do
    left
    |> Enum.zip(right)
    |> Enum.flat_map(fn
      {%IR.Tuple{} = a, %IR.Tuple{} = b} ->
        zip(a, b, path)

      {%a_shape{} = a, %b_shape{} = b}
      when a_shape in [IR.Construct, IR.Cons, IR.Nil] and
             b_shape in [IR.Construct, IR.Cons, IR.Nil] ->
        zip(a, b, path)

      {a, b} ->
        [{:compare, :eq, a, b, path}]
    end)
  end

  # ---------------------------------------------------------------------------
  # Variables
  # ---------------------------------------------------------------------------

  @doc "The variables of a value, in the order written, each as often as it occurs."
  @spec vars(value() | nil) :: [String.t()]
  def vars(%IR.Var{name: name}), do: [name]
  def vars({:proj, inner, _index}), do: vars(inner)
  def vars(nil), do: []
  def vars(%IR.Aggregate{}), do: []
  def vars(value), do: value |> IR.parts() |> Enum.flat_map(&vars/1)

  @doc "Whether a `range` stands anywhere in a value."
  @spec holds_range?(value() | nil) :: boolean()
  def holds_range?(%IR.Call{name: "range"}), do: true
  def holds_range?({:proj, inner, _index}), do: holds_range?(inner)
  def holds_range?(nil), do: false
  def holds_range?(%IR.Aggregate{}), do: false
  def holds_range?(value), do: value |> IR.parts() |> Enum.any?(&holds_range?/1)

  @doc """
  The variables a body binds: those of its positive atoms, those of
  the terms its matches hold values to, those its ranges give values,
  and each aggregate's own. What
  an aggregate's body binds is bound there.

  A range gives its variable a value from its ends, so one whose ends
  read a variable that only a range of the body binds waits for that
  range: a variable its own range reads (`y = range(y, 4)`), or two
  ranges that read each other's, are given no value by them.
  """
  @spec bound([pred()]) :: %{String.t() => true}
  def bound(body) do
    {ranges, others} =
      Enum.split_with(body, &match?({:compare, :range, %IR.Var{}, _range, _path}, &1))

    bound =
      Enum.reduce(others, %{}, fn
        {:atom, :positive, _relation, args, _path}, acc ->
          Enum.reduce(args, acc, fn arg, acc -> put_vars(acc, arg) end)

        {:aggregate, var, _op, _target, _body, _path}, acc ->
          Map.put(acc, var, true)

        {:compare, :unify, _value, pattern, _path}, acc ->
          Enum.reduce(pattern_vars(pattern), acc, &Map.put(&2, &1, true))

        _other, acc ->
          acc
      end)

    ranged(ranges, bound)
  end

  # The variables with those of the ranges whose ends have values. A
  # variable no range of the body gives is not waited for: it is bound
  # around the body, or it is the fault of whoever reads it.
  defp ranged(ranges, bound) do
    waited =
      for {:compare, :range, %IR.Var{name: var}, _range, _path} <- ranges,
          not is_map_key(bound, var),
          into: %{},
          do: {var, true}

    {ready, waiting} =
      Enum.split_with(ranges, fn {:compare, :range, _var, range, _path} ->
        not Enum.any?(vars(range), &is_map_key(waited, &1))
      end)

    case ready do
      [] ->
        bound

      ready ->
        bound =
          Enum.reduce(ready, bound, fn {:compare, :range, %IR.Var{name: var}, _range, _path},
                                       acc ->
            Map.put(acc, var, true)
          end)

        ranged(waiting, bound)
    end
  end

  defp put_vars(acc, value), do: Enum.reduce(vars(value), acc, &Map.put(&2, &1, true))

  @doc """
  The variables a term can give a value when it is matched: those that
  stand as a field, an element or a component, at any depth. A variable
  inside a computed field (`{:circle, r + 1}`) is read, not bound.
  """
  @spec pattern_vars(value()) :: [String.t()]
  def pattern_vars(%IR.Var{name: name}), do: [name]

  def pattern_vars(%struct{} = pattern) when struct in [IR.Tuple, IR.Construct, IR.Cons],
    do: pattern |> IR.parts() |> Enum.flat_map(&pattern_vars/1)

  def pattern_vars(_computed), do: []

  # ---------------------------------------------------------------------------
  # Assignments are substituted away
  # ---------------------------------------------------------------------------

  @doc """
  The rule with every assignment removed (step 5): each variable an
  equality alone gives a value is replaced by that value, and a bound
  tuple variable set equal to a tuple is taken apart.

  An atom's argument is a variable or a constant, so a variable whose
  value is computed cannot stand in a negated atom or in an atom of an
  aggregate: `{:error, {:computed_in_atom, var, path}}`. Neither can a
  term with a computed field: `{:error, {:computed_in_term, value,
  path}}`.

  An assignment whose variable nothing reads leaves nothing in the body,
  so its value would go unread by every later check. The rule holds each
  such value under `idle`, as an equality with itself at the place the
  assignment was written, for the type check to read.
  """
  @spec substitute(rule()) ::
          {:ok, rule()}
          | {:error, {:computed_in_atom, String.t(), path()}}
          | {:error, {:computed_in_term, value(), path()}}
  def substitute(%{args: args, body: body} = rule) do
    {body, resolved, idle} = substitute_body(body, bound(body), Enum.flat_map(args, &vars/1))
    tested_terms!(body, false)

    {:ok,
     rule
     |> Map.merge(%{body: body, args: Enum.map(args, &replace(&1, resolved))})
     |> Map.put(:idle, idle)}
  catch
    {:computed_in_atom, _var, _path} = fault -> {:error, fault}
    {:computed_in_term, _value, _path} = fault -> {:error, fault}
  end

  # A term of an atom that only tests (a negated atom, or any atom of an
  # aggregate) has no computed field.
  defp tested_terms!(body, counted?) do
    Enum.each(body, fn
      {:atom, sign, _relation, args, path} when sign == :negative or counted? ->
        Enum.each(args, &tested_term!(&1, path))

      {:compare, op, %IR.Var{name: "@term_" <> _}, term, path}
      when counted? and op in [:eq, :unify] ->
        tested_term!(term, path)

      {:aggregate, _var, _op, _target, inner, _path} ->
        tested_terms!(inner, true)

      _other ->
        :ok
    end)
  end

  defp tested_term!(arg, path) do
    case IR.term?(arg) && computed(arg) do
      found when found in [nil, false] -> :ok
      value -> throw({:computed_in_term, value, path})
    end
  end

  defp substitute_body(body, bound, read_outside) do
    indexed = Enum.with_index(body)

    found =
      discover(indexed, %{consumed: %{}, order: [], filters: [], bound: bound, assigned: []})

    resolved = resolve(Enum.reverse(found.order))
    idle = idle(indexed, found, resolved, read_outside)

    body =
      if map_size(found.consumed) == 0 do
        body
      else
        kept = for {pred, index} <- indexed, not is_map_key(found.consumed, index), do: pred
        Enum.map(kept ++ Enum.reverse(found.filters), &replace_pred(&1, resolved))
      end

    {body, idle} =
      Enum.map_reduce(body, idle, fn
        {:aggregate, var, op, target, inner, path}, idle ->
          {inner, inner_resolved, inner_idle} =
            substitute_body(inner, Map.merge(found.bound, bound(inner)), vars(target))

          {{:aggregate, var, op, target && replace(target, inner_resolved), inner, path},
           idle ++ inner_idle}

        other, idle ->
          {other, idle}
      end)

    {body, resolved, idle}
  end

  # The assignments whose variable nothing reads: not the head (or the
  # aggregate's target), no literal that stays, and no other assignment's
  # value. Each is the equality of its value with itself.
  defp idle(indexed, found, resolved, read_outside) do
    kept = for {pred, index} <- indexed, not is_map_key(found.consumed, index), do: pred

    read =
      MapSet.new(
        read_outside ++
          Enum.flat_map(kept ++ found.filters, &read/1) ++
          Enum.flat_map(found.order, fn {_var, value} -> vars(value) end)
      )

    for {var, path} <- Enum.reverse(found.assigned), not MapSet.member?(read, var) do
      value = Map.fetch!(resolved, var)
      {:compare, :eq, value, value, path}
    end
  end

  defp read({:atom, _sign, _relation, args, _path}), do: Enum.flat_map(args, &vars/1)
  defp read({:compare, _op, left, right, _path}), do: vars(left) ++ vars(right)

  defp read({:aggregate, _var, _op, target, inner, _path}),
    do: vars(target) ++ Enum.flat_map(inner, &read/1)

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
            bound: Map.put(found.bound, var, true),
            assigned: [{var, path} | found.assigned]
        }

      taken = destructure(left, right, found.bound) || destructure(right, left, found.bound) ->
        {tuple, elements} = taken
        found = %{found | consumed: Map.put(found.consumed, index, true)}

        elements
        |> Enum.with_index()
        |> Enum.reduce(found, &take_apart(&1, tuple, path, &2))

      matched = match(left, right, found.bound) || match(right, left, found.bound) ->
        {value, pattern} = matched

        %{
          found
          | consumed: Map.put(found.consumed, index, true),
            filters: [{:compare, :unify, value, pattern, path} | found.filters],
            bound: Enum.reduce(pattern_vars(pattern), found.bound, &Map.put(&2, &1, true))
        }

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

  # `value = term`, where everything `value` reads is bound and the term
  # names a variable nothing has bound, or holds `_`: the term is a
  # pattern, and the equality binds what it names.
  defp match(value, pattern, bound) do
    if IR.term?(pattern) and not IR.term?(value) and binds?(pattern, bound) and
         Enum.all?(vars(value), &is_map_key(bound, &1)),
       do: {value, pattern}
  end

  # A term binds when a variable in a place it can bind is unbound, and
  # can be matched once every variable it only reads is bound.
  defp binds?(pattern, bound) do
    open = pattern_vars(pattern)

    Enum.any?(open, &(not is_map_key(bound, &1))) and
      Enum.all?(vars(pattern) -- open, &is_map_key(bound, &1))
  end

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
        if IR.holds_term?(other) and binds?(other, found.bound) do
          %{
            found
            | filters: [{:compare, :unify, projection, other, path} | found.filters],
              bound: Enum.reduce(pattern_vars(other), found.bound, &Map.put(&2, &1, true))
          }
        else
          %{found | filters: [{:compare, :eq, projection, other, path} | found.filters]}
        end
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

  # A range's variable is bound by the range, and stays a variable. Any
  # other value a range is held to is only tested.
  defp replace_pred({:compare, :range, %IR.Var{} = var, range, path}, resolved),
    do: {:compare, :range, var, replace(range, resolved), path}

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
          %struct{} = value when struct in [IR.Var, IR.Int, IR.Str, IR.Bool, IR.Float] ->
            value

          # A union value or a list is a value however it is written.
          %struct{} = value when struct in [IR.Construct, IR.Cons, IR.Nil] ->
            value

          _computed ->
            throw({:computed_in_atom, var.name, path})
        end

      %struct{} = term when struct in [IR.Construct, IR.Cons] ->
        replace(term, resolved)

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

  defp replace(%struct{} = term, resolved) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &replace(&1, resolved))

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
      is a fact of its relation. A union value or a list of constants
      is a constant, as it is in a fact (`H0308`); a record is not, and
      a fact holds none;
    * `:no_rows` — nothing is left to test and its head is not constants.
  """
  @spec fold(rule()) :: {:keep, rule()} | :drop | :fact | :no_rows
  def fold(%{args: args, body: body} = rule) do
    args = Enum.map(args, &fold_value/1)
    body = fold_body(body)
    verdicts = Enum.map(body, &constant_compare/1)
    constant_head? = Enum.all?(args, &(constant?(&1) or (IR.term?(&1) and ground?(&1))))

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

  defp fold_value(%struct{} = term) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &fold_value/1)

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

  # Two floats compare at the width FlowLog gave them, which nothing here
  # says: the comparison is evaluated where it holds, or fails, at both.
  defp constant_compare({:compare, op, %IR.Float{text: a}, %IR.Float{text: b}, _path})
       when is_atom(op) do
    with {a, ""} <- Float.parse(a),
         {b, ""} <- Float.parse(b),
         {:ok, narrow_a} <- narrowed(a),
         {:ok, narrow_b} <- narrowed(b),
         verdict = ordered(op, a, b),
         true <- verdict == ordered(op, narrow_a, narrow_b) do
      verdict
    else
      _unread_or_by_width -> nil
    end
  end

  defp constant_compare(_other), do: nil

  # A float as an `f32` holds it, where one does.
  defp narrowed(float) do
    <<narrow::float-32>> = <<float::float-32>>
    {:ok, narrow}
  rescue
    ArgumentError -> :error
  end

  defp ordered(:eq, a, b), do: a == b
  defp ordered(:ne, a, b), do: a != b
  defp ordered(:lt, a, b), do: a < b
  defp ordered(:le, a, b), do: a <= b
  defp ordered(:gt, a, b), do: a > b
  defp ordered(:ge, a, b), do: a >= b
end
