defmodule Herbrand.Pass.Inline do
  @moduledoc false

  # Writes each inline relation into the rules that read it.
  #
  # A relation declared `inline: true` is never computed. A rule that
  # reads it means what it would with the atom replaced by the relation's
  # rules: one rule for each of them, with the bodies of the two joined
  # and the relation's columns held to the atom's arguments
  # (`docs/herbrand/semantics.md`, "Inline relations"). So
  #
  #     relation known(size: size, value: number), inline: true
  #
  #     rule known(size, value) do
  #       size = {value, []}
  #       value > 0
  #     end
  #
  #     rule fits(left, right) do
  #       demand(left, right)
  #       known(left, one)
  #       known(right, other)
  #       one <= other
  #     end
  #
  # becomes
  #
  #     rule fits(left, right) do
  #       demand(left, right)
  #       left = {one, []}
  #       one > 0
  #       right = {other, []}
  #       other > 0
  #       one <= other
  #     end
  #
  # An inline rule's variables are the reader's where the atom gives
  # them, and new ones elsewhere, named for the rule's own (`value_1`).
  # A column the rule computes (`known(size, value + 1)`) is an equality
  # of the atom's argument with the value. A relation of several rules
  # makes a rule of its reader for each, and so do several inline atoms
  # for each choice among them. A rule whose head holds a constant where
  # the atom holds another is no rule of the reader at all.
  #
  # ## What is not written in
  #
  # A negated atom, and an atom of an aggregate, test whether rows exist,
  # and a rule's body written in their place would say something else
  # where it names variables of its own. Such a reader reads the relation
  # as a relation: the pass keeps it, without `inline:`, with its own
  # rules (their inline atoms written in). `Herbrand.Check` holds a
  # relation read so to stand alone, every variable of its heads bound
  # by its bodies (`H132`).
  #
  # Every other inline relation is gone from the lowered program, with
  # its rules and facts.
  #
  # ## A rule that needs its reader
  #
  # An inline relation's rule may leave its head's variables to the rule
  # that reads it (`known` above binds `size` nowhere). It is only ever
  # read where something does bind them, which the checker tells on the
  # rule written out (`H030`, `H031`, at the atom that reads it).
  #
  # The pass reads a program whose components are instantiated
  # (`Herbrand.Pass.Instantiate`), and `Herbrand.Pass` instantiates one
  # that has both.

  @behaviour Herbrand.Pass

  alias Herbrand.IR

  @typedoc """
  The inline relations of a program, by key: each one's rules, a rule
  as its head's arguments and its body (a fact has no body), and
  whether some reader reads it as a relation.
  """
  @type env :: %{String.t() => %{rules: [{[IR.expr()], [IR.literal()]}], kept?: boolean()}}

  @impl true
  def feature, do: :inline

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.Relation{inline: inline?}), do: inline?
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @impl true
  def lower(%IR.Program{statements: statements}) do
    for %IR.Component{name: name} <- statements do
      raise ArgumentError,
            "the component `#{name}` is not instantiated; inline relations are written in " <>
              "in a program with none (`Herbrand.Pass.Instantiate`)"
    end

    env = env(statements)

    # What a statement becomes stands where the statement stood: a
    # reader's rules, each with an inline relation's rule written in,
    # are the reader's.
    {statements, sources} =
      statements
      |> Enum.with_index()
      |> Enum.flat_map(fn {statement, index} ->
        Enum.map(lowered(statement, env), &{&1, index})
      end)
      |> Enum.unzip()

    {%IR.Program{statements: statements}, sources}
  end

  defp lowered(statement, env) do
    case statement do
      %IR.Relation{name: name, inline: true} = relation ->
        if env[key(name)].kept?, do: [%{relation | inline: false}], else: []

      %IR.Fact{relation: name} = fact ->
        if gone?(name, env), do: [], else: [fact]

      %IR.Rule{heads: heads, body: body} = rule ->
        case Enum.reject(heads, &gone?(&1.relation, env)) do
          [] ->
            []

          heads ->
            rule = %{rule | heads: heads}

            if reads?(body, env),
              do:
                for(
                  {literals, _paths} <- written(rule, env),
                  do: unnamed(%{rule | body: literals})
                ),
              else: [rule]
        end

      other ->
        [other]
    end
  end

  # A written rule with `_` for each variable it names once, as an
  # argument of a positive atom. Writing a rule out takes its
  # disjunctions apart, and an alternative may leave a variable that
  # only another alternative read: the same rule to an engine, and a
  # variable named once to whoever reads the lowered program back.
  defp unnamed(%IR.Rule{body: body} = rule) do
    counts = rule |> Herbrand.Pass.variables() |> Enum.frequencies()

    body =
      Enum.map(body, fn
        %IR.Atom{args: args} = atom ->
          args =
            Enum.map(args, fn
              %IR.Var{name: name} = var ->
                if counts[name] == 1, do: %IR.Wildcard{}, else: var

              other ->
                other
            end)

          %{atom | args: args}

        other ->
          other
      end)

    %{rule | body: body}
  end

  # Whether a relation is an inline one that nothing reads as a relation.
  defp gone?(name, env), do: match?(%{kept?: false}, env[key(name)])

  defp key(name), do: String.downcase(name)

  # ---------------------------------------------------------------------------
  # The inline relations
  # ---------------------------------------------------------------------------

  @doc """
  The inline relations of a flat program's statements (`t:env/0`).
  """
  @spec env([IR.statement()]) :: env()
  def env(statements) do
    inline =
      for %IR.Relation{name: name, inline: true} <- statements, into: %{}, do: {key(name), []}

    rules =
      Enum.reduce(statements, inline, fn
        %IR.Rule{heads: heads, body: body}, acc ->
          Enum.reduce(heads, acc, fn %IR.Atom{relation: name, args: args}, acc ->
            if is_map_key(acc, key(name)),
              do: Map.update!(acc, key(name), &[{args, body} | &1]),
              else: acc
          end)

        %IR.Fact{relation: name, args: args}, acc ->
          if is_map_key(acc, key(name)),
            do: Map.update!(acc, key(name), &[{args, []} | &1]),
            else: acc

        _other, acc ->
          acc
      end)

    tested = tested(statements, inline)

    Map.new(rules, fn {key, rules} ->
      {key, %{rules: Enum.reverse(rules), kept?: is_map_key(tested, key)}}
    end)
  end

  # The inline relations some negated atom or some aggregate reads.
  defp tested(statements, inline) do
    for %IR.Rule{heads: heads, body: body} <- statements,
        {how, name} <- IR.body_references(body) ++ IR.head_references(heads),
        how != :positive,
        is_map_key(inline, key(name)),
        into: %{},
        do: {key(name), true}
  end

  @doc """
  The inline relations each inline relation's rules read, by key: what
  a cycle of is a relation written into itself for ever.
  """
  @spec reads(env()) :: %{String.t() => [String.t()]}
  def reads(env) do
    Map.new(env, fn {key, %{rules: rules}} ->
      read =
        for {_args, body} <- rules,
            {_how, name} <- IR.body_references(body),
            is_map_key(env, key(name)),
            uniq: true,
            do: key(name)

      {key, read}
    end)
  end

  @doc "Whether a body reads an inline relation with a positive atom, at any depth of `or`."
  @spec reads?([IR.literal()], env()) :: boolean()
  def reads?(body, env) do
    Enum.any?(body, fn
      %IR.Atom{relation: name} -> is_map_key(env, key(name))
      %IR.Or{alternatives: alternatives} -> Enum.any?(alternatives, &reads?(&1, env))
      _other -> false
    end)
  end

  # ---------------------------------------------------------------------------
  # Writing a body out
  # ---------------------------------------------------------------------------

  @doc """
  The conjunctions a rule's body stands for with every positive atom of
  an inline relation written out: one for each alternative of its
  disjunctions and each rule of each inline relation it reads. Each is
  its literals and, beside them, the path of the written literal each
  came from (`t:Herbrand.IR.id/0`, below the rule): a literal of an
  inline relation's rule has the path of the atom that read it.

  Raises `ArgumentError` for an inline relation that reads itself,
  which `Herbrand.Check` refuses (`H131`).
  """
  @spec written(IR.Rule.t(), env()) :: [{[IR.literal()], [IR.id()]}]
  def written(%IR.Rule{body: body} = rule, env) do
    taken = rule |> Herbrand.Pass.variables() |> Map.from_keys(true)
    {alternatives, _state} = alternatives(body, [], nil, env, %{taken: taken, next: 1, stack: []})
    Enum.map(alternatives, &Enum.unzip/1)
  end

  # Each alternative as `{literal, path}` pairs. `fixed` is the path
  # every literal takes inside an inline relation's rule, or `nil` in
  # the rule as written, where a literal's path is its own.
  defp alternatives(literals, prefix, fixed, env, state) do
    {reversed, state} =
      literals
      |> Enum.with_index()
      |> Enum.reduce({[[]], state}, fn {literal, index}, {acc, state} ->
        path = fixed || prefix ++ [{:body, index}]
        {suffixes, state} = literal(literal, path, fixed, env, state)
        {for(body <- acc, suffix <- suffixes, do: Enum.reverse(suffix, body)), state}
      end)

    {Enum.map(reversed, &Enum.reverse/1), state}
  end

  defp literal(%IR.Or{alternatives: nested}, path, fixed, env, state) do
    nested
    |> Enum.with_index()
    |> Enum.flat_map_reduce(state, fn {alternative, alt}, state ->
      alternatives(alternative, path ++ [{:alt, alt}], fixed, env, state)
    end)
  end

  defp literal(%IR.Atom{relation: name, args: args} = atom, path, _fixed, env, state) do
    case env[key(name)] do
      nil ->
        {[[{atom, path}]], state}

      %{rules: rules} ->
        if key(name) in state.stack do
          raise ArgumentError, "the inline relation `#{name}` reads itself"
        end

        inner = %{state | stack: [key(name) | state.stack]}

        {alternatives, inner} =
          Enum.flat_map_reduce(rules, inner, fn {head, body}, state ->
            case instance(args, head, body, state) do
              # A rule whose head holds another constant than the atom
              # asks for is no way the atom holds.
              {:never, state} -> {[], state}
              {literals, state} -> alternatives(literals, [], path, env, state)
            end
          end)

        {alternatives, %{inner | stack: state.stack}}
    end
  end

  defp literal(other, path, _fixed, _env, state), do: {[[{other, path}]], state}

  # One rule of an inline relation as the literals an atom of it stands
  # for: the equalities that hold its head to the atom's arguments, and
  # its body, in the reader's variables.
  defp instance(args, head, body, state) do
    n = state.next
    state = %{state | next: n + 1}
    occurrences = Enum.frequencies(Enum.flat_map(body, &literal_vars/1))
    outside = Map.from_keys(Enum.flat_map(body, &outer_vars/1), true)
    in_head = Enum.frequencies(Enum.flat_map(head, &all_vars/1))

    # The variables the rule names once in its head and once in its
    # body, there as an argument of a positive atom.
    unread =
      for %IR.Atom{args: args} <- body,
          %IR.Var{name: var} <- args,
          occurrences[var] == 1 and in_head[var] == 1,
          into: %{},
          do: {var, true}

    # A head's variable is the atom's argument, wherever the rule names it.
    {given, equalities, guards, state} =
      args
      |> Enum.zip(head)
      |> Enum.reduce({%{}, [], [], state}, fn
        # A column the reader does not read, which the rule only takes
        # from one atom, is a column of that atom nothing reads either:
        # `_` there, not a variable named once.
        {%IR.Wildcard{}, %IR.Var{name: var}}, {given, equalities, guards, state}
        when not is_map_key(given, var) and is_map_key(unread, var) ->
          {Map.put(given, var, %IR.Wildcard{}), equalities, guards, state}

        {%IR.Wildcard{}, %IR.Var{name: var}}, {given, equalities, guards, state}
        when not is_map_key(given, var) ->
          {name, state} = fresh(var, n, state)
          own = %IR.Var{name: name}

          # A variable only an aggregate of the rule names is one of its
          # groups, which the reader chooses. With `_` nothing chooses
          # one: the rule names it outside the aggregate still, so that
          # it stays a group, and one nothing binds.
          guards =
            if is_map_key(occurrences, var) and not is_map_key(outside, var),
              do: [%IR.Compare{op: :eq, left: own, right: own} | guards],
              else: guards

          {Map.put(given, var, own), equalities, guards, state}

        {%IR.Wildcard{}, _value}, acc ->
          acc

        {arg, %IR.Var{name: var}}, {given, equalities, guards, state}
        when not is_map_key(given, var) ->
          # A term is written wherever the variable stands, so a `_` in
          # it is named where that is more than once: it is one value.
          {arg, state} =
            if Map.get(occurrences, var, 0) > 1, do: named(arg, n, state), else: {arg, state}

          {Map.put(given, var, arg), equalities, guards, state}

        {arg, value}, {given, equalities, guards, state} ->
          {given, [{arg, value} | equalities], guards, state}
      end)

    # Every other variable of the rule is the rule's own.
    {renamed, state} =
      (Enum.flat_map(head, &all_vars/1) ++ Enum.flat_map(body, &literal_vars/1))
      |> Enum.uniq()
      |> Enum.reject(&is_map_key(given, &1))
      |> Enum.reduce({given, state}, fn var, {renamed, state} ->
        {name, state} = fresh(var, n, state)
        {Map.put(renamed, var, %IR.Var{name: name}), state}
      end)

    equalities = for {arg, value} <- Enum.reverse(equalities), do: {arg, replace(value, renamed)}

    if Enum.any?(equalities, &(constants(&1) == :differ)) do
      {:never, state}
    else
      # Two constants that are one say nothing.
      equalities =
        for {arg, value} = pair <- equalities,
            constants(pair) != :same,
            do: %IR.Compare{op: :eq, left: arg, right: value}

      {equalities ++ Enum.reverse(guards) ++ Enum.map(body, &replace_literal(&1, renamed)), state}
    end
  end

  # Whether an argument and a head's value are two constants, and then
  # whether they are one: decided here for integers, strings and
  # booleans, which are written one way.
  defp constants({%struct{value: a}, %struct{value: b}}) when struct in [IR.Int, IR.Str, IR.Bool],
    do: if(a == b, do: :same, else: :differ)

  defp constants(_pair), do: :open

  # A name no variable of the reader has, and none given out before.
  defp fresh(var, n, state) do
    name = "#{var}_#{n}"

    if is_map_key(state.taken, name),
      do: fresh(var <> "_", n, state),
      else: {name, %{state | taken: Map.put(state.taken, name, true)}}
  end

  # A term with each `_` in it named.
  defp named(%IR.Wildcard{}, n, state) do
    {name, state} = fresh("any", n, state)
    {%IR.Var{name: name}, state}
  end

  defp named(%struct{} = term, n, state) when struct in [IR.Construct, IR.Cons, IR.Tuple] do
    {parts, state} = Enum.map_reduce(IR.parts(term), state, &named(&1, n, &2))
    {put_parts(term, parts), state}
  end

  defp named(other, _n, state), do: {other, state}

  defp put_parts(%IR.Construct{} = term, args), do: %{term | args: args}
  defp put_parts(%IR.Cons{} = cell, [head, tail]), do: %{cell | head: head, tail: tail}
  defp put_parts(%IR.Tuple{} = tuple, elements), do: %{tuple | elements: elements}

  # ---------------------------------------------------------------------------
  # Variables
  # ---------------------------------------------------------------------------

  defp replace_literal(%IR.Atom{args: args} = atom, renamed),
    do: %{atom | args: Enum.map(args, &replace(&1, renamed))}

  defp replace_literal(%IR.Not{literal: literal} = negation, renamed),
    do: %{negation | literal: replace_literal(literal, renamed)}

  defp replace_literal(%IR.Or{alternatives: alternatives} = disjunction, renamed) do
    alternatives =
      Enum.map(alternatives, fn all -> Enum.map(all, &replace_literal(&1, renamed)) end)

    %{disjunction | alternatives: alternatives}
  end

  defp replace_literal(%{left: left, right: right} = literal, renamed),
    do: %{literal | left: replace(left, renamed), right: replace(right, renamed)}

  defp replace(%IR.Var{name: name} = var, renamed), do: Map.get(renamed, name, var)

  defp replace(%IR.Aggregate{target: target, body: body} = aggregate, renamed) do
    %{
      aggregate
      | target: target && replace(target, renamed),
        body: Enum.map(body, &replace_literal(&1, renamed))
    }
  end

  defp replace(value, renamed), do: IR.map_parts(value, &replace(&1, renamed))

  # Every variable of a value, an aggregate's included.
  defp all_vars(%IR.Var{name: name}), do: [name]

  defp all_vars(%IR.Aggregate{target: target, body: body}),
    do: if(target, do: all_vars(target), else: []) ++ Enum.flat_map(body, &literal_vars/1)

  defp all_vars(value), do: value |> IR.parts() |> Enum.flat_map(&all_vars/1)

  defp literal_vars(%IR.Atom{args: args}), do: Enum.flat_map(args, &all_vars/1)
  defp literal_vars(%IR.Not{literal: literal}), do: literal_vars(literal)

  defp literal_vars(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> Enum.flat_map(&literal_vars/1)

  defp literal_vars(%{left: left, right: right}), do: all_vars(left) ++ all_vars(right)

  # The variables a literal names outside any aggregate.
  defp outer_vars(%IR.Atom{args: args}), do: Enum.flat_map(args, &plain_vars/1)
  defp outer_vars(%IR.Not{literal: literal}), do: outer_vars(literal)

  defp outer_vars(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> Enum.flat_map(&outer_vars/1)

  defp outer_vars(%{left: left, right: right}), do: plain_vars(left) ++ plain_vars(right)

  defp plain_vars(%IR.Var{name: name}), do: [name]
  defp plain_vars(%IR.Aggregate{}), do: []
  defp plain_vars(value), do: value |> IR.parts() |> Enum.flat_map(&plain_vars/1)
end
