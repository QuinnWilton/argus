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
  # ## A negated test
  #
  # An inline relation whose rules only test what they are given (each
  # body comparisons and string tests of the head's variables, `or` and
  # `not` among them, and no atom) is a predicate, and its negation is
  # one too: `not p(x)` holds where no rule of `p` does, which is every
  # rule failing, each by some test of its own failing. So with
  #
  #     relation unresolved(name: symbol), inline: true
  #     rule unresolved(n), do: n = "dynamic"
  #     rule unresolved(n), do: match("via:.*", n)
  #
  # the literal `not unresolved(m)` is written as `m != "dynamic"` and
  # `not match("via:.*", m)`. A rule of several tests fails in as many
  # ways, and the reader is a rule for each choice of one way a rule.
  # A comparison's negation is the opposite comparison, which is exact
  # for every type where both sides have a value: floats order totally
  # (`docs/herbrand/semantics.md`). A side that may have none (arithmetic
  # that leaves its type's width, a division, `to_number`) makes the test
  # fail by having none, and the opposite comparison fails then too. So a
  # relation is such a predicate only where every value its rules test
  # always has one (`total?/1`); any other is read as a relation.
  # The atom gives every column a value (no `_`): a test of a column
  # nothing names would ask whether any value passes.
  #
  # ## What is not written in
  #
  # Any other negated atom, and an atom of an aggregate, test whether
  # rows exist, and a rule's body written in their place would say
  # something else where it names variables of its own. Such a reader
  # reads the relation as a relation: the pass keeps it, without
  # `inline:`, with its own rules (their inline atoms written in).
  # `Herbrand.Check` holds a relation read so to stand alone, every
  # variable of its heads bound by its bodies (`H132`).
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
  as its head's arguments and its body (a fact has no body), whether
  some reader reads it as a relation, and whether its rules only test
  what they are given, so that a negation of it is written in too.
  """
  @type env :: %{
          String.t() => %{
            rules: [{[IR.expr()], [IR.literal()]}],
            kept?: boolean(),
            test?: boolean()
          }
        }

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
      raise Herbrand.Pass.Error,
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

    tests = for {key, rules} <- rules, Enum.all?(rules, &test?/1), into: %{}, do: {key, true}
    tested = tested(statements, inline, tests)

    Map.new(rules, fn {key, rules} ->
      {key,
       %{
         rules: Enum.reverse(rules),
         kept?: is_map_key(tested, key),
         test?: is_map_key(tests, key)
       }}
    end)
  end

  # The inline relations read as relations: by an aggregate, or by a
  # negated atom that is not a negated test written in. Only a rule the
  # program keeps reads anything: a rule of a relation that is not
  # inline, and a rule of an inline relation such a rule reaches. An
  # inline relation nothing reaches is gone with its rules, and what
  # they would have read is read by nothing.
  defp tested(statements, inline, tests) do
    rules = for %IR.Rule{heads: heads, body: body} <- statements, do: {heads, body}

    reads = fn {heads, body} ->
      for {_how, name} <- IR.body_references(body) ++ IR.head_references(heads),
          is_map_key(inline, key(name)),
          do: key(name)
    end

    of_inline? = fn {heads, _body} ->
      Enum.all?(heads, &is_map_key(inline, key(&1.relation)))
    end

    {own, others} = Enum.split_with(rules, of_inline?)
    reached = reached(Enum.flat_map(others, reads), own, reads, %{})

    for {heads, body} = rule <- rules,
        not of_inline?.(rule) or Enum.any?(heads, &is_map_key(reached, key(&1.relation))),
        name <- as_relation(body, tests) ++ aggregated(heads),
        is_map_key(inline, key(name)),
        into: %{},
        do: {key(name), true}
  end

  # The inline relations among `frontier` and what their rules read, at
  # any depth.
  defp reached([], _own, _reads, seen), do: seen

  defp reached([name | rest], own, reads, seen) when is_map_key(seen, name),
    do: reached(rest, own, reads, seen)

  defp reached([name | rest], own, reads, seen) do
    read =
      for {heads, _body} = rule <- own,
          Enum.any?(heads, &(key(&1.relation) == name)),
          more <- reads.(rule),
          do: more

    reached(read ++ rest, own, reads, Map.put(seen, name, true))
  end

  # The relations a body reads other than by a positive atom, less the
  # negated tests (`negated_test?/2`).
  defp as_relation(body, tests) do
    Enum.flat_map(body, fn
      %IR.Atom{args: args} ->
        args |> IR.values() |> Enum.flat_map(&aggregate_reads/1)

      %IR.Not{literal: %IR.Atom{relation: name, args: args}} = negation ->
        if(negated_test?(negation, tests, :tests), do: [], else: [name]) ++
          (args |> IR.values() |> Enum.flat_map(&aggregate_reads/1))

      %IR.Not{literal: literal} ->
        as_relation([literal], tests)

      %IR.Or{alternatives: alternatives} ->
        Enum.flat_map(alternatives, &as_relation(&1, tests))

      %{left: left, right: right} ->
        aggregate_reads(left) ++ aggregate_reads(right)
    end)
  end

  defp aggregated(heads),
    do:
      for(
        %IR.Atom{args: args} <- heads,
        arg <- IR.values(args),
        name <- aggregate_reads(arg),
        do: name
      )

  # Every relation an aggregate inside a value reads, however.
  defp aggregate_reads(%IR.Aggregate{target: target, body: body}) do
    if(target, do: aggregate_reads(target), else: []) ++
      for({_how, name} <- IR.body_references(body), do: name)
  end

  defp aggregate_reads(value), do: value |> IR.parts() |> Enum.flat_map(&aggregate_reads/1)

  # Whether a negated atom is of a relation of tests and gives every
  # column a value.
  defp negated_test?(%IR.Not{literal: %IR.Atom{relation: name, args: args}}, tests, :tests),
    do: is_map_key(tests, key(name)) and not Enum.any?(IR.values(args), &blank?/1)

  defp blank?(%IR.Wildcard{}), do: true
  defp blank?(%IR.Aggregate{}), do: false
  defp blank?(value), do: value |> IR.parts() |> Enum.any?(&blank?/1)

  # Whether a rule only tests what its head is given: no atom, no
  # aggregate, no variable but the head's own, and no value that may
  # have none.
  defp test?({head, body}) do
    given = for %IR.Var{name: name} <- head, into: %{}, do: {name, true}

    Enum.all?(head, &tested_value?(&1, given)) and Enum.all?(body, &test_literal?(&1, given))
  end

  # The functions that have a value for every value of their arguments.
  @total_calls ~w[cat strlen to_string hash min max]

  # The operators that have a value for every value of their operands,
  # whatever type those are of.
  @total_ops [:band, :bor, :bxor, :bshr, :bshru]

  # Whether a value always has a value where its variables do. Nothing
  # here says which type a value is of, so arithmetic is taken as an
  # integer's, which leaves its width: `+`, `-`, `*`, `^` and a left
  # shift may have no value, and so may a division or a remainder but by
  # a constant above zero (by zero there is none, and the least integer
  # divided by -1 leaves the width).
  defp total?(%IR.BinOp{op: op, left: left, right: right}) when op in @total_ops,
    do: total?(left) and total?(right)

  defp total?(%IR.BinOp{op: op, left: left, right: %IR.Int{value: by}})
       when op in [:div, :mod] and by > 0,
       do: total?(left)

  defp total?(%IR.BinOp{}), do: false

  # A count always has a value. A `min` or a `max` over no match has
  # none, and neither has a sum that leaves its type's width.
  defp total?(%IR.Aggregate{op: op}), do: op == :count

  defp total?(%IR.Call{name: name, args: args}),
    do: name in @total_calls and Enum.all?(args, &total?/1)

  defp total?(value), do: value |> IR.parts() |> Enum.all?(&total?/1)

  defp test_literal?(%IR.Compare{left: left, right: right}, given),
    do: tested_value?(left, given) and tested_value?(right, given)

  defp test_literal?(%IR.StringConstraint{left: left, right: right}, given),
    do: tested_value?(left, given) and tested_value?(right, given)

  defp test_literal?(%IR.Not{literal: %IR.Atom{}}, _given), do: false
  defp test_literal?(%IR.Not{literal: literal}, given), do: test_literal?(literal, given)

  defp test_literal?(%IR.Or{alternatives: alternatives}, given),
    do: Enum.all?(alternatives, fn all -> Enum.all?(all, &test_literal?(&1, given)) end)

  defp test_literal?(%IR.Atom{}, _given), do: false

  defp tested_value?(%IR.Var{name: name}, given), do: is_map_key(given, name)
  defp tested_value?(%IR.Wildcard{}, _given), do: false
  defp tested_value?(%IR.Aggregate{}, _given), do: false
  defp tested_value?(%IR.Call{name: "range"}, _given), do: false

  defp tested_value?(value, given),
    do: total?(value) and value |> IR.parts() |> Enum.all?(&tested_value?(&1, given))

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

  @doc """
  Whether a body reads an inline relation in a way that is written in:
  with a positive atom, or with a negated atom of a relation of tests
  (`negated_test?/2`), at any depth of `or`.
  """
  @spec reads?([IR.literal()], env()) :: boolean()
  def reads?(body, env) do
    Enum.any?(body, fn
      %IR.Atom{relation: name} -> is_map_key(env, key(name))
      %IR.Not{literal: %IR.Atom{}} = negation -> negated_test?(negation, env)
      %IR.Or{alternatives: alternatives} -> Enum.any?(alternatives, &reads?(&1, env))
      _other -> false
    end)
  end

  @doc """
  Whether a negated atom is one the pass writes in: of an inline
  relation whose rules only test what they are given, with a value in
  every column.
  """
  @spec negated_test?(IR.Not.t(), env()) :: boolean()
  def negated_test?(%IR.Not{literal: %IR.Atom{relation: name}} = negation, %{} = env) do
    case env[key(name)] do
      %{test?: true} -> negated_test?(negation, %{key(name) => true}, :tests)
      _other -> false
    end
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

  Raises `Herbrand.Pass.Error` for an inline relation that reads itself,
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
          raise Herbrand.Pass.Error, "the inline relation `#{name}` reads itself"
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

  # A negated test: every rule of the relation fails, each by one of
  # the tests it comes to for these arguments failing.
  defp literal(
         %IR.Not{literal: %IR.Atom{relation: name, args: args}} = negation,
         path,
         _f,
         env,
         state
       ) do
    if negated_test?(negation, env) do
      %{rules: rules} = env[key(name)]

      {alternatives, state} =
        Enum.reduce(rules, {[[]], state}, fn {head, body}, {acc, state} ->
          case instance(args, head, body, state) do
            # A rule that cannot hold for these arguments fails of itself.
            {:never, state} ->
              {acc, state}

            {literals, state} ->
              {for(so_far <- acc, failing <- fails(literals), do: so_far ++ failing), state}
          end
        end)

      {Enum.map(alternatives, fn all -> Enum.map(all, &{&1, path}) end), state}
    else
      {[[{negation, path}]], state}
    end
  end

  defp literal(other, path, _fixed, _env, state), do: {[[{other, path}]], state}

  # The ways a conjunction of tests fails: one of its tests does. A
  # conjunction of no test holds, and fails in no way.
  defp fails(literals), do: Enum.flat_map(literals, &negated/1)

  # The ways a test fails, each a conjunction.
  @opposite %{eq: :ne, ne: :eq, lt: :ge, ge: :lt, gt: :le, le: :gt}

  defp negated(%IR.Compare{op: op} = compare), do: [[%{compare | op: Map.fetch!(@opposite, op)}]]
  defp negated(%IR.StringConstraint{} = constraint), do: [[%IR.Not{literal: constraint}]]
  defp negated(%IR.Not{literal: literal}), do: [[literal]]

  # A disjunction fails where each of its alternatives does.
  defp negated(%IR.Or{alternatives: alternatives}) do
    Enum.reduce(alternatives, [[]], fn alternative, acc ->
      for so_far <- acc, failing <- fails(alternative), do: so_far ++ failing
    end)
  end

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

        # A column the reader does not read still has a value in every
        # row of the relation: one the rule computes is held to have it.
        # An aggregate is written once: two of one spelling would share
        # the variables each is taken over, so a variable of the rule's
        # own is given the value instead.
        {%IR.Wildcard{}, value}, {given, equalities, guards, state} = acc ->
          cond do
            total?(value) ->
              acc

            aggregate_reads(value) != [] ->
              {name, state} = fresh("valued", n, state)
              {given, [{%IR.Var{name: name}, value} | equalities], guards, state}

            true ->
              {given, [{:valued, value} | equalities], guards, state}
          end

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

    equalities =
      for equality <- Enum.reverse(equalities) do
        case equality do
          {:valued, value} -> {replace(value, renamed), replace(value, renamed)}
          {arg, value} -> {arg, replace(value, renamed)}
        end
      end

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
