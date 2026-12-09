defmodule Herbrand.Test.GenerateDialect do
  @moduledoc """
  A generator of programs that use floats, ranges, inline relations and
  the functions between numeric types, with their inputs, for
  properties that hold the reference engine, the lowering passes and
  FlowLog to each other.

  It stands beside `Herbrand.Test.Generate`, which makes programs of
  everything FlowLog holds itself, and is made the same way: a program
  is read off a list of small integers, each one choice, and zero is
  always the plainest, so a failing program shrinks toward one rule
  that copies an input.

  ## What a program is

  Three inputs (pairs of numbers, pairs of floats, strings), up to two
  inline relations over numbers, and a chain of relations of two
  columns, numbers or floats, each with one or two rules that read the
  inputs and the relations before it. Every relation that is not
  inline is an output.

  ## What it covers

    * floats: `+ - * / %` over values that reach the infinities and the
      NaN, comparisons, equality, constants, `min` and `max`,
      aggregates over floats, and both zeros among the inputs;
    * `to_float` of a number and of a string that may spell none,
      `trunc` of a float that may hold no `int32`, and `to_string` of a
      float;
    * integer `/`, `%`, `band`, `bor`, `bxor`, `bshl`, `bshr`, `min` and
      `max`, where some have no value;
    * ranges of constants, of columns and of computed ends, upward,
      downward and empty, alone in a rule, two in one rule with the
      second reading the first, tested against a bound variable, and
      inside a recursion;
    * aggregates over two atoms and a comparison;
    * inline relations of one or two rules: facts, head expressions,
      rules that leave their variables to their reader, rules that
      compute one column from the other, a range, a negation or an
      aggregate inside (a count, and a greatest that some groups do
      not have), rules that only test what they are given, with `or`
      and with values that always have one, one inline relation reading
      another, a rule whose head holds a variable its body does not
      name (in one column, or in both); read positively, with a
      constant or `_` for an argument, with a variable nothing else
      gives a value where a rule says nothing of the column, in a
      recursion, where their rules stand alone by a negation and by a
      count, and where their rules only test by a negation that is read
      with nothing computed.

  `standalone?` says every inline relation of the program has rules
  that stand alone: such a program means the same with `inline` taken
  off, which holds the reference engine's reading of an inline relation
  (`Herbrand.Reference.Inline`) to its evaluation of an ordinary one.

  A range reads only relations whose numbers are small (`small?`
  below), so that no program asks for millions of rows.
  """

  alias Herbrand.IR

  @numbers [0, 1, 2, 3, -1, 5, -3, 9]
  @floats [0.0, 1.5, -0.0, -2.25, 0.1, 100.0, :nan, :infinity, :neg_infinity, 1.0e308, 3.0]
  @strings ["", "a", "1.5", "-2", "1e3", "x1", "007", "2147483648", "1e999", ".5"]

  @type generated :: %{
          program: IR.Program.t(),
          inputs: Herbrand.Reference.rows(),
          standalone?: boolean()
        }

  @doc "A generator of programs with their inputs."
  @spec program() :: StreamData.t(generated())
  def program do
    StreamData.integer(0..255)
    |> StreamData.list_of(length: 240)
    |> StreamData.map(&build/1)
  end

  @doc "The program a list of choices makes."
  @spec build([non_neg_integer()]) :: generated()
  def build(choices) do
    st = %{choices: choices, fresh: 0}
    {inputs, st} = inputs(st)

    sources = [
      %{name: "n", type: :int32, small?: true},
      %{name: "f", type: :f64, small?: false}
    ]

    {inline_count, st} = pick(st, 3)

    {inline, st} =
      Enum.reduce(List.duplicate(nil, inline_count), {[], st}, fn _, {inline, st} ->
        {relation, st} = inline_relation(length(inline), sources, inline, st)
        {inline ++ [relation], st}
      end)

    # At times an inline relation a rule of which says nothing of a
    # column, which `kept` then reads with that column unbound. One
    # whose head casts the variable is read by `kept` alone: another
    # reader with a variable against the cast and none against the
    # variable is refused (`H0602`), an equality gives no value through
    # a cast.
    {inline, apart, loose, st} =
      case pick(st, 4) do
        {3, st} ->
          {relation, st} = loose_relation(length(inline), sources, st)
          {read, st} = loose(relation, st)

          if relation.cast?,
            do: {inline, [relation], [read], st},
            else: {inline ++ [relation], [], [read], st}

        {_none, st} ->
          {inline, [], [], st}
      end

    {count, st} = pick(st, 5)

    {relations, _sources, _st} =
      Enum.reduce(0..count, {[], sources, st}, fn index, {relations, sources, st} ->
        {relation, st} = relation(index, sources, inline, st)
        {relations ++ [relation], sources ++ [relation.source], st}
      end)

    # An engine hosts a program that reads an input, and a program of
    # ranges alone reads none.
    statements =
      [
        decl("n", :int32, :mutable),
        %IR.Input{relation: "n"},
        decl("f", :f64, :mutable),
        %IR.Input{relation: "f"},
        %IR.Relation{name: "s", fields: [%IR.Field{name: "a", type: :symbol}], mode: :mutable},
        %IR.Input{relation: "s"}
      ] ++
        Enum.flat_map(inline ++ apart, & &1.statements) ++
        Enum.flat_map(relations, & &1.statements) ++
        [
          decl("kept", :int32),
          %IR.Output{relation: "kept"},
          %IR.Rule{
            heads: [atom("kept", [v("x"), v("y")])],
            body: [atom("n", [v("x"), v("y")])]
          }
          | loose
        ]

    %{
      program: %IR.Program{statements: statements},
      inputs: inputs,
      standalone?: Enum.all?(inline ++ apart, & &1.standalone?)
    }
  end

  # ---------------------------------------------------------------------------
  # Choices
  # ---------------------------------------------------------------------------

  defp pick(%{choices: [choice | rest]} = st, n), do: {rem(choice, n), %{st | choices: rest}}
  defp pick(%{choices: []} = st, _n), do: {0, st}

  defp one_of(st, options) do
    {at, st} = pick(st, length(options))
    {Enum.at(options, at), st}
  end

  defp fresh(st, stem), do: {v("#{stem}#{st.fresh}"), %{st | fresh: st.fresh + 1}}

  defp v(name), do: %IR.Var{name: name}
  defp int(value), do: %IR.Int{value: value}
  defp op(op, left, right), do: %IR.BinOp{op: op, left: left, right: right}
  defp call(name, args), do: %IR.Call{name: name, args: args}
  defp is(op, left, right), do: %IR.Compare{op: op, left: left, right: right}
  defp atom(name, args), do: %IR.Atom{relation: name, args: args}
  defp wild, do: %IR.Wildcard{}

  defp decl(name, type, mode \\ nil, inline? \\ false) do
    %IR.Relation{
      name: name,
      fields: [%IR.Field{name: "a", type: type}, %IR.Field{name: "b", type: type}],
      mode: mode,
      inline: inline?
    }
  end

  defp float(value) do
    text = Herbrand.Reference.Value.float_to_text(value, :f64)
    %IR.Float{text: if(String.contains?(text, "."), do: text, else: text <> ".0")}
  end

  # ---------------------------------------------------------------------------
  # Inputs
  # ---------------------------------------------------------------------------

  defp inputs(st) do
    {numbers, st} = rows(st, 6, fn st -> pair(st, @numbers) end)
    {floats, st} = rows(st, 5, fn st -> pair(st, @floats) end)

    {strings, st} =
      rows(st, 4, fn st ->
        {text, st} = one_of(st, @strings)
        {[text], st}
      end)

    {%{"n" => Enum.uniq(numbers), "f" => Enum.uniq(floats), "s" => Enum.uniq(strings)}, st}
  end

  defp rows(st, most, row) do
    {count, st} = pick(st, most)
    Enum.map_reduce(0..count, st, fn _, st -> row.(st) end)
  end

  defp pair(st, pool) do
    {a, st} = one_of(st, pool)
    {b, st} = one_of(st, pool)
    {[a, b], st}
  end

  # ---------------------------------------------------------------------------
  # Inline relations
  # ---------------------------------------------------------------------------

  # An inline relation over numbers. `standalone?` says its rules bind
  # both of their head's variables themselves, `gives?` that each gives
  # its second column a value where its reader gives the first,
  # `predicate?` that each only tests what it is given, `partial?` that
  # some rule computes a second column that may have no value,
  # `stated?` that some rule is a fact, and `small?` that the second
  # column is small wherever the first is.
  defp inline_relation(index, sources, earlier, st) do
    name = "q#{index}"
    small = Enum.filter(sources, &(&1.type == :int32 and &1.small?))
    {rule_count, st} = pick(st, 2)

    {rules, st} =
      Enum.map_reduce(0..rule_count, st, fn _, st -> inline_rule(name, small, earlier, st) end)

    {%{
       name: name,
       statements: [decl(name, :int32, nil, true) | Enum.map(rules, & &1.statement)],
       standalone?: Enum.all?(rules, & &1.standalone?),
       gives?: Enum.all?(rules, & &1.gives?),
       predicate?: Enum.all?(rules, & &1.predicate?),
       partial?: Enum.any?(rules, & &1.partial?),
       stated?: Enum.any?(rules, & &1.stated?),
       # A fact or a head expression may give a column that no bound on
       # the reader's own columns bounds: only a relation every rule of
       # which copies small columns is small.
       small?: Enum.all?(rules, & &1.small?)
     }, st}
  end

  defp inline_rule(name, small, earlier, st) do
    {source, st} = one_of(st, small)
    {x, y, z} = {v("x"), v("y"), v("z")}
    {c, st} = one_of(st, [3, 0, 2, 5, -1])
    standalone = Enum.filter(earlier, & &1.standalone?)
    {kind, st} = one_of(st, Enum.to_list(0..11) ++ if(earlier == [], do: [], else: [12, 13]))

    {head, body, standalone?, gives?} =
      case kind do
        0 ->
          {[x, y], [atom(source.name, [x, y]), is(:lt, x, int(c))], true, true}

        1 ->
          {[x, op(:add, y, int(1))], [atom(source.name, [x, y])], true, true}

        2 ->
          {[x, y], [is(:lt, x, y)], false, false}

        3 ->
          {[x, y], [is(:eq, y, op(:add, x, int(c)))], false, true}

        4 ->
          {[int(1), int(c)], nil, true, true}

        5 ->
          {[x, y], [is(:eq, y, call("range", [int(0), x]))], false, true}

        6 ->
          {[x, y], [atom(source.name, [x, y]), %IR.Not{literal: atom("n", [y, x])}], true, true}

        7 ->
          {[x, y], [atom(source.name, [x, wild()]), is(:eq, y, count(source.name, x))], true,
           true}

        8 ->
          {[x, x], [atom(source.name, [x, wild()])], true, true}

        9 ->
          # Tests alone, with a disjunction among them.
          test = %IR.Or{alternatives: [[is(:lt, x, int(c))], [is(:eq, x, y)]]}
          {[x, y], [test, is(:ne, y, int(1))], false, false}

        10 ->
          # Tests of values that always have one.
          {[x, y], [is(:le, op(:band, x, int(3)), op(:mod, y, int(2)))], false, false}

        11 ->
          # A column that only some groups have: the greatest below a bound.
          w = v("w")

          greatest = %IR.Aggregate{
            op: :max,
            target: w,
            body: [atom(source.name, [x, w]), is(:lt, w, int(c))]
          }

          # In the head, or in a variable of the body the head holds.
          if rem(c, 2) == 0,
            do: {[x, greatest], [atom(source.name, [x, wild()])], true, true},
            else: {[x, y], [atom(source.name, [x, wild()]), is(:eq, y, greatest)], true, true}

        12 ->
          other(hd(earlier), source, x, y, z)

        13 ->
          tested(standalone, source, x, y)
      end

    statement =
      case body do
        nil -> %IR.Fact{relation: name, args: head}
        body -> %IR.Rule{heads: [atom(name, head)], body: body}
      end

    {%{
       statement: statement,
       standalone?: standalone?,
       gives?: gives?,
       # The kinds whose rules hold no atom and no value that may have none.
       predicate?: kind in [2, 4, 9, 10],
       # The kind whose second column some rows of its source do not have.
       partial?: kind == 11,
       # The kind that is a fact.
       stated?: kind == 4,
       small?: true
     }, st}
  end

  # An inline relation a rule of which says nothing of a column: its
  # head holds a variable its body does not name, in the second column
  # or in both (in the first as a cast of it, `as(y, int32)`, at times),
  # and the rule holds whatever its reader has there. Beside
  # it, at times, a rule that stands alone. Drawn apart from the others,
  # with a reader of its own that leaves such a column unbound
  # (`loose/2`): it is that reading the reference engine holds to
  # nothing (`Herbrand.Reference.Inline`), and among the other readers
  # the relation is seldom the one read so.
  defp loose_relation(index, sources, st) do
    name = "q#{index}"
    [source | _] = Enum.filter(sources, &(&1.type == :int32 and &1.small?))
    {x, y} = {v("x"), v("y")}
    {shape, st} = one_of(st, [:once, :twice, :cast])
    {c, st} = one_of(st, [3, 0, 2, 5, -1])

    {head, body} =
      case shape do
        :once -> {[x, y], [atom(source.name, [x, wild()])]}
        :twice -> {[y, y], [atom(source.name, [wild(), wild()])]}
        :cast -> {[%IR.Cast{expr: y, type: :int32}, y], [atom(source.name, [wild(), wild()])]}
      end

    standalone = %IR.Rule{
      heads: [atom(name, [x, y])],
      body: [atom(source.name, [x, y]), is(:lt, x, int(c))]
    }

    {beside, st} = one_of(st, [[], [standalone]])

    {%{
       name: name,
       statements: [
         decl(name, :int32, nil, true),
         %IR.Rule{heads: [atom(name, head)], body: body} | beside
       ],
       standalone?: false,
       gives?: shape != :once,
       cast?: shape == :cast,
       predicate?: false,
       partial?: false,
       stated?: false,
       small?: true
     }, st}
  end

  # A rule that reads another inline relation, between two atoms.
  defp other(earlier, source, x, y, z) do
    {[x, y], [atom(source.name, [x, z]), atom(earlier.name, [z, y]), atom("n", [y, wild()])],
     true, true}
  end

  # A rule that negates another inline relation, where one stands alone.
  defp tested([], source, x, y), do: {[x, y], [atom(source.name, [x, y])], true, true}

  defp tested([earlier | _], source, x, y) do
    {[x, y], [atom(source.name, [x, y]), %IR.Not{literal: atom(earlier.name, [x, y])}], true,
     true}
  end

  defp count(relation, x) do
    %IR.Aggregate{op: :count, body: [atom(relation, [x, v("counted")])]}
  end

  # ---------------------------------------------------------------------------
  # Relations
  # ---------------------------------------------------------------------------

  defp relation(index, sources, inline, st) do
    {float?, st} = pick(st, 3)
    type = if float? == 1, do: :f64, else: :int32
    name = if type == :f64, do: "g#{index}", else: "r#{index}"
    ctx = %{name: name, sources: sources, inline: inline}
    {rule_count, st} = pick(st, 2)

    {rules, st} =
      Enum.map_reduce(0..rule_count, st, fn _, st ->
        if type == :f64, do: float_rule(ctx, st), else: int_rule(ctx, st)
      end)

    small? = Enum.all?(rules, & &1.small?)

    # A rule that ranges over its own relation's rows ranges over what
    # the relation's other rules give too: beside one that is not small
    # (`1 bshl y`) it would ask for a row for every number below `2^31`,
    # so there the relation keeps the rule's base and not its step.
    rules =
      Enum.flat_map(rules, fn rule ->
        if small?, do: rule.rules, else: Map.get(rule, :unranged, rule.rules)
      end)

    statements = [decl(name, type), %IR.Output{relation: name}] ++ rules

    source = %{name: name, type: type, small?: small?}
    {%{statements: statements, source: source}, st}
  end

  defp ints(ctx), do: Enum.filter(ctx.sources, &(&1.type == :int32))
  defp small(ctx), do: Enum.filter(ctx.sources, &(&1.type == :int32 and &1.small?))
  defp floats(ctx), do: Enum.filter(ctx.sources, &(&1.type == :f64))

  defp rule(ctx, head, body, small?),
    do: %{rules: [%IR.Rule{heads: [atom(ctx.name, head)], body: body}], small?: small?}

  defp int_rule(ctx, st) do
    {kind, st} = pick(st, if(ctx.inline == [], do: 9, else: 15))
    {x, y} = {v("x"), v("y")}

    case kind do
      0 ->
        {source, st} = one_of(st, ints(ctx))
        {rule(ctx, [x, y], [atom(source.name, [x, y])], source.small?), st}

      1 ->
        {source, st} = one_of(st, ints(ctx))
        {value, small?, st} = int_value(x, y, st)
        {rule(ctx, [x, value], [atom(source.name, [x, y])], source.small? and small?), st}

      2 ->
        ranged(ctx, st)

      3 ->
        # Two ranges and no atom: the second reads the first.
        {a, st} = one_of(st, [0, 3, -1, 2])
        {b, st} = one_of(st, [3, 0, 5, -3])
        {c, st} = one_of(st, [2, 4, -1])

        body = [
          is(:eq, x, call("range", [int(a), int(b)])),
          is(:eq, call("range", [x, int(c)]), y)
        ]

        {rule(ctx, [x, y], body, true), st}

      4 ->
        {source, st} = one_of(st, floats(ctx))
        {p, q} = {v("p"), v("q")}

        {rule(ctx, [call("trunc", [p]), call("trunc", [q])], [atom(source.name, [p, q])], false),
         st}

      5 ->
        # A string's float, where it spells one, and its length.
        t = v("t")

        head = [call("strlen", [t]), call("trunc", [call("to_float", [t])])]
        {rule(ctx, head, [atom("s", [t])], false), st}

      6 ->
        aggregated(ctx, st)

      7 ->
        # A range tests a value another literal gave.
        {source, st} = one_of(st, small(ctx))
        {c, st} = one_of(st, [3, 0, 5, -3])
        body = [atom(source.name, [x, y]), is(:eq, y, call("range", [x, int(c)]))]
        {rule(ctx, [x, y], body, true), st}

      8 ->
        recursive(ctx, st)

      9 ->
        inlined(ctx, st)

      10 ->
        # An inline relation gives a column its reader does not have.
        {source, st} = one_of(st, small(ctx))

        case Enum.filter(ctx.inline, & &1.gives?) do
          [] ->
            inlined(ctx, st)

          giving ->
            {inline, st} = one_of(st, giving)
            z = v("z")
            body = [atom(source.name, [x, y]), atom(inline.name, [y, z])]
            {rule(ctx, [x, z], body, inline.small?), st}
        end

      11 ->
        tested_inline(ctx, st)

      12 ->
        # An inline relation read with a constant, and with `_` where it
        # gives the column it is not asked for.
        {source, st} = one_of(st, small(ctx))
        {inline, st} = one_of(st, ctx.inline)
        {c, st} = one_of(st, [1, 0, 2])
        asked = [atom(inline.name, [x, int(c)])]
        unread = if inline.gives?, do: [atom(inline.name, [y, wild()])], else: []

        # Both, the unread column alone, or both columns asked for by
        # constants: a rule whose head holds them is then all that
        # decides the row.
        stated = Enum.find(ctx.inline, inline, & &1.stated?)
        constants = [atom(stated.name, [int(1), int(c)])]
        alone = if unread == [], do: asked, else: unread
        {literals, st} = one_of(st, [asked ++ unread, alone, constants])
        {rule(ctx, [x, y], [atom(source.name, [x, y]) | literals], true), st}

      13 ->
        negated_test(ctx, st)

      14 ->
        unread(ctx, st)
    end
  end

  # A value over two numbers, and whether it is small where they are.
  defp int_value(x, y, st) do
    {kind, st} = pick(st, 13)

    {value, small?} =
      case kind do
        0 -> {call("min", [x, y]), true}
        1 -> {call("max", [x, y, int(3)]), true}
        2 -> {op(:div, x, y), true}
        3 -> {op(:mod, x, y), true}
        4 -> {op(:band, x, y), true}
        5 -> {op(:bor, x, y), true}
        6 -> {op(:bxor, x, int(-1)), true}
        7 -> {op(:bshl, int(1), y), false}
        8 -> {op(:bshr, x, int(1)), true}
        9 -> {call("min", [call("max", [x, int(0)]), int(10)]), true}
        10 -> {op(:sub, int(0), x), true}
        11 -> {op(:mul, x, y), false}
        12 -> {call("trunc", [op(:div, call("to_float", [x]), float(2.0))]), true}
      end

    {value, small?, st}
  end

  # A range whose ends are constants, columns or computed.
  defp ranged(ctx, st) do
    {source, st} = one_of(st, small(ctx))
    {x, y} = {v("x"), v("y")}
    {at, st} = fresh(st, "at")
    {low, st} = one_of(st, [int(0), x, op(:add, x, int(1)), int(2), call("min", [x, int(1)])])

    {high, st} =
      one_of(st, [
        y,
        int(3),
        op(:sub, y, int(1)),
        int(-2),
        x,
        call("strlen", [call("to_string", [y])])
      ])

    {filter, st} = one_of(st, [[], [is(:ne, at, int(1))], [is(:lt, at, y)]])
    {head, st} = one_of(st, [at, op(:add, at, x)])

    body = [atom(source.name, [x, y]), is(:eq, at, call("range", [low, high]))] ++ filter
    # The numbers are between the ends, which are small.
    {rule(ctx, [x, head], body, true), st}
  end

  # A count, a least or a greatest over two atoms and a comparison.
  defp aggregated(ctx, st) do
    {source, st} = one_of(st, ints(ctx))
    {other, st} = one_of(st, ints(ctx))
    {x, z, w, n} = {v("x"), v("z"), v("w"), v("total")}
    body = [atom(source.name, [x, z]), atom(other.name, [z, w]), is(:le, z, w)]

    {aggregate, small?, st} =
      case pick(st, 3) do
        {0, st} -> {%IR.Aggregate{op: :count, body: body}, true, st}
        {1, st} -> {%IR.Aggregate{op: :min, target: w, body: body}, other.small?, st}
        {2, st} -> {%IR.Aggregate{op: :max, target: op(:sub, w, z), body: body}, false, st}
      end

    rule_body = [atom(source.name, [x, wild()]), is(:eq, n, aggregate)]
    {rule(ctx, [x, n], rule_body, source.small? and small?), st}
  end

  # A relation that reads itself, through a range or an inline relation:
  # every number it reaches is between ones its sources hold, where its
  # other rules are small. `unranged` is the rule without the step, for
  # a relation whose other rules are not.
  defp recursive(ctx, st) do
    {source, st} = one_of(st, small(ctx))
    {x, y, z} = {v("x"), v("y"), v("z")}
    {c, st} = one_of(st, [3, 0, 5])
    base = %IR.Rule{heads: [atom(ctx.name, [x, y])], body: [atom(source.name, [x, y])]}

    {step, st} =
      case {pick(st, 2), ctx.inline} do
        {{1, st}, [inline | _]} ->
          {[atom(ctx.name, [x, y]), atom(inline.name, [y, z]), atom("n", [z, wild()])], st}

        {{_plain, st}, _inline} ->
          {[atom(ctx.name, [x, y]), is(:eq, z, call("range", [y, int(c)]))], st}
      end

    rule = %IR.Rule{heads: [atom(ctx.name, [x, z])], body: step}
    {%{rules: [base, rule], unranged: [base], small?: true}, st}
  end

  # An inline relation read where its reader binds both columns.
  defp inlined(ctx, st) do
    {source, st} = one_of(st, small(ctx))
    {inline, st} = one_of(st, ctx.inline)
    {x, y} = {v("x"), v("y")}
    {swap, st} = pick(st, 2)
    args = if swap == 1, do: [y, x], else: [x, y]
    {rule(ctx, [x, y], [atom(source.name, [x, y]), atom(inline.name, args)], true), st}
  end

  # An inline relation whose rules stand alone, negated or counted.
  defp tested_inline(ctx, st) do
    {source, st} = one_of(st, small(ctx))
    {x, y} = {v("x"), v("y")}

    case Enum.filter(ctx.inline, & &1.standalone?) do
      [] ->
        {rule(ctx, [x, y], [atom(source.name, [x, y])], true), st}

      standalone ->
        {inline, st} = one_of(st, standalone)

        case pick(st, 2) do
          {0, st} ->
            body = [atom(source.name, [x, y]), %IR.Not{literal: atom(inline.name, [x, y])}]
            {rule(ctx, [x, y], body, true), st}

          {1, st} ->
            total = v("total")
            body = [atom(source.name, [x, wild()]), is(:eq, total, count(inline.name, x))]
            {rule(ctx, [x, total], body, true), st}
        end
    end
  end

  # An inline relation read for its first column alone, of a value its
  # source has rows for: the row stands where the unread column has a
  # value, and nothing else decides it. One whose column may have none
  # is taken first.
  defp unread(ctx, st) do
    {source, st} = one_of(st, small(ctx))
    {x, y} = {v("x"), v("y")}

    case Enum.sort_by(Enum.filter(ctx.inline, & &1.gives?), &(not &1.partial?)) do
      [] ->
        inlined(ctx, st)

      giving ->
        {inline, st} = one_of(st, giving)
        body = [atom(source.name, [x, y]), atom(inline.name, [x, wild()])]
        {rule(ctx, [x, y], body, true), st}
    end
  end

  # A rule of `kept` that reads an inline relation some rule of which
  # says nothing of a column, with `_` there or with a variable nothing
  # else gives a value, in either column or both: the row stands where
  # the relation's other rule holds, or where that rule's body does.
  defp loose(relation, st) do
    {x, y, z} = {v("x"), v("y"), v("z")}
    # Against a cast, a reader that reads the column is held to the
    # cast's value, which gives its variable none: only `_` there.
    {args, st} =
      if relation.cast?,
        do: one_of(st, [[wild(), wild()], [wild(), z]]),
        else: one_of(st, [[x, z], [z, wild()], [wild(), wild()], [wild(), z], [x, wild()]])

    rule = %IR.Rule{
      heads: [atom("kept", [x, y])],
      body: [atom("n", [x, y]), atom(relation.name, args)]
    }

    {rule, st}
  end

  # An inline relation whose rules only test what they are given,
  # negated of values its reader has: of both columns, of one and a
  # constant, or of one twice.
  defp negated_test(ctx, st) do
    {source, st} = one_of(st, small(ctx))
    {x, y} = {v("x"), v("y")}

    case Enum.filter(ctx.inline, & &1.predicate?) do
      [] ->
        inlined(ctx, st)

      predicates ->
        {inline, st} = one_of(st, predicates)
        {args, st} = one_of(st, [[x, y], [y, x], [x, int(1)], [y, y]])
        body = [atom(source.name, [x, y]), %IR.Not{literal: atom(inline.name, args)}]
        {rule(ctx, [x, y], body, true), st}
    end
  end

  defp float_rule(ctx, st) do
    {kind, st} = pick(st, 8)
    {p, q, x, y} = {v("p"), v("q"), v("x"), v("y")}

    case kind do
      0 ->
        {source, st} = one_of(st, floats(ctx))
        {rule(ctx, [p, q], [atom(source.name, [p, q])], false), st}

      1 ->
        {source, st} = one_of(st, floats(ctx))
        {value, st} = float_value(p, q, st)
        {rule(ctx, [p, value], [atom(source.name, [p, q])], false), st}

      2 ->
        {source, st} = one_of(st, ints(ctx))
        head = [call("to_float", [x]), op(:div, call("to_float", [x]), call("to_float", [y]))]
        {rule(ctx, head, [atom(source.name, [x, y])], false), st}

      3 ->
        t = v("t")
        {c, st} = one_of(st, [0.5, 0.0, -1.5])
        {rule(ctx, [call("to_float", [t]), float(c)], [atom("s", [t])], false), st}

      4 ->
        {source, st} = one_of(st, floats(ctx))
        {c, st} = one_of(st, [0.0, 1.5, 100.0, -2.25])

        {test, st} =
          one_of(st, [
            is(:lt, p, q),
            is(:ge, p, float(c)),
            is(:eq, p, q),
            is(:ne, p, float(c)),
            is(:le, op(:mul, p, float(0.0)), q),
            is(:gt, call("max", [p, q]), float(c))
          ])

        {rule(ctx, [p, q], [atom(source.name, [p, q]), test], false), st}

      5 ->
        {source, st} = one_of(st, floats(ctx))
        {least, greatest} = {v("least"), v("greatest")}

        body = [
          atom(source.name, [p, wild()]),
          is(:eq, least, %IR.Aggregate{
            op: :min,
            target: v("q1"),
            body: [atom(source.name, [p, v("q1")])]
          }),
          is(:eq, greatest, %IR.Aggregate{
            op: :max,
            target: v("q2"),
            body: [atom(source.name, [v("p2"), v("q2")]), is(:le, v("p2"), p)]
          })
        ]

        {rule(ctx, [least, greatest], body, false), st}

      6 ->
        # A float's text, read back.
        {source, st} = one_of(st, floats(ctx))
        head = [p, call("to_float", [call("to_string", [q])])]
        {rule(ctx, head, [atom(source.name, [p, q])], false), st}

      7 ->
        {c, st} = one_of(st, [1.5, 0.1, -0.0, 1.0e21])
        {d, st} = one_of(st, [2.5, 0.0, 1.0e-7])
        {%{rules: [%IR.Fact{relation: ctx.name, args: [float(c), float(d)]}], small?: false}, st}
    end
  end

  defp float_value(p, q, st) do
    {kind, st} = pick(st, 9)

    value =
      case kind do
        0 -> op(:add, p, q)
        1 -> op(:sub, p, q)
        2 -> op(:mul, p, q)
        3 -> op(:div, p, q)
        4 -> op(:mod, p, q)
        5 -> call("min", [p, q])
        6 -> call("max", [p, q, float(0.5)])
        7 -> op(:div, float(1.0), op(:mul, p, float(0.0)))
        8 -> op(:add, op(:mul, p, float(0.1)), float(100.0))
      end

    {value, st}
  end
end
