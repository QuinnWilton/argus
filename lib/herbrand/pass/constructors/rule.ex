defmodule Herbrand.Pass.Constructors.Rule do
  @moduledoc false

  # One rule or fact lowered: what takes its place
  # (`t:Herbrand.Pass.Constructors.Lowering.entry/0`). A rule is settled
  # (`Herbrand.Pass.Constructors.Settle`,
  # `Herbrand.Pass.Constructors.Unspelled`), each conjunction's terms
  # are taken apart, its negated and counted atoms and its comparisons
  # are read as ids, its head's terms are built
  # (`Herbrand.Pass.Constructors.Term`), and the rules that come of it
  # are put together: the rule, those that build its values ahead of it
  # (`Herbrand.Pass.Constructors.Hoist`), those that say a bound was
  # reached, and those that hold its compared terms.

  import Herbrand.Name, only: [key: 1]
  import Herbrand.Pass.Constructors.Lowering, only: [fresh: 2, put_type: 3, held: 2]

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Pass.Constructors.Context
  alias Herbrand.Pass.Constructors.Hoist
  alias Herbrand.Pass.Constructors.Lowering
  alias Herbrand.Pass.Constructors.Made
  alias Herbrand.Pass.Constructors.Settle
  alias Herbrand.Pass.Constructors.Term
  alias Herbrand.Pass.Constructors.Unspelled
  alias Herbrand.Typing
  alias Herbrand.Values.Schema

  @bound Made.bound()

  # A fact with its terms as ids, and the facts of their constructors'
  # relations where an output depends on the fact's relation.
  @doc false
  @spec fact(IR.Fact.t(), %{String.t() => true}, Context.t()) :: [Lowering.entry()]
  def fact(%IR.Fact{relation: relation, args: args} = fact, live, ctx) do
    if is_list(args) and Enum.any?(args, &IR.holds_term?/1) do
      %IR.Relation{fields: fields} = Map.fetch!(ctx.relations, key(relation))

      state = Lowering.fact(ctx)

      {args, state} =
        args
        |> Enum.zip(fields)
        |> Enum.map_reduce(state, fn {arg, field}, state ->
          Term.value(arg, IR.column_type(field.type), :build, state)
        end)

      built = if is_map_key(live, key(relation)), do: Enum.reverse(state.facts), else: []

      [{:keep, %{fact | args: args}} | built]
    else
      [{:keep, fact}]
    end
  end

  # A rule: itself where it holds no term, nothing where no output
  # depends on a head, and otherwise what each of its conjunctions is
  # lowered to. `helpers` counts the relations the program's rules have
  # made for their negated and counted atoms.
  @doc false
  @spec rule(IR.Rule.t(), %{String.t() => true}, non_neg_integer(), Context.t()) ::
          {[Lowering.entry()], non_neg_integer()}
  def rule(%IR.Rule{heads: heads, body: body} = rule, live, helpers, ctx) do
    cond do
      not holds_term?(rule) ->
        {[{:keep, rule}], helpers}

      not Enum.any?(heads, &is_map_key(live, key(&1.relation))) ->
        {[], helpers}

      true ->
        for %IR.Atom{args: {:named, _}} <- heads ++ atoms(body) do
          raise Herbrand.Pass.Error,
                "an atom names its arguments; a pass lowers a linked program (`Herbrand.Link`)"
        end

        case rule |> Unspelled.rewrite(ctx.schema) |> Pass.conjunctive() do
          # A value held apart from a term that spells every value of
          # its type: the rule derives nothing.
          [] ->
            {Enum.flat_map(heads, &held(&1.relation, ctx.limits)), helpers}

          conjunctions ->
            conjunctions
            |> Enum.filter(fn %IR.Rule{heads: [head]} -> is_map_key(live, key(head.relation)) end)
            |> Enum.flat_map_reduce(helpers, fn conjunctive, helpers ->
              at = Map.fetch!(ctx.level, key(hd(conjunctive.heads).relation))
              conjunction(conjunctive, at, helpers, ctx)
            end)
        end
    end
  end

  # The atoms of a body, negated ones among them.
  @doc false
  @spec atoms([IR.literal()]) :: [IR.Atom.t()]
  def atoms(literals) do
    Enum.flat_map(literals, fn
      %IR.Atom{} = atom -> [atom]
      %IR.Not{literal: %IR.Atom{} = atom} -> [atom]
      %IR.Or{alternatives: alternatives} -> Enum.flat_map(alternatives, &atoms/1)
      _other -> []
    end)
  end

  defp holds_term?(%IR.Rule{heads: heads, body: body}),
    do: Enum.any?(heads, &literal_holds?/1) or Enum.any?(body, &literal_holds?/1)

  defp literal_holds?(%IR.Atom{args: args}), do: args |> IR.values() |> Enum.any?(&expr_holds?/1)
  defp literal_holds?(%IR.Not{literal: literal}), do: literal_holds?(literal)

  defp literal_holds?(%IR.Or{alternatives: alternatives}),
    do: Enum.any?(alternatives, fn literals -> Enum.any?(literals, &literal_holds?/1) end)

  defp literal_holds?(%{left: left, right: right}), do: expr_holds?(left) or expr_holds?(right)

  defp expr_holds?(%IR.Aggregate{target: target, body: body}),
    do: (target != nil and expr_holds?(target)) or Enum.any?(body, &literal_holds?/1)

  defp expr_holds?(expr), do: IR.term?(expr) or Enum.any?(IR.parts(expr), &expr_holds?/1)

  # A rule of one head and one conjunction: the rules that take its
  # place, each with its level, and the relations made for its negated
  # and counted atoms.
  defp conjunction(%IR.Rule{} = rule, at, helpers, ctx) do
    case rule |> Settle.settle(ctx.schema) |> Unspelled.others(ctx.schema) do
      :never ->
        {held(hd(rule.heads).relation, ctx.limits), helpers}

      %IR.Rule{heads: [head], body: body} = rule ->
        state = types(body, Lowering.rule(rule, helpers, ctx))
        {first, state} = matches(body, state)
        # What the terms gave types to may give more, through equalities.
        state = carry(body, state)
        {second, state} = Enum.map_reduce(Enum.with_index(body), state, &tested(&1, first, &2))

        %IR.Relation{fields: fields} = Map.fetch!(ctx.relations, key(head.relation))

        {args, state} =
          head.args
          |> Enum.zip(fields)
          |> Enum.map_reduce(state, fn {arg, field}, state ->
            {arg, state} = counted(arg, state)
            Term.value(arg, IR.column_type(field.type), :build, state)
          end)

        # A value of a type with a bound is built when the rule derives
        # its row, and no sooner: a head's computed value that has none
        # for a binding must hold back the value's row as it holds back
        # the head's, so it is computed in the body.
        {args, state} =
          if state.strict?, do: Enum.map_reduce(args, state, &computed/2), else: {args, state}

        body = Enum.concat(second) ++ Enum.reverse(state.extra)

        # A value of a type with a limit, built in a recursion, is
        # built by a rule of its own and read back by the rule that
        # holds it: its constructor's relation is then inside the
        # recursion, where an engine counts it as it grows.
        {building, joined} =
          case Enum.reverse(state.joined) do
            [] ->
              {[], []}

            heads ->
              {[{:rule, at, unnamed(%IR.Rule{heads: heads, body: body})}],
               Enum.map(heads, fn %IR.Atom{relation: {:build, constructor}} = built ->
                 %{built | relation: {:built, constructor}}
               end)}
          end

        {hoisted, heads} = Hoist.split(Enum.reverse(state.heads), body, state)

        lowered = %{
          rule
          | heads: [%{head | args: args} | heads],
            body: body ++ joined
        }

        # A rule that would build a list its type has no room for
        # builds nothing: what is left of it says the bound is reached.
        rules =
          if state.over?,
            do: held(head.relation, ctx.limits),
            else: hoisted ++ building ++ [{:rule, at, unnamed(lowered)}]

        # A compared term is held apart wherever the body is read: by
        # the rule, and by what says a bound was reached in its place.
        {Enum.reverse(state.made) ++
           Enum.reverse(state.facts) ++
           past(body, Enum.reverse(state.bounds), at, state) ++
           rules ++ compared(body, at, state), state.helpers}
    end
  end

  # A head's argument with each value it computes computed in the body.
  defp computed(%struct{} = simple, state)
       when struct in [IR.Var, IR.Int, IR.Str, IR.Bool, IR.Float, IR.Wildcard],
       do: {simple, state}

  defp computed(%IR.Cast{expr: inner} = cast, state) do
    {inner, state} = computed(inner, state)
    {%{cast | expr: inner}, state}
  end

  defp computed(%IR.Tuple{elements: elements} = tuple, state) do
    {elements, state} = Enum.map_reduce(elements, state, &computed/2)
    {%{tuple | elements: elements}, state}
  end

  defp computed(value, state) do
    {name, state} = fresh(state, "value")
    var = %IR.Var{name: name}
    {var, %{state | extra: [%IR.Compare{op: :eq, left: var, right: value} | state.extra]}}
  end

  # For each list the rule builds of a type that bounds its length, the
  # rule that says the bound was reached: the rule's body, with the
  # list's length past its bound. No other list's bound is asked there,
  # so that a list inside one too long is still measured.
  defp past(_body, [], _at, _state), do: []

  defp past(body, bounds, at, state) do
    guards = for {length, max, _type} <- bounds, length != :always, do: Term.guard(length, max)
    open = body -- guards

    for {length, max, type} <- bounds do
      # A list of constants past its bound is past it wherever the
      # rule's body holds.
      over =
        if length == :always,
          do: [],
          else: [%IR.Compare{op: :gt, left: %IR.Var{name: length}, right: %IR.Int{value: max}}]

      reached = %IR.Rule{
        heads: [%IR.Atom{relation: @bound, args: [%IR.Str{value: type}]}],
        body: open ++ over
      }

      {:rule, at, unnamed(unread(reached, state.taken))}
    end
  end

  # The rule without the equalities that give a value to a variable of
  # the pass's own that nothing else in the rule names: an id nothing
  # reads is not computed.
  defp unread(%IR.Rule{body: body} = rule, taken) do
    counts = Enum.frequencies(Pass.variables(rule))

    kept =
      Enum.reject(body, fn
        %IR.Compare{op: :eq, left: %IR.Var{name: name}} -> name in taken and counts[name] == 1
        _other -> false
      end)

    if kept == body, do: rule, else: unread(%{rule | body: kept}, taken)
  end

  # A field the rule named in a term and nowhere else is named once in
  # the constructor's atom, where nothing reads it: it is `_` there, as
  # a rule module would have it written. So is a variable of a positive
  # atom that only another alternative of an `or` read: each alternative
  # is a rule of its own here (`Herbrand.Pass.conjunctive/1`), and in
  # the others the variable is named once.
  defp unnamed(%IR.Rule{body: body} = rule) do
    counts = Enum.frequencies(Pass.variables(rule))

    once = fn
      %IR.Var{name: name} = var -> if counts[name] == 1, do: %IR.Wildcard{}, else: var
      other -> other
    end

    body =
      Enum.map(body, fn
        %IR.Atom{relation: {:read, _constructor}, args: [id | columns]} = atom ->
          %{atom | args: [id | Enum.map(columns, once)]}

        %IR.Atom{relation: relation, args: args} = atom when is_binary(relation) ->
          %{atom | args: Enum.map(args, once)}

        literal ->
          literal
      end)

    %{rule | body: body}
  end

  # The type of each variable, as its places declare it
  # (`Herbrand.Typing`).
  defp types(body, state) do
    literals = written(state.rule.heads ++ body)
    %{state | types: Typing.variables(literals, state.ctx.typing, state.types)}
  end

  # What the variables typed since say of the others, through the
  # body's equalities.
  defp carry(body, state),
    do: %{state | types: Typing.variables(written(body), state.ctx.typing, state.types)}

  # The literals that name a relation of the program: an atom the pass
  # has made for a constructor names what it holds, and types nothing.
  defp written(literals) do
    Enum.filter(literals, fn
      %IR.Atom{relation: relation} -> is_binary(relation)
      %IR.Not{literal: %IR.Atom{relation: relation}} -> is_binary(relation)
      _other -> true
    end)
  end

  defp type_of(value, state), do: Typing.type_of(value, state.types, state.ctx.typing)

  # The body's positive atoms and its equalities with a term, lowered:
  # by each literal's index, what takes its place. An equality waits
  # until the type of its value is known, which another's term may say.
  defp matches(body, state) do
    {done, waiting, state} =
      body
      |> Enum.with_index()
      |> Enum.reduce({%{}, [], state}, fn
        # A test of a variable's id
        # (`Herbrand.Pass.Constructors.Unspelled`) reads no relation.
        {%IR.Atom{relation: {:other, _tag}}, _at}, acc ->
          acc

        {%IR.Atom{relation: relation, args: args} = atom, at}, {done, waiting, state} ->
          %IR.Relation{fields: fields} = Map.fetch!(state.ctx.relations, key(relation))

          {args, {more, state}} =
            args
            |> Enum.zip(fields)
            |> Enum.map_reduce({[], state}, fn {arg, field}, {more, state} ->
              type = IR.column_type(field.type)

              cond do
                not IR.term?(arg) ->
                  {arg, {more, state}}

                Normal.ground?(arg) ->
                  {id, state} = Term.value(arg, type, :compare, state)
                  {id, {more, state}}

                true ->
                  {name, state} = fresh(state, Term.stem(arg))
                  state = %{state | types: Map.put(state.types, name, type)}
                  {%IR.Var{name: name}, {[{at, %IR.Var{name: name}, arg} | more], state}}
              end
            end)

          {Map.put(done, at, [%{atom | args: args}]), Enum.reverse(more) ++ waiting, state}

        {%IR.Compare{op: :eq, left: left, right: right} = compare, at}, {done, waiting, state} ->
          cond do
            not (IR.holds_term?(left) or IR.holds_term?(right)) ->
              {done, waiting, state}

            Settle.structured?(right) ->
              {subject, state} = subject(left, state)
              {Map.put(done, at, subject.before), [{at, subject.var, right} | waiting], state}

            Settle.structured?(left) ->
              {subject, state} = subject(right, state)
              {Map.put(done, at, subject.before), [{at, subject.var, left} | waiting], state}

            true ->
              raise Herbrand.Pass.Error, "the pass cannot lower #{inspect(compare)}"
          end

        _other, acc ->
          acc
      end)

    take(Enum.reverse(waiting), done, carry(body, state), body)
  end

  # The value a term is held equal to, as a variable: itself, or a new
  # one bound to it.
  defp subject(%IR.Var{} = var, state), do: {%{var: var, before: []}, state}

  # A variable cast to the type it is compared at is the variable: an
  # id is the same id at every name of its type, and a variable can
  # stand in an atom that only tests where a value computed cannot.
  defp subject(%IR.Cast{expr: %IR.Var{name: name} = var, type: type}, state),
    do: {%{var: var, before: []}, put_type(state, name, type)}

  defp subject(value, state) do
    {name, state} = fresh(state, "value")
    var = %IR.Var{name: name}
    state = if type = type_of(value, state), do: put_type(state, name, type), else: state
    {%{var: var, before: [%IR.Compare{op: :eq, left: var, right: value}]}, state}
  end

  defp take([], done, state, _body), do: {done, state}

  defp take(waiting, done, state, body) do
    {left, done, state, progress?} =
      Enum.reduce(waiting, {[], done, state, false}, fn {at, var, pattern} = item,
                                                        {left, done, state, progress?} ->
        type = Map.get(state.types, var.name) || own_type(pattern, state)

        if type == nil do
          {[item | left], done, state, progress?}
        else
          {literals, more, state} = apart(var, pattern, type, at, state)
          done = Map.update(done, at, literals, &(&1 ++ literals))
          {Enum.reverse(more) ++ left, done, state, true}
        end
      end)

    cond do
      left == [] ->
        {done, state}

      progress? ->
        take(Enum.reverse(left), done, carry(body, state), body)

      true ->
        raise Herbrand.Pass.Error,
              "nothing says which list type a list is of: the program does not check " <>
                "(`Herbrand.Check`, H1109)"
    end
  end

  defp own_type(%IR.Construct{} = term, state) do
    case Schema.constructor(state.ctx.schema, term) do
      {:ok, %{type: type}} -> {:named, type}
      :error -> nil
    end
  end

  defp own_type(_pattern, _state), do: nil

  # A variable held equal to a term or to a tuple that holds terms: the
  # literals that say so, and the equalities left for the tuple's terms.
  defp apart(var, %IR.Tuple{elements: elements}, type, at, state) do
    fields =
      case Schema.kind(state.ctx.schema, type) do
        {:tuple, fields} when length(fields) == length(elements) -> fields
        _other -> raise Herbrand.Pass.Error, "a tuple is matched with a value of #{inspect(type)}"
      end

    {elements, {more, state}} =
      elements
      |> Enum.zip(fields)
      |> Enum.map_reduce({[], state}, fn {element, {_field, type}}, {more, state} ->
        cond do
          IR.holds_term?(element) ->
            {name, state} = fresh(state, Term.stem(element))
            state = put_type(state, name, type)
            {%IR.Var{name: name}, {[{at, %IR.Var{name: name}, element} | more], state}}

          is_struct(element, IR.Var) ->
            {element, {more, put_type(state, element.name, type)}}

          true ->
            {element, {more, state}}
        end
      end)

    literal = %IR.Compare{op: :eq, left: var, right: %IR.Tuple{elements: elements}}
    {[literal], Enum.reverse(more), state}
  end

  defp apart(var, term, type, _at, state) do
    {literals, state} = Term.pattern(term, var, type, state)
    {literals, [], state}
  end

  # A body literal as it stands once the body's terms are taken apart.
  defp tested({literal, at}, first, state) do
    case {first, literal} do
      {%{^at => literals}, _literal} ->
        {literals, state}

      {_first, %IR.Atom{relation: {:other, tag}, args: [value]}} ->
        {[Term.tagged(value, tag, :ne)], state}

      {_first, %IR.Not{literal: %IR.Atom{} = atom} = negation} ->
        {atom, state} = tests(atom, state)
        {[%{negation | literal: atom}], state}

      {_first, %IR.Compare{op: op, left: left, right: right} = compare} ->
        {left, state} = counted(left, state)
        {right, state} = counted(right, state)

        if op in [:eq, :ne] and (IR.holds_term?(left) or IR.holds_term?(right)),
          do: compared(compare, left, right, state),
          else: {[%{compare | left: left, right: right}], state}

      {_first, %IR.StringConstraint{left: left, right: right} = constraint} ->
        {left, state} = counted(left, state)
        {right, state} = counted(right, state)
        {[%{constraint | left: left, right: right}], state}

      {_first, other} ->
        {[other], state}
    end
  end

  # A comparison with a term on a side, both sides as ids.
  defp compared(compare, left, right, state) do
    type =
      type_of(left, state) || type_of(right, state) || own_type(left, state) ||
        own_type(right, state)

    if type == nil do
      raise Herbrand.Pass.Error,
            "nothing says which list type a list is of: the program does not check " <>
              "(`Herbrand.Check`, H1109)"
    end

    before = length(state.compared)
    mutual? = IR.holds_term?(left) and IR.holds_term?(right)

    {left, state} = Term.value(left, type, :compare, state)
    {right, state} = Term.value(right, type, :compare, state)
    compare = %{compare | left: left, right: right}

    # Two terms compared with each other are held apart from each
    # other: neither need be a value any row holds.
    mutual =
      if mutual? do
        new = Enum.take(state.compared, length(state.compared) - before)
        for {constructor, _id, _columns} <- new, do: constructor
      else
        []
      end

    {[compare], %{state | mutual: mutual ++ state.mutual, apart: [compare | state.apart]}}
  end

  # The aggregates of a value, each with the atoms of its body lowered.
  defp counted(%IR.Aggregate{body: body} = aggregate, state) do
    {body, state} =
      Enum.map_reduce(body, state, fn
        %IR.Atom{} = atom, state ->
          tests(atom, state)

        %IR.Not{literal: %IR.Atom{} = atom} = negation, state ->
          {atom, state} = tests(atom, state)
          {%{negation | literal: atom}, state}

        other, state ->
          {other, state}
      end)

    {%{aggregate | body: body}, state}
  end

  defp counted(%struct{} = value, state)
       when struct in [IR.BinOp, IR.Call, IR.Tuple, IR.Cast, IR.Construct, IR.Cons] do
    {parts, state} = Enum.map_reduce(IR.parts(value), state, &counted/2)
    {put_parts(value, parts), state}
  end

  defp counted(value, state), do: {value, state}

  defp put_parts(%IR.BinOp{} = op, [left, right]), do: %{op | left: left, right: right}
  defp put_parts(%IR.Call{} = call, args), do: %{call | args: args}
  defp put_parts(%IR.Tuple{} = tuple, elements), do: %{tuple | elements: elements}
  defp put_parts(%IR.Cast{} = cast, [inner]), do: %{cast | expr: inner}
  defp put_parts(%IR.Construct{} = term, args), do: %{term | args: args}
  defp put_parts(%IR.Cons{} = cell, [head, tail]), do: %{cell | head: head, tail: tail}

  # An atom that tests: negated, or in an aggregate. Its terms of
  # constants are ids, and a term the body takes apart is that id. With
  # any other term the atom is read through a relation of its own.
  defp tests(%IR.Atom{relation: relation, args: args} = atom, state) do
    %IR.Relation{fields: fields} = Map.fetch!(state.ctx.relations, key(relation))

    {simple, state} =
      args
      |> Enum.zip(fields)
      |> Enum.map_reduce(state, fn {arg, field}, state ->
        cond do
          not IR.term?(arg) -> {arg, state}
          is_map_key(state.memo, arg) -> {Map.fetch!(state.memo, arg), state}
          Normal.ground?(arg) -> Term.value(arg, IR.column_type(field.type), :compare, state)
          true -> {arg, state}
        end
      end)

    if Enum.any?(simple, &IR.term?/1) do
      {simple, state} =
        simple
        |> Enum.zip(fields)
        |> Enum.map_reduce(state, fn {arg, field}, state ->
          atomized(arg, IR.column_type(field.type), state)
        end)

      where(%{atom | args: simple}, fields, state)
    else
      {%{atom | args: simple}, state}
    end
  end

  # A term with each computed field given a variable of its own, bound
  # in the rule: the relation made for the atom holds that variable.
  defp atomized(%struct{} = term, type, state) when struct in [IR.Construct, IR.Cons] do
    constructor = Term.constructor!(term, type, state)

    {parts, state} =
      term
      |> IR.parts()
      |> Enum.zip(constructor.fields)
      |> Enum.map_reduce(state, fn {part, {_field, type}}, state ->
        atomized(part, type, state)
      end)

    {put_parts(term, parts), state}
  end

  defp atomized(%IR.Tuple{elements: elements} = tuple, type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        {elements, state} =
          elements
          |> Enum.zip(fields)
          |> Enum.map_reduce(state, fn {element, {_field, type}}, state ->
            atomized(element, type, state)
          end)

        {%{tuple | elements: elements}, state}

      _other ->
        {tuple, state}
    end
  end

  defp atomized(%struct{} = simple, _type, state)
       when struct in [IR.Var, IR.Wildcard, IR.Int, IR.Str, IR.Bool, IR.Nil],
       do: {simple, state}

  defp atomized(computed, type, state) do
    {name, state} = fresh(state, "field")
    var = %IR.Var{name: name}
    bind = %IR.Compare{op: :eq, left: var, right: computed}
    {var, put_type(%{state | extra: [bind | state.extra]}, name, type)}
  end

  # The relation made for an atom that tests terms: the atom's
  # variables, for the rows of its relation that match.
  defp where(%IR.Atom{relation: relation, args: args} = atom, fields, state) do
    typed =
      args
      |> Enum.zip(fields)
      |> Enum.flat_map(fn {arg, field} -> typed(arg, IR.column_type(field.type), state) end)
      |> Enum.uniq_by(&elem(&1, 0))

    name = "herbrand__where#{state.helpers}"

    {columns, row} =
      case typed do
        [] ->
          {[%IR.Field{name: "any", type: :symbol}], [%IR.Str{value: "any"}]}

        typed ->
          {for(
             {{_var, type}, at} <- Enum.with_index(typed),
             do: %IR.Field{name: "a#{at}", type: type}
           ), for({var, _type} <- typed, do: %IR.Var{name: var})}
      end

    declared = %IR.Relation{name: name, fields: columns}
    made = %IR.Rule{heads: [%IR.Atom{relation: name, args: row}], body: [atom]}
    ctx = Context.declare(state.ctx, declared)

    at = Map.get(ctx.level, key(relation), 0)
    {rules, helpers} = conjunction(made, at, state.helpers + 1, ctx)

    state = %{
      state
      | helpers: helpers,
        made: Enum.reverse(rules) ++ [{:keep, declared} | state.made],
        ctx: ctx
    }

    {%IR.Atom{relation: name, args: row}, state}
  end

  # Each variable of an atom's argument with the type of its place.
  defp typed(%IR.Var{name: name}, type, _state), do: [{name, type}]

  defp typed(%IR.Tuple{elements: elements}, type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        elements
        |> Enum.zip(fields)
        |> Enum.flat_map(fn {element, {_field, type}} -> typed(element, type, state) end)

      _other ->
        []
    end
  end

  defp typed(%struct{} = term, type, state) when struct in [IR.Construct, IR.Cons] do
    constructor = Term.constructor!(term, type, state)

    term
    |> IR.parts()
    |> Enum.zip(constructor.fields)
    |> Enum.flat_map(fn {part, {_field, type}} -> typed(part, type, state) end)
  end

  defp typed(other, _type, state) do
    for name <- IR.outer_variables(other) do
      case state.types do
        %{^name => type} ->
          {name, type}

        _unknown ->
          raise Herbrand.Pass.Error,
                "the pass cannot tell the type of `#{name}` in a negated or counted atom"
      end
    end
  end

  # What holds a rule's compared terms: a fact for each term of
  # constants, and for each computed one a rule of the rule's body.
  defp compared(body, at, state) do
    open = body -- state.apart

    {made, _state} =
      state.compared
      |> Enum.reverse()
      |> Enum.uniq()
      |> Enum.map_reduce(state, fn
        {constructor, %IR.Int{} = id, columns}, state ->
          {{:compared, constructor, [id | columns]}, state}

        {constructor, id, columns}, state ->
          {name, state} = fresh(state, "compared")
          var = %IR.Var{name: name}

          {columns, {binds, state}} =
            Enum.map_reduce(columns, {[], state}, fn column, {binds, state} ->
              if is_struct(column, IR.Var) or Term.constant?(column) do
                {column, {binds, state}}
              else
                {name, state} = fresh(state, "field")
                field = %IR.Var{name: name}
                {field, {[%IR.Compare{op: :eq, left: field, right: column} | binds], state}}
              end
            end)

          # A compared term may hold a value of a field's parent type:
          # the comparison is a join, which a subtype's column takes.
          # Its row is a head, which does not, so the value is read as
          # the field's type there.
          columns =
            Enum.zip_with(
              columns,
              Schema.columns(state.ctx.schema, constructor),
              fn column, %{type: type} ->
                if not Term.constant?(column) and Schema.subtype?(state.ctx.schema, type),
                  do: %IR.Cast{expr: column, type: type},
                  else: column
              end
            )

          rule = %IR.Rule{
            heads: [%IR.Atom{relation: {:compare, constructor}, args: [var | columns]}],
            body: open ++ Enum.reverse(binds) ++ [%IR.Compare{op: :eq, left: var, right: id}]
          }

          {{:rule, at, unnamed(unread(rule, state.taken))}, state}
      end)

    made ++ for(constructor <- Enum.uniq(state.mutual), do: {:mutual, constructor})
  end
end
