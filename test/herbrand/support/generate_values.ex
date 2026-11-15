defmodule Herbrand.Test.GenerateValues do
  @moduledoc """
  A generator of whole programs that build and take apart union values
  and lists, with their inputs, for properties that hold the lowering
  of values (`Herbrand.Pass.Constructors`) to the reference engine.

  Every program it makes passes `Herbrand.Check`, is one FlowLog's
  generic engine hosts once lowered, and ends: a recursive rule copies
  the values it reads or builds from values of earlier layers, and the
  rules that build a value around one of their own recursion count
  their depth.

  ## How a program is made

  As `Herbrand.Test.Generate` makes one: from a list of small integers,
  each read as one choice, where zero is the plainest. A program is
  three inputs of numbers and strings, two of values, and then layers
  of relations. A
  layer's rules read the inputs and the layers before it in any way and
  their own layer only positively. Every relation that an engine can
  write is an output, so engines are held to each other on all of them.

  ## What it covers

  The types are fixed: a union `item` of five constructors, one with no
  field, one that holds an `item` and one that holds an `item` and a
  list of them; lists of items, of strings, and of records; and a record
  that holds a list.

    * terms built in heads from variables, constants and other terms,
      and a body's own pattern spelled again in the head;
    * terms as arguments of positive atoms, with variables that bind,
      variables that are bound, constants, `_` and terms inside;
    * a value matched by `=`, a variable given a term by `=`, values and
      terms compared by `=` and `!=`, and a value held apart from a
      term with `_` in it (`v != {:wrap, _}`);
    * terms of constants in atoms, comparisons, heads and facts;
    * negated atoms and counts over relations of earlier layers, their
      arguments terms of bound variables, constants and `_`;
    * a layer after a negation building the constructors a layer before
      it reads, and reading what that one built: values go up and down
      the strata;
    * `min` lattice relations with values in their keys, read in their
      own recursion and after it, where their final value is built into
      a value;
    * relations with a preference, in two tiers;
    * values that only facts build;
    * recursion that copies values, that builds from earlier layers,
      and that grows a value or a list to a counted depth.

    * values an input gives: two inputs hold union values, lists and
      lists of records of the contents the rules build from, so given
      values are taken apart, built upon, met again as built ones, and
      counted against a bound;

    * in half of the programs one bound: a list type's `max:` or a
      type's `limit:`, small enough that some solves reach it and
      answer the bound;

    * in two programs of three, rules that hold an input's values to
      terms they only compare (`compares/3`): a term of constants as a
      positive, a negated or a counted atom's argument, inside a
      pattern, and on a side of `!=`, and a term computed from the
      rule's variables on a side of `!=`. The constants are values the
      inputs give or values one field away from them, so that at ids
      of a few bits a compared term and a given value of its
      constructor often share one;

    * in half of the programs a second union, `mark`, whose
      constructors are named as three of `item`'s are (`leaf` and `tag`
      with each other's field types, `unit` with none), an input that
      gives its values, and rules that hold terms of both unions
      (`shares/1`): built side by side in one head, taken apart side by
      side, given by `=`, held apart by `!=` with and without `_`, in a
      negated and in a counted atom. Each term is of the union its place
      asks for (`Herbrand.Values.Resolve`), and read as the other union
      it is another value under another id, or no value at all.

  ## What it does not

  Components (a hand-written case has them); witnesses; a field
  computed by a partial function; nominal subtypes in fields.
  `limited/0` makes the same programs with a limit in every one, a
  relation's own among them, and without the second union's rules.
  """

  alias Herbrand.Check.Normal
  alias Herbrand.IR

  @symbols ~w[a b c]
  @numbers [0, 1, 2, 3]

  # Each type as the generator reads it: a union's constructors with
  # their fields' types, a list's element, a record's components.
  @types %{
    item:
      {:union,
       [
         {"leaf", [:int32]},
         {"tag", [:symbol]},
         {"wrap", [:item]},
         {"pair", [:item, :items]},
         {"unit", []}
       ]},
    items: {:list, :item},
    # Named as three of `item`'s constructors are, and no value of it.
    mark: {:union, [{"leaf", [:symbol]}, {"tag", [:int32]}, {"unit", []}]},
    names: {:list, :symbol},
    rec: {:tuple, [:int32, :names]},
    recs: {:list, :rec}
  }

  @column_types [:symbol, :int32, :item, :item, :items, :names, :item, :rec, :recs, :int32]

  @type generated :: %{program: IR.Program.t(), inputs: Herbrand.Reference.rows()}

  @doc "A generator of programs with their inputs."
  @spec program() :: StreamData.t(generated())
  def program do
    StreamData.integer(0..255)
    |> StreamData.list_of(length: 500)
    |> StreamData.map(&build/1)
  end

  @doc """
  A generator of programs that only compare: the inputs, and rules that
  hold the inputs' values to terms the rules write and build nowhere
  (`compares/3`). Such a program builds no value, so at ids of a few
  bits the only values that can share one are the given ones, which
  whoever encodes them answers for, and a compared term with a given
  value, which is the solve's to find. In a program of `program/0`
  that pair is rarely the only one under one id.
  """
  @spec comparing() :: StreamData.t(generated())
  def comparing do
    StreamData.integer(0..255)
    |> StreamData.list_of(length: 120)
    |> StreamData.map(&build_comparing/1)
  end

  @doc """
  A generator of programs that always hold something to a number: a
  type's `limit:`, of one to four values, in two programs of three, and
  in the third a limit of nought to three rows on one of the relations
  the program derives. Everything else is `program/0`'s, so at ids of a
  few bits a solve often has two values under one id and a limit to
  pass in the same solve: the limit sits on a relation a recursion
  builds values into, on the relation that counts a type's values, or
  on a relation of the program's own, with a preference or a lattice
  among them.
  """
  @spec limited() :: StreamData.t(generated())
  def limited do
    StreamData.integer(0..255)
    |> StreamData.list_of(length: 500)
    |> StreamData.map(&build_limited/1)
  end

  @doc "The program of `limited/0` a list of choices makes."
  @spec build_limited([non_neg_integer()]) :: generated()
  def build_limited(choices) do
    {rest, [kind, which, size]} = Enum.split(choices, -3)

    if rem(kind, 3) == 0 do
      %{program: %IR.Program{statements: statements} = program} =
        made = build(rest ++ [0, which, size], shared: false)

      derived =
        for %IR.Rule{heads: [%IR.Atom{relation: name} | _]} <- statements, uniq: true, do: name

      limit = %IR.Limit{
        relation: Enum.at(derived, rem(which, length(derived))),
        rows: rem(size, 4)
      }

      %{made | program: %{program | statements: statements ++ [limit]}}
    else
      # `bound/1` reads a kind of 3 as a type's limit, of one more than
      # the size's remainder.
      build(rest ++ [3, which, rem(size, 4)], shared: false)
    end
  end

  @typedoc """
  Where a rule holds a term it only compares: a term of constants as a
  positive atom's argument, a negated one's, on a side of `!=`, as a
  counted atom's argument or inside a pattern; a computed term on a
  side of `!=`; two computed terms on its two sides.
  """
  @type comparison :: :positive | :negated | :differ | :counted | :inside | :computed | :terms

  @comparisons [:positive, :negated, :differ, :counted, :inside, :computed, :terms]

  @doc "The places a rule of `comparing/0` holds a compared term in."
  @spec comparisons() :: [comparison()]
  def comparisons, do: @comparisons

  @doc """
  The program of compared terms a list of choices makes, its rules'
  terms in the places `kinds` names.
  """
  @spec build_comparing([non_neg_integer()], [comparison()]) :: generated()
  def build_comparing(choices, kinds \\ @comparisons) do
    {inputs, _st} = inputs(%{choices: choices, fresh: 0})
    layer = compares(inputs, choices, kinds)

    statements =
      types(nil) ++
        Enum.flat_map(base(), fn relation ->
          [declaration(relation), %IR.Input{relation: relation.name}]
        end) ++
        Enum.map(layer.relations, &declaration/1) ++
        layer.statements ++
        for(relation <- layer.relations, do: %IR.Output{relation: relation.name})

    %{program: %IR.Program{statements: statements}, inputs: inputs}
  end

  defp base do
    [
      %{name: "in_n", types: [:int32], layer: 0, kind: :input},
      %{name: "in_s", types: [:symbol], layer: 0, kind: :input},
      %{name: "in_e", types: [:symbol, :symbol], layer: 0, kind: :input},
      %{name: "in_v", types: [:item, :items], layer: 0, kind: :input},
      %{name: "in_l", types: [:symbol, :names, :recs], layer: 0, kind: :input}
    ]
  end

  @doc """
  The program a list of choices makes. `shared: false` leaves out the
  rules of the second union (`shares/1`), for `limited/0`: its programs
  are counted on to pass a limit at ids of a few bits, where each given
  value more collides before one is passed.
  """
  @spec build([non_neg_integer()], shared: boolean()) :: generated()
  def build(choices, opts \\ []) do
    st = %{choices: choices, fresh: 0}
    {inputs, st} = inputs(st)

    base = base()

    {count, st} = pick(st, 5)

    {layers, _readable, _st} =
      Enum.reduce(1..(count + 2), {[], base, st}, fn index, {layers, readable, st} ->
        {layer, st} = layer(index, readable, st)
        {layers ++ [layer], readable ++ layer.relations, st}
      end)

    # One relation an engine can always write, which reads an input.
    last = %{name: "z", types: [:symbol], layer: count + 3, kind: :plain}

    reads = %IR.Rule{
      heads: [%IR.Atom{relation: "z", args: [%IR.Var{name: "x"}]}],
      body: [%IR.Atom{relation: "in_s", args: [%IR.Var{name: "x"}]}]
    }

    shared =
      if Keyword.get(opts, :shared, true),
        do: shares(choices),
        else: %{relations: [], statements: [], inputs: [], rows: %{}}

    layers =
      layers ++
        [%{relations: [last], statements: [reads]}, compares(inputs, choices, nil), shared]

    relations = Enum.flat_map(layers, & &1.relations)

    statements =
      types(bound(choices)) ++
        Enum.flat_map(base ++ shared.inputs, fn relation ->
          [declaration(relation), %IR.Input{relation: relation.name}]
        end) ++
        Enum.map(relations, &declaration/1) ++
        Enum.flat_map(layers, & &1.statements) ++
        for(relation <- relations, written?(relation), do: %IR.Output{relation: relation.name})

    %{program: %IR.Program{statements: statements}, inputs: Map.merge(inputs, shared.rows)}
  end

  # ---------------------------------------------------------------------------
  # Constructors two unions name alike
  # ---------------------------------------------------------------------------

  # Relations whose rules hold terms of `item` and of `mark`, which name
  # three constructors alike, with an input that gives `mark`'s values.
  # No term says its union: each stands where a column, a field or the
  # other side of a comparison asks for one. Their choices are read from
  # the end of the choices, before those of `compares/3`, so the rest of
  # the program is the one the same choices made before these were.
  @shared [
    :built,
    :swapped,
    :units,
    :apart,
    :given,
    :differs,
    :held,
    :equal,
    :negated,
    :counted,
    :constant,
    :rebuilt
  ]

  defp shares(choices) do
    st = %{choices: choices |> Enum.drop(-63) |> Enum.take(-40), fresh: 0}
    {some, st} = pick(st, 2)

    if some == 0 do
      %{relations: [], statements: [], inputs: [], rows: %{}}
    else
      # A row or two: at ids of a few bits every given value more is a
      # collision more among the given ones, which answers before a rule
      # of the program is read.
      {count, st} = pick(st, 2)

      {rows, st} =
        times(st, count + 1, fn st ->
          {name, st} = choose(st, @symbols)
          {mark, st} = given_value(st, :mark, 0)
          {[name, mark], st}
        end)

      {made, _st} =
        Enum.map_reduce(0..3, st, fn at, st ->
          {kind, st} = choose(st, @shared)
          share(kind, "m#{at}", st)
        end)

      %{
        relations: Enum.map(made, &elem(&1, 0)),
        statements: Enum.map(made, &elem(&1, 1)),
        inputs: [%{name: "in_m", types: [:symbol, :mark], layer: 0, kind: :input}],
        rows: %{"in_m" => Enum.uniq(rows)}
      }
    end
  end

  defp share(kind, name, st) do
    x = %IR.Var{name: "x"}
    n = %IR.Var{name: "n"}
    m = %IR.Var{name: "m"}
    any = %IR.Wildcard{}
    term = fn constructor, args -> %IR.Construct{constructor: constructor, args: args} end
    atom = fn relation, args -> %IR.Atom{relation: relation, args: args} end

    made = fn types, head, body ->
      {%{name: name, types: types, layer: 0, kind: :plain},
       %IR.Rule{heads: [atom.(name, head)], body: body}}
    end

    case kind do
      # One name in two columns of one head: an `item` and a `mark`.
      :built ->
        head = [term.("leaf", [n]), term.("tag", [n])]
        {made.([:item, :mark], head, [atom.("in_n", [n])]), st}

      :swapped ->
        head = [term.("tag", [x]), term.("leaf", [x])]
        {made.([:item, :mark], head, [atom.("in_s", [x])]), st}

      :units ->
        head = [x, term.("unit", []), term.("unit", [])]
        {made.([:symbol, :item, :mark], head, [atom.("in_s", [x])]), st}

      # Taken apart side by side, each from an input that gives it.
      :apart ->
        body = [
          atom.("in_m", [any, term.("leaf", [x])]),
          atom.("in_v", [term.("leaf", [n]), any])
        ]

        {made.([:symbol, :int32], [x, n], body), st}

      # A given `item` met again as the `mark` of its contents.
      :given ->
        body = [
          atom.("in_v", [term.("tag", [x]), any]),
          atom.("in_m", [any, term.("leaf", [x])])
        ]

        {made.([:symbol], [x], body), st}

      :differs ->
        body = [atom.("in_m", [x, m]), %IR.Compare{op: :ne, left: m, right: term.("unit", [])}]
        {made.([:symbol], [x], body), st}

      :held ->
        {constructor, st} = choose(st, ["leaf", "tag"])
        apart = %IR.Compare{op: :ne, left: m, right: term.(constructor, [any])}
        {made.([:symbol], [x], [atom.("in_m", [x, m]), apart]), st}

      # A variable given a term by `=`: its column says the union.
      :equal ->
        body = [atom.("in_s", [x]), %IR.Compare{op: :eq, left: m, right: term.("leaf", [x])}]
        {made.([:symbol, :mark], [x, m], body), st}

      :negated ->
        body = [
          atom.("in_s", [x]),
          %IR.Not{literal: atom.("in_m", [any, term.("leaf", [x])])}
        ]

        {made.([:symbol], [x], body), st}

      :counted ->
        counted = %IR.Aggregate{op: :count, body: [atom.("in_m", [any, term.("leaf", [x])])]}
        body = [atom.("in_s", [x]), %IR.Compare{op: :eq, left: n, right: counted}]
        {made.([:symbol, :int32], [x, n], body), st}

      # A term of constants, of each union, where a rule only compares it.
      :constant ->
        {number, st} = choose(st, @numbers)
        {string, st} = choose(st, @symbols)

        body = [
          atom.("in_m", [x, term.("tag", [%IR.Int{value: number}])]),
          %IR.Not{literal: atom.("in_v", [term.("tag", [%IR.Str{value: string}]), any])}
        ]

        {made.([:symbol], [x], body), st}

      # A given `mark` built again as the `item` named alike.
      :rebuilt ->
        body = [atom.("in_m", [x, term.("tag", [n])])]
        {made.([:symbol, :item, :mark], [x, term.("leaf", [n]), term.("tag", [n])], body), st}
    end
  end

  # The one bound a program declares, if it declares one: a list type's
  # greatest length or a type's limit, small enough that some solves
  # reach it. One a program at most: which of two bounds reached a
  # solve names is not specified. The choice is read from the end of the
  # choices, so the rest of the program is the one the same choices made
  # before bounds were.
  defp bound(choices) do
    case Enum.take(choices, -3) do
      [kind, which, size] when rem(kind, 4) == 2 ->
        {:max, Enum.at([:items, :names, :recs], rem(which, 3)), rem(size, 2) + 1}

      [kind, which, size] when rem(kind, 4) == 3 ->
        {:limit, Enum.at([:item, :items, :names, :recs], rem(which, 4)), rem(size, 6) + 1}

      _none ->
        nil
    end
  end

  # ---------------------------------------------------------------------------
  # Terms a rule only compares
  # ---------------------------------------------------------------------------

  # Relations whose rules read the inputs of values and hold them to a
  # term the rule writes and builds nowhere: no row holds such a term,
  # and an engine that holds values as ids compares its id. Their
  # choices are read from the end of the choices, before the bound's,
  # so the rest of the program is the one the same choices made before
  # these were. A program of nothing else names the places its terms
  # stand in (`kinds`), and always has the rules.
  defp compares(inputs, choices, kinds) do
    st = %{choices: choices |> Enum.drop(-3) |> Enum.take(-60), fresh: 0}
    {some, st} = pick(st, 3)

    if some == 0 and kinds == nil do
      %{relations: [], statements: []}
    else
      {made, _st} =
        Enum.map_reduce(0..2, st, fn at, st ->
          {kind, st} = choose(st, kinds || @comparisons)

          compare(kind, "k#{at}", inputs, st)
        end)

      %{
        relations: Enum.map(made, &elem(&1, 0)),
        statements: Enum.map(made, &elem(&1, 1))
      }
    end
  end

  # The inputs' columns of values: the relation, its width, the
  # column's place and its type.
  @valued [
    {"in_v", 2, 0, :item},
    {"in_v", 2, 1, :items},
    {"in_l", 3, 1, :names},
    {"in_l", 3, 2, :recs}
  ]

  defp compare(kind, name, inputs, st) do
    x = %IR.Var{name: "x"}
    v = %IR.Var{name: "v"}
    plain = %{name: name, types: [:symbol], layer: 0, kind: :plain}
    reads = %IR.Atom{relation: "in_s", args: [x]}

    at = fn {relation, width, place, _type}, arg ->
      args = for column <- 0..(width - 1), do: if(column == place, do: arg, else: %IR.Wildcard{})
      %IR.Atom{relation: relation, args: args}
    end

    rule = fn relation, body ->
      head = [x | if(length(relation.types) == 2, do: [%IR.Var{name: "n"}], else: [])]
      {relation, %IR.Rule{heads: [%IR.Atom{relation: name, args: head}], body: body}}
    end

    case kind do
      :positive ->
        {column, st} = choose(st, @valued)
        {constant, st} = constant(column, inputs, st)
        {rule.(plain, [reads, at.(column, constant)]), st}

      :negated ->
        {column, st} = choose(st, @valued)
        {constant, st} = constant(column, inputs, st)
        {rule.(plain, [reads, %IR.Not{literal: at.(column, constant)}]), st}

      :differ ->
        {column, st} = choose(st, @valued)
        {constant, st} = constant(column, inputs, st)
        differs = %IR.Compare{op: :ne, left: v, right: constant}
        {rule.(plain, [reads, at.(column, v), differs]), st}

      :counted ->
        {column, st} = choose(st, @valued)
        {constant, st} = constant(column, inputs, st)

        counted = %IR.Compare{
          op: :eq,
          left: %IR.Var{name: "n"},
          right: %IR.Aggregate{op: :count, body: [at.(column, constant)]}
        }

        {rule.(%{plain | types: [:symbol, :int32]}, [reads, counted]), st}

      # A term of constants inside a pattern that binds or skips the
      # rest.
      :inside ->
        {constant, st} = constant(hd(@valued), inputs, st)

        {pattern, st} =
          choose(st, [
            %IR.Construct{constructor: "wrap", args: [constant]},
            %IR.Construct{constructor: "pair", args: [constant, %IR.Wildcard{}]},
            %IR.Construct{constructor: "pair", args: [constant, %IR.Var{name: "l"}]}
          ])

        {rule.(plain, [reads, at.(hd(@valued), pattern)]), st}

      # A term computed from the rule's variables, held apart from a
      # value an input gives.
      :computed ->
        n = %IR.Var{name: "n"}
        leaf = %IR.Construct{constructor: "leaf", args: [n]}
        numbered = %IR.Atom{relation: "in_n", args: [n]}

        {{column, term, binds}, st} =
          choose(st, [
            {Enum.at(@valued, 0), %IR.Construct{constructor: "tag", args: [x]}, []},
            {Enum.at(@valued, 0), leaf, [numbered]},
            {Enum.at(@valued, 0), %IR.Construct{constructor: "wrap", args: [leaf]}, [numbered]},
            {Enum.at(@valued, 2), %IR.Cons{head: x, tail: %IR.Nil{}}, []},
            {Enum.at(@valued, 1), %IR.Cons{head: leaf, tail: %IR.Nil{}}, [numbered]}
          ])

        differs = %IR.Compare{op: :ne, left: v, right: term}
        {rule.(plain, [reads] ++ binds ++ [at.(column, v), differs]), st}

      # Two computed terms held apart from each other: neither is a
      # value any row holds.
      :terms ->
        y = %IR.Var{name: "y"}
        tag = &%IR.Construct{constructor: "tag", args: [&1]}

        # `tag` is `mark`'s name too, and neither side of the first pair
        # stands where a union is asked for: one side says which.
        {{left, right}, st} =
          choose(st, [
            {said(tag.(x), :item), tag.(y)},
            {%IR.Construct{constructor: "wrap", args: [tag.(x)]},
             %IR.Construct{constructor: "wrap", args: [tag.(y)]}}
          ])

        differs = %IR.Compare{op: :ne, left: left, right: right}
        {rule.(plain, [reads, %IR.Atom{relation: "in_s", args: [y]}, differs]), st}
    end
  end

  # A term that stands where nothing asks for a union (a variable no
  # column holds is given it, or two terms are compared), under a name
  # `mark` has too: it says which union it is of.
  defp said(%IR.Construct{constructor: name} = term, type) when name in ["leaf", "tag", "unit"],
    do: %IR.Cast{expr: term, type: ir_type(type)}

  defp said(value, _type), do: value

  # A term of constants for a column: a value the column's input gives,
  # that value one field away, or one of the contents the inputs are
  # made from.
  defp constant({relation, _width, place, type}, inputs, st) do
    given = for row <- Map.fetch!(inputs, relation), do: Enum.at(row, place)
    {roll, st} = pick(st, 5)

    {value, st} =
      cond do
        given == [] or roll == 0 ->
          given_value(st, type, 2)

        roll == 1 ->
          choose(st, given)

        true ->
          {value, st} = choose(st, given)
          nearby(value, type, st)
      end

    {spelled(value, type), st}
  end

  # A value one field away from `value`: a number or a string changed,
  # at the first place that holds one, or, where none does, a list a
  # cell longer or the unit wrapped.
  defp nearby(value, :int32, st) do
    {step, st} = pick(st, 3)
    {rem(value + step + 1, 4), st}
  end

  defp nearby(value, :symbol, st) do
    {other, st} = choose(st, @symbols -- [value])
    {other, st}
  end

  defp nearby({:unit}, :item, st), do: {{:wrap, {:unit}}, st}

  defp nearby({:leaf, n}, :item, st) do
    {n, st} = nearby(n, :int32, st)
    {{:leaf, n}, st}
  end

  defp nearby({:tag, s}, :item, st) do
    {s, st} = nearby(s, :symbol, st)
    {{:tag, s}, st}
  end

  defp nearby({:wrap, inner}, :item, st) do
    {inner, st} = nearby(inner, :item, st)
    {{:wrap, inner}, st}
  end

  defp nearby({:pair, inner, rest}, :item, st) do
    {inner, st} = nearby(inner, :item, st)
    {{:pair, inner, rest}, st}
  end

  defp nearby({n, names}, :rec, st) do
    {n, st} = nearby(n, :int32, st)
    {{n, names}, st}
  end

  defp nearby([], list, st) when list in [:items, :names, :recs] do
    {:list, element} = @types[list]
    {head, st} = given_value(st, element, 0)
    {[head], st}
  end

  defp nearby([head | tail], list, st) when list in [:items, :names, :recs] do
    {:list, element} = @types[list]
    {head, st} = nearby(head, element, st)
    {[head | tail], st}
  end

  # A value as a rule spells it.
  defp spelled(value, :int32), do: %IR.Int{value: value}
  defp spelled(value, :symbol), do: %IR.Str{value: value}

  defp spelled(value, type) do
    case Map.fetch!(@types, type) do
      {:union, constructors} ->
        [name | fields] = Tuple.to_list(value)
        name = Atom.to_string(name)
        {^name, types} = List.keyfind(constructors, name, 0)

        %IR.Construct{
          constructor: name,
          args:
            fields |> Enum.zip(types) |> Enum.map(fn {field, type} -> spelled(field, type) end)
        }

      {:list, element} ->
        List.foldr(value, %IR.Nil{}, fn head, tail ->
          %IR.Cons{head: spelled(head, element), tail: tail}
        end)

      {:tuple, types} ->
        %IR.Tuple{
          elements:
            value
            |> Tuple.to_list()
            |> Enum.zip(types)
            |> Enum.map(fn {field, type} -> spelled(field, type) end)
        }
    end
  end

  defp types(bound) do
    for {name, type} <- Enum.sort(@types) do
      max = if match?({:max, ^name, _}, bound), do: elem(bound, 2)
      limit = if match?({:limit, ^name, _}, bound), do: elem(bound, 2)

      declared =
        case type do
          {:union, constructors} ->
            {:union,
             for {constructor, fields} <- constructors do
               {constructor,
                for({field, at} <- Enum.with_index(fields), do: {"f#{at}", ir_type(field)})}
             end}

          {:list, element} ->
            {:list, ir_type(element), max}

          {:tuple, fields} ->
            {:tuple, for({field, at} <- Enum.with_index(fields), do: {"c#{at}", ir_type(field)})}
        end

      %IR.TypeDecl{name: Atom.to_string(name), kind: :alias, type: declared, limit: limit}
    end
  end

  defp ir_type(type) when is_map_key(@types, type), do: {:named, Atom.to_string(type)}
  defp ir_type(primitive), do: primitive

  defp declaration(relation) do
    fields =
      for {type, at} <- Enum.with_index(relation.types) do
        type = if relation[:lattice] == at, do: {:min, ir_type(type)}, else: ir_type(type)
        %IR.Field{name: "c#{at}", type: type}
      end

    %IR.Relation{
      name: relation.name,
      fields: fields,
      mode: if(relation.kind == :input, do: :mutable),
      prefer: relation[:prefer]
    }
  end

  # An engine writes numbers, strings and ids, and no record.
  defp written?(relation), do: :rec not in relation.types

  # ---------------------------------------------------------------------------
  # Choices
  # ---------------------------------------------------------------------------

  defp pick(%{choices: [choice | rest]} = st, n), do: {rem(choice, n), %{st | choices: rest}}
  defp pick(%{choices: []} = st, _n), do: {0, st}

  defp choose(st, options) do
    {at, st} = pick(st, length(options))
    {Enum.at(options, at), st}
  end

  defp flip(st, percent) do
    {roll, st} = pick(st, 100)
    {roll >= 100 - percent, st}
  end

  defp fresh(st, prefix), do: {"#{prefix}#{st.fresh}", %{st | fresh: st.fresh + 1}}

  defp times(st, count, fun) do
    Enum.map_reduce(List.duplicate(nil, count), st, fn _, st -> fun.(st) end)
  end

  defp inputs(st) do
    {numbers, st} = pick(st, 4)
    {strings, st} = pick(st, 3)
    {edges, st} = pick(st, 5)

    {edge_rows, st} =
      times(st, edges + 1, fn st ->
        {from, st} = choose(st, @symbols)
        {to, st} = choose(st, @symbols)
        {[from, to], st}
      end)

    {values, st} = given(st, [:item, :items])
    {lists, st} = given(st, [:symbol, :names, :recs])

    {%{
       "in_n" => for(n <- Enum.take(@numbers, numbers + 1), do: [n]),
       "in_s" => for(s <- Enum.take(@symbols, strings + 1), do: [s]),
       "in_e" => Enum.uniq(edge_rows),
       "in_v" => values,
       "in_l" => lists
     }, st}
  end

  # Up to three rows of values an input gives, of the same small
  # contents the rules build from, so that a given value is often one a
  # rule builds too.
  defp given(st, types) do
    {count, st} = pick(st, 4)

    {rows, st} =
      times(st, count, fn st -> Enum.map_reduce(types, st, &given_value(&2, &1, 2)) end)

    {Enum.uniq(rows), st}
  end

  defp given_value(st, :symbol, _depth), do: choose(st, @symbols)
  defp given_value(st, :int32, _depth), do: choose(st, @numbers)

  defp given_value(st, :item, depth) do
    {kind, st} = pick(st, if(depth == 0, do: 3, else: 5))

    case kind do
      0 ->
        {{:unit}, st}

      1 ->
        {n, st} = choose(st, @numbers)
        {{:leaf, n}, st}

      2 ->
        {s, st} = choose(st, @symbols)
        {{:tag, s}, st}

      3 ->
        {inner, st} = given_value(st, :item, depth - 1)
        {{:wrap, inner}, st}

      4 ->
        {inner, st} = given_value(st, :item, depth - 1)
        {rest, st} = given_value(st, :items, depth - 1)
        {{:pair, inner, rest}, st}
    end
  end

  defp given_value(st, :mark, _depth) do
    {kind, st} = pick(st, 3)

    case kind do
      0 ->
        {{:unit}, st}

      1 ->
        {s, st} = choose(st, @symbols)
        {{:leaf, s}, st}

      2 ->
        {n, st} = choose(st, @numbers)
        {{:tag, n}, st}
    end
  end

  defp given_value(st, :rec, depth) do
    {n, st} = choose(st, @numbers)
    {names, st} = given_value(st, :names, depth)
    {{n, names}, st}
  end

  defp given_value(st, list, depth) when list in [:items, :names, :recs] do
    {:list, element} = @types[list]
    {length, st} = pick(st, 3)
    times(st, length, &given_value(&1, element, max(depth - 1, 0)))
  end

  # ---------------------------------------------------------------------------
  # Layers
  # ---------------------------------------------------------------------------

  defp layer(index, readable, st) do
    {kind, st} = choose(st, [:plain, :plain, :grow, :lattice, :plain, :prefer, :list])

    case kind do
      :plain -> plain(index, readable, st)
      :grow -> grow(index, readable, st)
      :list -> grow_list(index, st)
      :lattice -> lattice(index, readable, st)
      :prefer -> preferred(index, readable, st)
    end
  end

  defp columns(st) do
    {count, st} = pick(st, 3)
    times(st, count + 1, &choose(&1, @column_types))
  end

  # One or two relations whose rules read each other.
  defp plain(index, readable, st) do
    {two?, st} = flip(st, 30)

    {relations, st} =
      Enum.map_reduce(if(two?, do: [0, 1], else: [0]), st, fn at, st ->
        {types, st} = columns(st)
        {%{name: "r#{index}_#{at}", types: types, layer: index, kind: :plain}, st}
      end)

    {rules, st} =
      Enum.flat_map_reduce(relations, st, fn relation, st ->
        {count, st} = pick(st, 3)

        {rules, st} =
          Enum.map_reduce(0..count, st, fn at, st ->
            # A relation's first rule reads no relation of its own
            # layer, so the layer has rows to start from.
            {recursive?, st} = if at == 0, do: {false, st}, else: flip(st, 40)
            rule(relation, readable, if(recursive?, do: relations, else: []), 0, st)
          end)

        {facts, st} = facts(relation, st)
        {rules ++ facts, st}
      end)

    {%{relations: relations, statements: rules}, st}
  end

  # A relation with a preference by its first column, in two tiers.
  defp preferred(index, readable, st) do
    {types, st} = columns(st)
    relation = %{name: "p#{index}", types: types, layer: index, kind: :plain, prefer: ["c0"]}
    {first, st} = rule(relation, readable, [], 0, st)
    {second, st} = rule(relation, readable, [], 1, st)
    {%{relations: [relation], statements: [first, second]}, st}
  end

  # A lattice relation: a key that may hold values, and the least of a
  # number. Its recursive rule reads its own value to step from it and
  # to test it, which the checker allows.
  defp lattice(index, readable, st) do
    {key, st} = choose(st, [[:symbol], [:item], [:symbol, :items], [:names]])
    relation = %{name: "l#{index}", types: key ++ [:int32], layer: index, kind: :plain}
    relation = Map.put(relation, :lattice, length(key))
    {base, st} = rule(relation, readable, [], 0, st)

    keys = for {type, at} <- Enum.with_index(key), do: {%IR.Var{name: "k#{at}"}, type}
    row = Enum.map(keys, &elem(&1, 0))

    step = %IR.Rule{
      heads: [
        %IR.Atom{
          relation: relation.name,
          args: row ++ [%IR.BinOp{op: :add, left: %IR.Var{name: "d"}, right: %IR.Int{value: 1}}]
        }
      ],
      body: [
        %IR.Atom{relation: relation.name, args: row ++ [%IR.Var{name: "d"}]},
        %IR.Compare{op: :lt, left: %IR.Var{name: "d"}, right: %IR.Int{value: 2}},
        %IR.Atom{relation: "in_n", args: [%IR.Wildcard{}]}
      ]
    }

    {step?, st} = flip(st, 50)
    {%{relations: [relation], statements: [base] ++ if(step?, do: [step], else: [])}, st}
  end

  # A relation that grows an item around its own values, to a counted
  # depth.
  defp grow(index, readable, st) do
    relation = %{name: "g#{index}", types: [:item, :int32], layer: index, kind: :plain}
    sources = Enum.filter(readable, &(:item in &1.types))

    {base, st} =
      case sources do
        [] ->
          {%IR.Rule{
             heads: [
               %IR.Atom{
                 relation: relation.name,
                 args: [
                   %IR.Construct{constructor: "leaf", args: [%IR.Var{name: "x"}]},
                   %IR.Int{value: 0}
                 ]
               }
             ],
             body: [%IR.Atom{relation: "in_n", args: [%IR.Var{name: "x"}]}]
           }, st}

        sources ->
          {source, st} = choose(st, sources)
          at = Enum.find_index(source.types, &(&1 == :item))

          args =
            for {_type, column} <- Enum.with_index(source.types) do
              if column == at, do: %IR.Var{name: "v"}, else: %IR.Wildcard{}
            end

          {%IR.Rule{
             heads: [
               %IR.Atom{relation: relation.name, args: [%IR.Var{name: "v"}, %IR.Int{value: 0}]}
             ],
             body: [
               %IR.Atom{relation: source.name, args: args},
               %IR.Atom{relation: "in_n", args: [%IR.Wildcard{}]}
             ]
           }, st}
      end

    v = %IR.Var{name: "v"}

    {grown, st} =
      choose(st, [
        %IR.Construct{constructor: "wrap", args: [v]},
        %IR.Construct{constructor: "pair", args: [v, %IR.Cons{head: v, tail: %IR.Nil{}}]},
        %IR.Construct{
          constructor: "pair",
          args: [%IR.Construct{constructor: "unit", args: []}, %IR.Cons{head: v, tail: %IR.Nil{}}]
        }
      ])

    step = %IR.Rule{
      heads: [
        %IR.Atom{
          relation: relation.name,
          args: [grown, %IR.BinOp{op: :add, left: %IR.Var{name: "d"}, right: %IR.Int{value: 1}}]
        }
      ],
      body: [
        %IR.Atom{relation: relation.name, args: [v, %IR.Var{name: "d"}]},
        %IR.Compare{op: :lt, left: %IR.Var{name: "d"}, right: %IR.Int{value: 2}}
      ]
    }

    {%{relations: [relation], statements: [base, step]}, st}
  end

  # A relation that grows a list of strings a cell at a time, and takes
  # it apart again by its tail.
  defp grow_list(index, st) do
    relation = %{name: "s#{index}", types: [:names, :int32], layer: index, kind: :plain}
    tails = %{name: "t#{index}", types: [:names], layer: index, kind: :plain}
    l = %IR.Var{name: "l"}
    d = %IR.Var{name: "d"}
    {bound, st} = choose(st, [2, 1, 3])

    statements = [
      %IR.Rule{
        heads: [%IR.Atom{relation: relation.name, args: [%IR.Nil{}, %IR.Int{value: 0}]}],
        body: [%IR.Atom{relation: "in_n", args: [%IR.Wildcard{}]}]
      },
      %IR.Rule{
        heads: [
          %IR.Atom{
            relation: relation.name,
            args: [
              %IR.Cons{head: %IR.Var{name: "x"}, tail: l},
              %IR.BinOp{op: :add, left: d, right: %IR.Int{value: 1}}
            ]
          }
        ],
        body: [
          %IR.Atom{relation: relation.name, args: [l, d]},
          %IR.Atom{relation: "in_s", args: [%IR.Var{name: "x"}]},
          %IR.Compare{op: :lt, left: d, right: %IR.Int{value: bound}}
        ]
      },
      %IR.Rule{
        heads: [%IR.Atom{relation: tails.name, args: [l]}],
        body: [%IR.Atom{relation: relation.name, args: [l, %IR.Wildcard{}]}]
      },
      %IR.Rule{
        heads: [%IR.Atom{relation: tails.name, args: [l]}],
        body: [
          %IR.Atom{relation: tails.name, args: [%IR.Cons{head: %IR.Wildcard{}, tail: l}]}
        ]
      }
    ]

    {%{relations: [relation, tails], statements: statements}, st}
  end

  # Values that no rule builds: a fact's.
  defp facts(relation, st) do
    {some?, st} = flip(st, 30)

    if some? and :rec not in relation.types do
      {count, st} = pick(st, 2)

      times(st, count + 1, fn st ->
        {args, st} =
          Enum.map_reduce(relation.types, st, fn type, st ->
            {arg, _vars, st} = term(type, 2, :ground, [], st)
            {arg, st}
          end)

        {%IR.Fact{relation: relation.name, args: args}, st}
      end)
    else
      {[], st}
    end
  end

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  # A variable the rule has bound: its type, whether a relation of the
  # rule's own layer gave it (a value built around it could grow for
  # ever), and whether an atom may hold it where atoms only test.
  defp var(name, type, own?, tested?), do: %{name: name, type: type, own: own?, tested: tested?}

  defp rule(relation, readable, own, tier, st) do
    {first, st} = choose(st, Enum.filter(readable, &(&1.kind == :input)))
    {more, st} = pick(st, 3)

    {others, st} =
      times(st, more, fn st ->
        {mine?, st} = if own == [], do: {false, st}, else: flip(st, 60)
        choose(st, if(mine?, do: own, else: readable))
      end)

    # A rule that reads its own layer reads it at least once.
    others =
      if own != [] and not Enum.any?(others, &(&1 in own)), do: [hd(own) | others], else: others

    recursive? = own != []

    {atoms, {vars, st}} =
      Enum.map_reduce([first | others], {[], st}, fn read, {vars, st} ->
        {atom, vars, st} = atom(read, vars, read in own, st)
        {atom, {vars, st}}
      end)

    {matches, {vars, st}} = extras(vars, recursive?, st)
    {tests, st} = tests(Enum.filter(readable, &(&1.layer < relation.layer)), vars, st)
    {counts, {vars, st}} = counts(Enum.filter(readable, &(&1.layer < relation.layer)), vars, st)

    patterns =
      for %IR.Atom{args: args} <- atoms, arg <- args, IR.term?(arg), not wild?(arg), do: arg

    {args, st} =
      relation.types
      |> Enum.with_index()
      |> Enum.map_reduce(st, fn {type, at}, st ->
        head(type, relation[:lattice] == at, vars, patterns, recursive?, st)
      end)

    {%IR.Rule{
       heads: [%IR.Atom{relation: relation.name, args: args}],
       body: atoms ++ matches ++ tests ++ counts,
       tier: tier
     }, st}
  end

  # A term for `!=` to hold a value apart from: a list with `_` in it
  # is `_` whole, and a term that came out with no `_` is given one, in
  # its last field or inside its only one, so that what stands before
  # it is still held to.
  defp open(%IR.Construct{args: args} = term) do
    args = Enum.map(args, &open_part/1)

    cond do
      Enum.any?(args, &wild?/1) -> %{term | args: args}
      args == [] -> term
      match?([%IR.Construct{args: [_ | _]}], args) -> %{term | args: [open(hd(args))]}
      true -> %{term | args: List.replace_at(args, -1, %IR.Wildcard{})}
    end
  end

  defp open_part(%IR.Construct{args: args} = term),
    do: %{term | args: Enum.map(args, &open_part/1)}

  defp open_part(%IR.Tuple{elements: elements} = tuple),
    do: %{tuple | elements: Enum.map(elements, &open_part/1)}

  defp open_part(other), do: if(wild?(other), do: %IR.Wildcard{}, else: other)

  defp wild?(%IR.Wildcard{}), do: true
  defp wild?(value), do: value |> IR.parts() |> Enum.any?(&wild?/1)

  # A positive atom: each column a variable, a constant, `_` or a term.
  defp atom(relation, vars, own?, st) do
    {args, {vars, st}} =
      relation.types
      |> Enum.with_index()
      |> Enum.map_reduce({vars, st}, fn {type, at}, {vars, st} ->
        # A lattice value read in its own recursion is read by a
        # variable alone, which the step rules do themselves.
        if relation[:lattice] == at do
          {name, st} = fresh(st, "v")
          {%IR.Var{name: name}, {vars ++ [var(name, type, own?, true)], st}}
        else
          {arg, vars, st} = argument(type, {:pattern, own?}, vars, st)
          {arg, {vars, st}}
        end
      end)

    {%IR.Atom{relation: relation.name, args: args}, vars, st}
  end

  # Equalities and inequalities over values: a value matched by `=`, a
  # variable given a term, two values compared.
  defp extras(vars, recursive?, st) do
    {count, st} = pick(st, 3)

    Enum.flat_map_reduce(List.duplicate(nil, count), {vars, st}, fn _, {vars, st} ->
      valued = Enum.filter(vars, &is_map_key(@types, &1.type))
      {kind, st} = choose(st, [:match, :give, :differ, :same, :match, :apart])
      # A variable given a list says nothing of which list type it is,
      # so only a union value is given: its constructor names its type.
      items = Enum.filter(valued, &(&1.type == :item))
      kind = if kind in [:give, :apart] and items == [], do: :match, else: kind

      case {kind, valued} do
        {_kind, []} ->
          {[], {vars, st}}

        {:match, valued} ->
          {subject, st} = choose(st, valued)
          before = vars
          {pattern, vars, st} = term(subject.type, 2, {:pattern, subject.own}, vars, st)

          # What a record gives its components is computed, and no atom
          # that only tests may hold it.
          vars =
            if subject.type == :rec do
              Enum.map(vars, &if(&1 in before, do: &1, else: %{&1 | tested: false}))
            else
              vars
            end

          {flipped?, st} = flip(st, 30)
          left = %IR.Var{name: subject.name}

          compare =
            if flipped?,
              do: %IR.Compare{op: :eq, left: pattern, right: left},
              else: %IR.Compare{op: :eq, left: left, right: pattern}

          # A pattern that is one variable would be an equality of two
          # variables, which is the `:same` case's.
          if is_struct(pattern, IR.Var) or is_struct(pattern, IR.Wildcard),
            do: {[], {before, st}},
            else: {[compare], {vars, st}}

        {:give, _valued} ->
          {like, st} = choose(st, items)
          {value, _vars, st} = term(like.type, 2, {:build, recursive?}, vars, st)
          {name, st} = fresh(st, "v")

          if is_struct(value, IR.Var) do
            {[], {vars, st}}
          else
            given = var(name, like.type, recursive?, true)

            {[%IR.Compare{op: :eq, left: %IR.Var{name: name}, right: said(value, like.type)}],
             {vars ++ [given], st}}
          end

        {:differ, valued} ->
          {subject, st} = choose(st, valued)
          {value, _vars, st} = term(subject.type, 2, {:build, false}, vars, st)
          {[%IR.Compare{op: :ne, left: %IR.Var{name: subject.name}, right: value}], {vars, st}}

        # A value held apart from a term with `_` in it: none the term
        # spells. A term whose `_` stands inside a list is none `!=`
        # takes, and is left out.
        {:apart, _valued} ->
          {subject, st} = choose(st, items)
          {pattern, _vars, st} = made(:item, 2, {:test, false}, vars, st)
          pattern = open(pattern)
          left = %IR.Var{name: subject.name}

          if Normal.apart?(left, pattern),
            do: {[%IR.Compare{op: :ne, left: left, right: pattern}], {vars, st}},
            else: {[], {vars, st}}

        {:same, valued} ->
          {subject, st} = choose(st, valued)

          case Enum.filter(valued, &(&1.type == subject.type and &1.name != subject.name)) do
            [] ->
              {[], {vars, st}}

            others ->
              {other, st} = choose(st, others)
              {op, st} = choose(st, [:eq, :ne])

              {[
                 %IR.Compare{
                   op: op,
                   left: %IR.Var{name: subject.name},
                   right: %IR.Var{name: other.name}
                 }
               ], {vars, st}}
          end
      end
    end)
  end

  # Negated atoms over the layers before.
  defp tests(_earlier = [], _vars, st), do: {[], st}

  defp tests(earlier, vars, st) do
    {some?, st} = flip(st, 45)

    if some? do
      {relation, st} = choose(st, earlier)
      {args, st} = test_args(relation, vars, false, st)
      {[%IR.Not{literal: %IR.Atom{relation: relation.name, args: args}}], st}
    else
      {[], st}
    end
  end

  defp test_args(relation, vars, counting?, st) do
    relation.types
    |> Enum.with_index()
    |> Enum.map_reduce(st, fn {type, at}, st ->
      if relation[:lattice] == at do
        {%IR.Wildcard{}, st}
      else
        {arg, _vars, st} = argument(type, {:test, counting?}, vars, st)
        {arg, st}
      end
    end)
  end

  # A count over a relation of the layers before, its value a number
  # the head may hold.
  defp counts(_earlier = [], vars, st), do: {[], {vars, st}}

  defp counts(earlier, vars, st) do
    {some?, st} = flip(st, 30)

    if some? do
      {relation, st} = choose(st, earlier)
      {args, st} = test_args(relation, vars, true, st)
      {name, st} = fresh(st, "v")

      counted = %IR.Compare{
        op: :eq,
        left: %IR.Var{name: name},
        right: %IR.Aggregate{op: :count, body: [%IR.Atom{relation: relation.name, args: args}]}
      }

      {[counted], {vars ++ [var(name, :int32, false, false)], st}}
    else
      {[], {vars, st}}
    end
  end

  # A head's column: a variable of the type, a term built from the
  # rule's variables, or a pattern of the body spelled again.
  defp head(type, lattice?, vars, patterns, recursive?, st) do
    again = if is_map_key(@types, type), do: Enum.filter(patterns, &(shape(&1) == type)), else: []
    {again?, st} = if again == [], do: {false, st}, else: flip(st, 30)

    cond do
      again? ->
        choose(st, again)

      lattice? ->
        {value, _vars, st} = term(type, 0, {:build, false}, vars, st)
        {value, st}

      true ->
        {value, _vars, st} = term(type, 2, {:build, recursive?}, vars, st)
        {value, st}
    end
  end

  # The type a body's term is of, where its shape says.
  defp shape(%IR.Construct{}), do: :item
  defp shape(_list), do: nil

  # ---------------------------------------------------------------------------
  # Terms
  # ---------------------------------------------------------------------------

  # An atom's argument. A record is read into a variable there and
  # taken apart by `=`: an atom's argument is never a tuple.
  defp argument(:rec, mode, vars, st) do
    {roll, st} = pick(st, 4)
    known = usable(vars, :rec, mode, 2)

    cond do
      match?({:pattern, _}, mode) and (roll < 2 or known == []) ->
        {name, st} = fresh(st, "v")
        {:pattern, own?} = mode
        {%IR.Var{name: name}, vars ++ [var(name, :rec, own?, true)], st}

      known != [] and roll < 3 ->
        {found, st} = choose(st, known)
        {%IR.Var{name: found.name}, vars, st}

      true ->
        {%IR.Wildcard{}, vars, st}
    end
  end

  defp argument(type, mode, vars, st), do: term(type, 2, mode, vars, st)

  # A value of `type` in one of four places:
  #
  #   * `{:pattern, own?}` — a positive atom's argument or the term of a
  #     match: a new variable, a bound one, a constant, `_` or a term
  #     of those;
  #   * `{:build, recursive?}` — a head's value or a compared one: a
  #     bound variable, a constant or a term of those. In a recursive
  #     rule no variable of the rule's own layer stands inside a term;
  #   * `{:test, counting?}` — a negated or counted atom's argument: a
  #     bound variable an atom may hold, a constant, `_` or a term of
  #     those, and in a count a variable of its own;
  #   * `:ground` — constants.
  defp term(type, depth, mode, vars, st) do
    {roll, st} = pick(st, 10)
    known = usable(vars, type, mode, depth)

    cond do
      # A constant, where the plainest choice of a place is one.
      mode == :ground ->
        made(type, depth, mode, vars, st)

      match?({:pattern, _}, mode) and roll in [0, 1, 2, 3] ->
        {name, st} = fresh(st, "v")
        {:pattern, own?} = mode
        # A record a term holds is computed from the term's columns, and
        # no atom that only tests may hold it.
        {%IR.Var{name: name}, vars ++ [var(name, type, own?, type != :rec)], st}

      match?({:pattern, _}, mode) and roll == 4 ->
        {%IR.Wildcard{}, vars, st}

      match?({:test, _}, mode) and roll in [0, 1] ->
        {%IR.Wildcard{}, vars, st}

      mode == {:test, true} and roll == 2 ->
        # A variable of the count's own: named here and nowhere else.
        {name, st} = fresh(st, "c")
        {%IR.Var{name: name}, vars, st}

      known != [] and roll in [3, 4, 5, 6] ->
        {found, st} = choose(st, known)
        {%IR.Var{name: found.name}, vars, st}

      true ->
        made(type, depth, mode, vars, st)
    end
  end

  # The variables a place may hold.
  defp usable(vars, type, mode, depth) do
    Enum.filter(vars, fn var ->
      var.type == type and
        case mode do
          {:pattern, _own?} -> true
          # A head's own column may copy any value; inside a term a
          # recursive rule holds none of its own layer's.
          {:build, true} -> not var.own or depth == 2
          {:build, false} -> true
          {:test, _counting?} -> var.tested
          :ground -> false
        end
    end)
  end

  defp made(type, _depth, _mode, vars, st) when type == :symbol do
    {value, st} = choose(st, @symbols)
    {%IR.Str{value: value}, vars, st}
  end

  defp made(:int32, _depth, _mode, vars, st) do
    {value, st} = choose(st, @numbers)
    {%IR.Int{value: value}, vars, st}
  end

  defp made(type, depth, mode, vars, st) do
    inner = if match?({:build, true}, mode), do: 1, else: depth

    case Map.fetch!(@types, type) do
      {:union, constructors} ->
        # At the bottom, the constructors that hold no value of a type
        # that may hold itself.
        allowed =
          if depth > 0,
            do: constructors,
            else: Enum.take(constructors, 2) ++ [List.last(constructors)]

        {{name, fields}, st} = choose(st, [List.last(allowed) | allowed])

        {args, {vars, st}} =
          Enum.map_reduce(fields, {vars, st}, fn field, {vars, st} ->
            {arg, vars, st} = term(field, min(inner, depth) - 1, mode, vars, st)
            {arg, {vars, st}}
          end)

        {%IR.Construct{constructor: name, args: args}, vars, st}

      {:list, element} ->
        {cell?, st} = if depth > 0, do: flip(st, 60), else: {false, st}

        if cell? do
          {head, vars, st} = term(element, min(inner, depth) - 1, mode, vars, st)
          {tail, vars, st} = term(type, min(inner, depth) - 1, mode, vars, st)
          {%IR.Cons{head: head, tail: tail}, vars, st}
        else
          {%IR.Nil{}, vars, st}
        end

      {:tuple, fields} ->
        {elements, {vars, st}} =
          Enum.map_reduce(fields, {vars, st}, fn field, {vars, st} ->
            {element, vars, st} = term(field, max(depth - 1, 0), mode, vars, st)
            {element, {vars, st}}
          end)

        {%IR.Tuple{elements: elements}, vars, st}
    end
  end
end
