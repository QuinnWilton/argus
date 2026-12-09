defmodule Herbrand.Reference.Inline do
  @moduledoc false

  # Inline relations as the reference engine reads them: from their
  # definition (`docs/herbrand/semantics.md`, "Inline relations") and
  # through no pass, so that `Herbrand.Pass.Inline` is held to something
  # that is not itself.
  #
  # The pass writes a program an engine can run well: it puts the
  # reader's values where the rule's variables stood, drops what the
  # reader does not read, and writes a negated test as the opposite
  # comparisons. None of that is done here. Each reading below is the
  # sentence of the definition, said with a literal the engine already
  # evaluates.
  #
  # ## A positive atom
  #
  # The atom means one alternative for each rule of the relation: the
  # rule's body, its variables kept apart from the reader's, and each
  # argument of the atom held equal to what the rule's head has in that
  # column. So the atom is read as a disjunction of those, every
  # variable of a rule renamed to one no written rule can name
  # (`x'1`), and each column an equality `argument = head's value`. The
  # reader's bindings reach the rule's body through the equalities, and
  # the body's reach the reader the same way, in whichever order the
  # plan finds values.
  #
  # A `_` among the arguments reads nothing of its column, which has a
  # value in every row all the same: where the head computes one there,
  # the equality is `_ = head's value`, which holds where the value is
  # one. Where the head holds a variable there is nothing to compute:
  # the variable has the value the rule's body gives it, and a `_` says
  # nothing of it.
  #
  # ## A negated atom of a predicate
  #
  # A relation whose rules only test what they are given is a predicate
  # (`predicate?/1`), and `not p(x)` with a value in every column holds
  # where no rule of `p` holds of those values. That is asked as it is
  # said: each argument has a value, and for each rule the count of the
  # ways it holds of them is 0. A rule's disjunction is counted
  # alternative by alternative, since none holds where no alternative
  # does.
  #
  # ## Every other reading
  #
  # An atom inside an aggregate, and any other negated atom, read the
  # relation its rules derive. So every inline relation stays in the
  # program as a relation that is not inline, with its rules (their own
  # inline atoms read as above), and the plan computes it where an
  # output comes to depend on it and nowhere else.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Reference.Error

  @typep rule :: {head :: [IR.expr()], body :: [IR.literal()]}
  @typep env :: %{rules: %{String.t() => [rule()]}, predicates: %{String.t() => true}}

  @doc """
  A flat program with its inline relations read as the definition says:
  no relation of the answer is inline. Raises
  `Herbrand.Reference.Error` for an inline relation that reads itself.
  """
  @spec read(IR.Program.t()) :: IR.Program.t()
  def read(%IR.Program{statements: statements} = program) do
    case rules(statements) do
      rules when map_size(rules) == 0 ->
        program

      rules ->
        predicates =
          for {key, own} <- rules, Enum.all?(own, &predicate?/1), into: %{}, do: {key, true}

        env = %{rules: rules, predicates: predicates}

        statements =
          Enum.map(statements, fn
            %IR.Relation{inline: true} = relation ->
              %{relation | inline: false}

            %IR.Rule{body: body} = rule ->
              {body, _next} = body(body, env, [], 1)
              %{rule | body: body}

            other ->
              other
          end)

        %{program | statements: statements}
    end
  end

  # Each inline relation's rules, by its key: a rule of several heads is
  # one for each, and a fact is a rule with no body.
  defp rules(statements) do
    inline =
      for %IR.Relation{name: name, inline: true} <- statements, into: %{}, do: {key(name), []}

    statements
    |> Enum.flat_map(fn
      %IR.Rule{heads: heads, body: body} ->
        for %IR.Atom{relation: name, args: args} <- heads, is_list(args), do: {name, {args, body}}

      %IR.Fact{relation: name, args: args} when is_list(args) ->
        [{name, {args, []}}]

      _other ->
        []
    end)
    |> Enum.reduce(inline, fn {name, rule}, inline ->
      if is_map_key(inline, key(name)),
        do: Map.update!(inline, key(name), &(&1 ++ [rule])),
        else: inline
    end)
  end

  # ---------------------------------------------------------------------------
  # A body read
  # ---------------------------------------------------------------------------

  # `stack` is the inline relations being read, innermost first, and
  # `next` the number the next rule read takes for its variables.
  @spec body([IR.literal()], env(), [String.t()], pos_integer()) ::
          {[IR.literal()], pos_integer()}
  defp body(literals, env, stack, next),
    do: Enum.flat_map_reduce(literals, next, &literal(&1, env, stack, &2))

  defp literal(%IR.Atom{relation: name, args: args} = atom, env, stack, next)
       when is_list(args) do
    case env.rules[key(name)] do
      nil ->
        {[atom], next}

      rules ->
        if key(name) in stack do
          raise Error,
            kind: :unstratified,
            message: "the inline relation `#{name}` reads itself"
        end

        {alternatives, next} =
          Enum.map_reduce(rules, next, fn rule, next ->
            {head, own} = apart(rule, next)
            held = held(args, head, own)
            {own, next} = body(own, env, [key(name) | stack], next + 1)
            {held ++ own, next}
          end)

        {[%IR.Or{alternatives: alternatives}], next}
    end
  end

  defp literal(%IR.Not{literal: %IR.Atom{relation: name, args: args}} = negation, env, _, next)
       when is_list(args) do
    if is_map_key(env.predicates, key(name)) and not Enum.any?(args, &blank?/1) do
      # Each count is over variables of its own: one two counts named
      # would be one the rule holds outside either.
      ways =
        for {head, own} <- env.rules[key(name)], tests <- conjunctions(own), do: {head, tests}

      {none, next} =
        Enum.map_reduce(ways, next, fn way, next ->
          {head, tests} = apart(way, next)
          {no_way(held(args, head, tests) ++ tests), next + 1}
        end)

      {Enum.map(args, &valued/1) ++ none, next}
    else
      {[negation], next}
    end
  end

  defp literal(%IR.Or{alternatives: alternatives} = disjunction, env, stack, next) do
    {alternatives, next} = Enum.map_reduce(alternatives, next, &body(&1, env, stack, &2))
    {[%{disjunction | alternatives: alternatives}], next}
  end

  defp literal(other, _env, _stack, next), do: {[other], next}

  # Each argument held equal to the head's value in its column. A `_`
  # against a head's variable reads nothing of it: the body says what
  # the variable is, or the other columns that hold it do. Nor does one
  # against a value of the head's variables that always has one
  # (`as(y, int32)`): it says nothing of them, and always holds. And a
  # variable of the head named once among the columns that are read
  # and the body is held to nothing else: the rule says nothing of that
  # column, and holds whatever its reader has there, a variable nothing
  # gives a value included. A variable the head holds twice is one of
  # those where the reader has `_` in one of the two columns.
  defp held(args, head, body) do
    read = Enum.zip(args, head)
    read = Enum.reject(read, fn {arg, value} -> unread?(arg, value) end)
    named = Enum.frequencies(Enum.flat_map(Enum.map(read, &elem(&1, 1)) ++ body, &IR.variables/1))

    for {arg, value} <- read,
        not (is_struct(value, IR.Var) and named[value.name] == 1),
        do: %IR.Compare{op: :eq, left: arg, right: value}
  end

  defp unread?(%IR.Wildcard{}, value), do: given?(value, IR.variables(value))
  defp unread?(_arg, _value), do: false

  # A value has a value: it is equal to something.
  defp valued(value), do: %IR.Compare{op: :eq, left: %IR.Wildcard{}, right: value}

  # A conjunction holds in no way: the count of the ways it holds is 0.
  defp no_way(literals) do
    %IR.Compare{
      op: :eq,
      left: %IR.Int{value: 0},
      right: %IR.Aggregate{op: :count, target: nil, body: literals}
    }
  end

  # The conjunctions a body of tests stands for, one for each choice of
  # an alternative of each of its disjunctions.
  defp conjunctions(literals) do
    Enum.reduce(literals, [[]], fn
      %IR.Or{alternatives: alternatives}, so_far ->
        for held <- so_far, alternative <- alternatives, more <- conjunctions(alternative) do
          held ++ more
        end

      literal, so_far ->
        Enum.map(so_far, &(&1 ++ [literal]))
    end)
  end

  defp blank?(%IR.Wildcard{}), do: true
  defp blank?(%IR.Aggregate{}), do: false
  defp blank?(value), do: value |> IR.parts() |> Enum.any?(&blank?/1)

  # ---------------------------------------------------------------------------
  # A rule's variables, kept apart
  # ---------------------------------------------------------------------------

  # A rule with every variable it names renamed for the `n`th reading.
  # No written variable holds a `'`, so the name is no reader's and no
  # other reading's.
  defp apart({head, body}, n),
    do: {Enum.map(head, &rename(&1, n)), Enum.map(body, &rename_literal(&1, n))}

  defp rename_literal(%IR.Atom{args: args} = atom, n) when is_list(args),
    do: %{atom | args: Enum.map(args, &rename(&1, n))}

  defp rename_literal(%IR.Atom{args: {:named, named}} = atom, n),
    do: %{atom | args: {:named, for({name, value} <- named, do: {name, rename(value, n)})}}

  defp rename_literal(%IR.Not{literal: literal} = negation, n),
    do: %{negation | literal: rename_literal(literal, n)}

  defp rename_literal(%IR.Or{alternatives: alternatives} = disjunction, n) do
    alternatives = Enum.map(alternatives, fn all -> Enum.map(all, &rename_literal(&1, n)) end)
    %{disjunction | alternatives: alternatives}
  end

  defp rename_literal(%{left: left, right: right} = test, n),
    do: %{test | left: rename(left, n), right: rename(right, n)}

  defp rename(%IR.Var{name: name} = var, n), do: %{var | name: "#{name}'#{n}"}

  defp rename(%IR.Aggregate{target: target, body: body} = aggregate, n) do
    %{
      aggregate
      | target: target && rename(target, n),
        body: Enum.map(body, &rename_literal(&1, n))
    }
  end

  defp rename(value, n), do: IR.map_parts(value, &rename(&1, n))

  # ---------------------------------------------------------------------------
  # Predicates
  # ---------------------------------------------------------------------------

  # Whether a rule only tests what it is given (`inline.negated`): its
  # head is its variables and values of them, its body comparisons and
  # string tests of them with `or` and `not` among them, and every value
  # it names always has a value.
  @spec predicate?(rule()) :: boolean()
  defp predicate?({head, body}) do
    given = for %IR.Var{name: name} <- head, do: name
    Enum.all?(head, &given?(&1, given)) and Enum.all?(body, &test?(&1, given))
  end

  defp test?(%IR.Compare{left: left, right: right}, given),
    do: given?(left, given) and given?(right, given)

  defp test?(%IR.StringConstraint{left: left, right: right}, given),
    do: given?(left, given) and given?(right, given)

  defp test?(%IR.Not{literal: %IR.StringConstraint{} = test}, given), do: test?(test, given)

  defp test?(%IR.Or{alternatives: alternatives}, given),
    do: Enum.all?(alternatives, fn all -> Enum.all?(all, &test?(&1, given)) end)

  defp test?(_atom_or_its_negation, _given), do: false

  # The operators and functions that have a value for every value of
  # what they are given, at any type.
  @total_ops [:band, :bor, :bxor, :bshr, :bshru]
  @total_calls ~w[cat strlen to_string hash min max]

  # A value of the head's variables that always has one.
  defp given?(%IR.Var{name: name}, given), do: name in given

  defp given?(%struct{}, _given) when struct in [IR.Int, IR.Str, IR.Bool, IR.Float, IR.Nil],
    do: true

  defp given?(%IR.BinOp{op: op, left: left, right: right}, given) when op in @total_ops,
    do: given?(left, given) and given?(right, given)

  defp given?(%IR.BinOp{op: op, left: left, right: %IR.Int{value: by}}, given)
       when op in [:div, :mod] and by > 0,
       do: given?(left, given)

  defp given?(%IR.Call{name: name, args: args}, given) when name in @total_calls,
    do: Enum.all?(args, &given?(&1, given))

  defp given?(%struct{} = value, given)
       when struct in [IR.Tuple, IR.Construct, IR.Cons, IR.Cast],
       do: value |> IR.parts() |> Enum.all?(&given?(&1, given))

  defp given?(_other, _given), do: false
end
