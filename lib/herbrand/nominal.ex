defmodule Herbrand.Nominal do
  @moduledoc """
  Which nominal subtype each derived column of a project's programs
  holds, worked out from the columns whose types are given.

  A program's inputs come typed from outside: `function(id: func_id)`.
  The relations its rules derive were declared before the types were,
  each column a `symbol` or a `number`. `infer/1` reads every program of
  a project together and follows the values: a column that only ever
  takes `func_id` values is a `func_id` column, and saying so lets the
  checker refuse the rule that joins it against an instruction's. It is
  a development tool, run when types are introduced or a schema's change
  (`mix herbrand.nominal`), and it decides nothing a reader could not:
  it reports what it typed, what it left and why.

  ## Columns

  A column is a field of a declaration, by the declaration's file,
  line and name: a component's relation is one column set however many
  instances are made of it, and the relation of a demanded relation's
  keys, which is declared where that relation is, is another relation.
  A relation one program writes to a file and another reads as an input
  of the file's name is one relation, so its two declarations get one
  answer.

  A column is *given* when its type is not this tool's to choose: it is
  declared with a subtype already, it belongs to a relation that is an
  input everywhere and that no program writes, it belongs to a library
  relation (`library: true`: programs outside the project fill and read
  it, with values of types this tool cannot see), or its type is one no
  subtype is of (a tuple, a lattice, an `int64`). Every other column is
  *open*.

  ## Flows

  Values reach an open column through the heads of the rules deriving
  it, each rule read as FlowLog reads it (`Herbrand.Check.Normal`). A
  head's variable has the most specific type of the columns its positive
  atoms put it in, as in FlowLog's check; while none of those is typed
  it carries whatever reaches them. A constant carries nothing. An
  expression (`a <> b`, a count) carries `:built`, and a variable held
  only by given columns of the parent type carries `:plain`: either
  means the column takes a value no subtype vouches for.

  An open column is typed when exactly one subtype reaches it and
  nothing built or plain does, and the typing leaves every rule one
  FlowLog accepts with no cast added: a column into which a rule or a
  fact writes a string that a closed type does not list is not typed
  with that type, and one into which any string is written is not typed
  with a sealed type, whose values only its makers make. A column
  nothing reaches (a table of constants) takes the one subtype it is
  joined against, if there is exactly one. Typing one column settles
  others, so this runs to a fixpoint.

  ## What is left, and reported

    * `:mixed` — two or more subtypes reach the column. It stays as it
      is. This is a candidate defect: a column swapped in some rule, or
      a relation that holds either kind on purpose. A component's column
      that is one subtype in each instance and another in another is
      `generic`: the component is used at two types, which one
      declaration cannot say.
    * `:joined` — one subtype reaches the column, and a rule joins or
      compares it with a column of another. Also a candidate defect.
    * `:built`, `:plain` — one subtype reaches it together with built or
      plain values. Typing it would take a cast, so it stays.
    * `:unvouched` — one subtype reaches it through a column that itself
      stays untyped, so typing it would take a cast too.
    * `:none` — no subtype reaches it.
    * `:crossed` — a column no subtype reaches that is joined against
      two of them: the weakest sign, listed apart.

  ## Stability

  Documented, not promised: a tool for an author moving rules to nominal
  types. While Herbrand is 0.x a minor release may change it; a caller
  pins `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins
  alias Herbrand.Program

  @typedoc "A declaration: the file and line of its `relation`."
  @type site :: {Path.t(), pos_integer()}

  @typedoc "A column, shown: `relation.field`, and each declaration of it with the field's name."
  @type column :: %{name: String.t(), sites: [{site(), field :: String.t()}], root: String.t()}

  @typedoc "Where a subtype reaches a column: the rule, and the column it comes through."
  @type witness :: %{type: String.t(), at: site(), from: String.t()}

  @typedoc """
  A column left as declared, with the rule a value no subtype vouches
  for reaches it through and the column that value comes from, when one
  does.
  """
  @type left :: %{column: column(), at: site() | nil, from: String.t() | nil}

  @type report :: %{
          typed: [%{column: column(), type: String.t(), by: :flow | :join}],
          mixed: [
            %{
              column: column(),
              arrivals: [witness()],
              instances: [{relation :: String.t(), [type :: String.t()]}],
              generic: boolean()
            }
          ],
          joined: [%{column: column(), type: String.t(), with: witness(), var: String.t()}],
          crossed: [%{column: column(), with: [witness()]}],
          left: %{
            none: [column()],
            built: [left()],
            plain: [left()],
            unvouched: [left()]
          }
        }

  @doc """
  The types of the open columns of `programs`, read as one project's:
  what to type, and what was left and why.
  """
  @spec infer([Linked.t()]) :: report()
  def infer(programs) when is_list(programs) do
    read = Enum.map(programs, &read/1)
    parents = for %{subtypes: subtypes} <- read, pair <- subtypes, into: %{}, do: pair
    classes = classes(read)
    columns = columns(read, classes, parents)
    rules = read |> Enum.flat_map(&skeletons(&1, classes)) |> Enum.uniq()
    closed = for %{closed: closed} <- read, pair <- closed, into: %{}, do: pair
    sealed = for %{sealed: sealed} <- read, name <- sealed, into: MapSet.new(), do: name

    ctx = %{
      rules: rules,
      parents: parents,
      closed: closed,
      sealed: sealed,
      neighbours: neighbours(rules)
    }

    state = %{types: Map.new(columns, fn {unit, column} -> {unit, column.state} end), log: []}
    state |> solve(ctx) |> report(columns, ctx)
  end

  @doc """
  The report of the columns declared where `own?` says, and of no
  other: a column is kept when one of its declarations is at a site
  `own?` answers true for.

  A project's programs include a library's rule modules, and the
  inference reads them all together, as it must to follow a value. What
  it finds in the library's columns is the library's to judge and to
  change, so a project is shown its own (`mix herbrand.nominal`).
  """
  @spec of(report(), (site() -> boolean())) :: report()
  def of(report, own?) when is_function(own?, 1) do
    keep = fn entries -> Enum.filter(entries, &own_column?(&1, own?)) end

    %{
      typed: keep.(report.typed),
      mixed: keep.(report.mixed),
      joined: keep.(report.joined),
      crossed: keep.(report.crossed),
      left: Map.new(report.left, fn {why, columns} -> {why, keep.(columns)} end)
    }
  end

  # An entry of a report is a column, or holds one.
  defp own_column?(%{column: column}, own?), do: own_column?(column, own?)

  defp own_column?(%{sites: sites}, own?),
    do: Enum.any?(sites, fn {site, _field} -> own?.(site) end)

  # ---------------------------------------------------------------------------
  # Reading the programs
  # ---------------------------------------------------------------------------

  # The inference reports each column at its declaration, so it reads
  # programs that kept where their statements were written.
  defp read(%Linked{origins: nil}) do
    raise ArgumentError,
          "the inference reads programs traced from their rule modules " <>
            "(`Herbrand.Link.trace!/1`): this one keeps no record of where its statements " <>
            "were written"
  end

  defp read(%Linked{program: program, origins: origins}) do
    flat = Program.instantiate(program)

    declared = Map.new(flat.relations, &{&1.key, true})

    for {%IR.Input{relation: relation}, _origin} <- flat.inputs,
        not is_map_key(declared, Herbrand.Name.key(relation)) do
      raise ArgumentError,
            "the program reads an input `#{relation}` that it does not declare: the " <>
              "inference reads programs the checker accepts (`Herbrand.Check`, `H0101`)"
    end

    site = fn id ->
      %{file: file, line: line} = Origins.place(origins, id)
      {file, line}
    end

    relations =
      for relation <- flat.relations, into: %{} do
        local = relation.name |> String.split(".") |> List.last()

        {file, line} = at = site.(relation.id)

        {relation.key,
         %{
           site: at,
           # Two relations may be declared at one line: a demanded
           # relation declares the relation of its keys where it stands.
           # A declaration is told from another by its name too.
           declaration: {file, line, local},
           name: local,
           fields: relation.fields,
           library: relation.library
         }}
      end

    %{
      relations: relations,
      inputs:
        MapSet.new(flat.inputs, fn {input, _origin} -> Herbrand.Name.key(input.relation) end),
      # A relation written to `stem.ext` is what a program reading the
      # input `stem` reads.
      written:
        for(
          {%IR.Output{relation: relation, params: params}, _origin} <- flat.outputs,
          {"filename", file} <- params,
          do: {Herbrand.Name.key(relation), file |> Path.rootname() |> Herbrand.Name.key()}
        ),
      subtypes:
        for(
          {%IR.TypeDecl{kind: :subtype, name: name, type: type}, _origin} <- flat.types,
          do: {name, type}
        ),
      # A closed type's members: a column of the type holds no other
      # string.
      closed:
        for(
          {%IR.TypeDecl{kind: :subtype, name: name, members: [_ | _] = members}, _origin} <-
            flat.types,
          do: {name, members}
        ),
      # A sealed type's values are made by its makers alone: no rule
      # writes a string where a column of the type stands.
      sealed:
        for(
          {%IR.TypeDecl{kind: :subtype, name: name, made_by: made_by}, _origin} <- flat.types,
          made_by != nil,
          do: name
        ),
      rules:
        for(
          {rule, origin} <- flat.rules,
          normal <- Normal.expand(rule),
          {:ok, rule} <- [Normal.substitute(normal)],
          do: {site.(origin.id), rule}
        ),
      # A fact writes its constants as a rule's head does.
      facts:
        for(
          {%IR.Fact{relation: relation, args: args}, origin} <- flat.facts,
          is_list(args),
          do: {site.(origin.id), relation, args}
        )
    }
  end

  # Each declaration's class: itself, or the one declaration that stands
  # for it and for every declaration of the relation it exchanges.
  defp classes(read) do
    links =
      for %{relations: relations, written: written} <- read,
          {key, stem} <- written,
          %{relations: reading, inputs: inputs} <- read,
          MapSet.member?(inputs, stem),
          do: {Map.fetch!(relations, key).declaration, Map.fetch!(reading, stem).declaration}

    declarations =
      for %{relations: relations} <- read,
          {_key, %{declaration: declaration}} <- relations,
          uniq: true,
          do: declaration

    merge(links, Map.new(declarations, &{&1, &1}))
  end

  defp merge(links, classes) do
    merged =
      Enum.reduce(links, classes, fn {one, other}, classes ->
        {a, b} = {Map.fetch!(classes, one), Map.fetch!(classes, other)}

        if a == b,
          do: classes,
          else: Map.new(classes, fn {s, c} -> {s, if(c == max(a, b), do: min(a, b), else: c)} end)
      end)

    if merged == classes, do: classes, else: merge(links, merged)
  end

  # Every column by its unit (its class and index): how to show it, and
  # whether it is typed, open, or given.
  defp columns(read, classes, parents) do
    occurrences =
      for %{relations: relations, inputs: inputs, written: written} <- read,
          {key, relation} <- relations do
        derived? = not MapSet.member?(inputs, key) or List.keymember?(written, key, 0)
        {Map.fetch!(classes, relation.declaration), relation, derived?}
      end

    exchanged =
      for {declaration, class} <- classes, declaration != class, into: MapSet.new(), do: class

    roots = for {name, _parent} <- parents, into: MapSet.new(), do: root(name, parents)

    occurrences
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.flat_map(fn {class, group} ->
      open? =
        (Enum.any?(group, &elem(&1, 2)) or MapSet.member?(exchanged, class)) and
          not Enum.any?(group, fn {_class, relation, _derived?} -> relation.library end)

      declared =
        group
        |> Enum.map(&elem(&1, 1))
        |> Enum.uniq_by(& &1.declaration)
        |> Enum.sort_by(& &1.declaration)

      [%{name: name, fields: fields} | _] = declared

      for {%IR.Field{name: field, type: type}, index} <- Enum.with_index(fields) do
        state =
          case type do
            {:named, named} when is_map_key(parents, named) ->
              {:typed, named}

            primitive when is_atom(primitive) ->
              if(open? and MapSet.member?(roots, primitive), do: :open, else: :given)

            _tuple_or_lattice ->
              :given
          end

        sites =
          for relation <- declared, do: {relation.site, Enum.at(relation.fields, index).name}

        {{class, index},
         %{
           name: "#{name}.#{field}",
           sites: sites,
           state: state,
           root: spelled(root(type, parents))
         }}
      end
    end)
    |> Map.new()
  end

  defp root({:named, name}, parents) when is_map_key(parents, name),
    do: root(parents[name], parents)

  defp root(name, parents) when is_binary(name), do: root({:named, name}, parents)
  defp root(type, _parents), do: type

  defp spelled(:symbol), do: "symbol"
  defp spelled(:int32), do: "number"
  defp spelled({:named, name}), do: name
  defp spelled(primitive) when is_atom(primitive), do: Atom.to_string(primitive)
  defp spelled(_tuple_or_lattice), do: "a tuple or a lattice"

  # A rule as the columns its variables stand in: `head` each head
  # column with what fills it, `pos` and `neg` each variable's body
  # columns, `eqs` the comparisons of two variables. A column here is a
  # node: the declaration's column in one instance of its relation
  # (`nil` for a relation of the top level), so that what reaches a
  # component's column in one instance is not read as reaching it in
  # another.
  defp skeletons(%{relations: relations, rules: rules, facts: facts}, classes) do
    node = fn relation, index ->
      key = Herbrand.Name.key(relation)
      instance = if String.contains?(key, "."), do: key
      {Map.fetch!(classes, Map.fetch!(relations, key).declaration), instance, index}
    end

    head = fn relation, args ->
      for {arg, index} <- Enum.with_index(args), do: {node.(relation, index), value(arg)}
    end

    derived =
      for {at, rule} <- rules do
        {pos, neg, eqs} = body(rule.body, node, {[], [], []})

        %{
          at: at,
          head: head.(rule.relation, rule.args),
          pos: Enum.uniq(pos),
          neg: Enum.uniq(neg),
          eqs: Enum.uniq(eqs)
        }
      end

    stated =
      for {at, relation, args} <- facts, is_map_key(relations, Herbrand.Name.key(relation)) do
        %{at: at, head: head.(relation, args), pos: [], neg: [], eqs: []}
      end

    derived ++ stated
  end

  defp body(preds, node, acc) do
    Enum.reduce(preds, acc, fn
      {:atom, sign, relation, args, _path}, {pos, neg, eqs} ->
        held =
          for {%IR.Var{name: var}, index} <- Enum.with_index(args),
              do: {var, node.(relation, index)}

        if sign == :positive, do: {held ++ pos, neg, eqs}, else: {pos, held ++ neg, eqs}

      {:compare, op, %IR.Var{name: left}, %IR.Var{name: right}, _path}, {pos, neg, eqs}
      when is_atom(op) ->
        {pos, neg, [{left, right} | eqs]}

      {:compare, _op, _left, _right, _path}, acc ->
        acc

      {:aggregate, _var, _op, _target, inner, _path}, acc ->
        body(inner, node, acc)
    end)
  end

  defp value(%IR.Var{name: name}), do: {:var, name}
  defp value(%IR.Cast{type: type}), do: {:cast, spelled(type)}
  defp value(%IR.Str{value: text}), do: {:const, text}
  defp value(%struct{}) when struct in [IR.Int, IR.Bool, IR.Float], do: :const
  defp value({:proj, _tuple, _index}), do: :plain
  defp value(_computed), do: :built

  defp unit({class, _instance, index}), do: {class, index}

  # Each column with the columns a rule brings it together with, by a
  # shared variable or a comparison, and the rule: what a column is
  # joined with whatever reaches it.
  defp neighbours(rules) do
    for rule <- rules,
        held = rule.pos ++ rule.neg,
        {var, node} <- held,
        beside <- together(var, rule, held),
        unit(beside) != unit(node),
        uniq: true do
      {unit(node), {unit(beside), rule.at}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp together(var, rule, held) do
    equal =
      for {a, b} <- rule.eqs, a == var or b == var, do: if(a == var, do: b, else: a)

    for({name, node} <- held, name == var or name in equal, do: node) ++
      for({node, {:var, ^var}} <- rule.head, do: node)
  end

  # ---------------------------------------------------------------------------
  # The fixpoint
  # ---------------------------------------------------------------------------

  # One round types what is settled. A round that types nothing closes
  # what cannot be typed, the mixed columns first: their being closed is
  # what the columns downstream of them are then judged by.
  defp solve(state, ctx) do
    arriving = arriving(ctx.rules, state.types)
    reached = reached(arriving, state.types)
    proposed = joined_alone(clean(reached), reached, state.types, ctx)
    {kept, conflicts} = prune(proposed, state.types, ctx, [])

    if map_size(kept) > 0 or conflicts != [] do
      conflicts = Enum.uniq_by(conflicts, & &1.unit)

      types =
        Enum.reduce(conflicts, state.types, &Map.put(&2, &1.unit, {:left, :joined}))

      types =
        Enum.reduce(kept, types, fn {unit, {type, _by}}, types ->
          Map.put(types, unit, {:typed, type})
        end)

      log =
        for({unit, {type, by}} <- kept, do: {:typed, unit, type, by}) ++
          for(conflict <- conflicts, do: {:joined, conflict})

      solve(%{state | types: types, log: log ++ state.log}, ctx)
    else
      close(state, reached, ctx)
    end
  end

  defp close(state, reached, ctx) do
    mixed = for {unit, instances} <- reached, length(nominal(instances)) > 1, do: unit

    if mixed != [] do
      # A column is mixed in its own right when two subtypes reach it
      # other than through a column that is mixed itself. Where every
      # mixed column is mixed through another, all are closed.
      own = ctx.rules |> arriving(state.types, MapSet.new(mixed)) |> reached(state.types)
      first = Enum.filter(mixed, &(length(nominal(Map.get(own, &1, []))) > 1))
      closed = if first == [], do: mixed, else: first

      log = for unit <- closed, do: {:mixed, unit, Map.fetch!(reached, unit)}
      types = Enum.reduce(closed, state.types, &Map.put(&2, &1, {:left, :mixed}))
      solve(%{state | types: types, log: log ++ state.log}, ctx)
    else
      blocked =
        for {unit, instances} <- reached, [_type] <- [nominal(instances)] do
          case unvouched(instances) do
            {:built, witness} -> {unit, :built, witness}
            {:plain, witness} -> {unit, plain(witness, state.types), witness}
            nil -> {unit, :unvouched, nil}
          end
        end

      types =
        Enum.reduce(blocked, state.types, fn {unit, why, _witness}, types ->
          Map.put(types, unit, {:left, why})
        end)

      log = for {unit, why, witness} <- blocked, do: {:left, unit, why, witness}
      %{state | types: types, log: log ++ state.log}
    end
  end

  # What is plain comes from a column given as the parent type, or from
  # one this run left untyped.
  defp plain(%{from: from}, types) do
    if match?({:left, _why}, types[unit(from)]), do: :unvouched, else: :plain
  end

  # What reaches each open column, by the instance of its relation.
  defp reached(arriving, types) do
    arriving
    |> Enum.filter(fn {node, _labels} -> types[unit(node)] == :open end)
    |> Enum.group_by(
      fn {node, _labels} -> unit(node) end,
      fn {{_class, instance, _index}, labels} -> {instance, labels} end
    )
  end

  defp nominal(instances) do
    for {_instance, labels} <- instances,
        {type, _witness} <- labels,
        is_binary(type),
        uniq: true do
      type
    end
  end

  # A value no subtype vouches for, when one reaches the column: one an
  # expression builds first, since no typing of another column mends it.
  defp unvouched(instances) do
    find = fn label ->
      Enum.find_value(instances, fn {_instance, labels} ->
        with %{^label => witness} <- labels, do: {label, witness}, else: (_ -> nil)
      end)
    end

    find.(:built) || find.(:plain)
  end

  # What reaches each node of an open column: `%{label => witness}`, a
  # label a subtype's name, `:built` or `:plain`, a witness the rule it
  # arrives by, the node it started from and the node it came through.
  # Arrivals through a column in `skip` are not counted.
  defp arriving(rules, types, skip \\ MapSet.new()) do
    heads =
      for rule <- rules,
          {node, arg} <- rule.head,
          types[unit(node)] == :open,
          do: {node, arg, rule}

    flow(heads, types, skip, %{})
  end

  defp flow(heads, types, skip, arriving) do
    next =
      Enum.reduce(heads, arriving, fn {node, arg, rule}, arriving ->
        found = Map.new(carried(arg, rule, types, arriving, skip))
        Map.update(arriving, node, found, &Map.merge(found, &1))
      end)

    if next == arriving, do: arriving, else: flow(heads, types, skip, next)
  end

  defp carried(:const, _rule, _types, _arriving, _skip), do: []
  defp carried({:const, _text}, _rule, _types, _arriving, _skip), do: []

  defp carried(:built, rule, _types, _arriving, _skip),
    do: [{:built, %{at: rule.at, from: nil, through: nil}}]

  defp carried(:plain, rule, _types, _arriving, _skip),
    do: [{:plain, %{at: rule.at, from: nil, through: nil}}]

  defp carried({:cast, type}, rule, _types, _arriving, _skip),
    do: [{type, %{at: rule.at, from: nil, through: nil}}]

  defp carried({:var, var}, rule, types, arriving, skip) do
    nodes = for {^var, node} <- rule.pos, do: node
    typed = for node <- nodes, {:typed, type} <- [types[unit(node)]], do: {type, node}

    cond do
      # An aggregate's value, or a variable no atom binds.
      nodes == [] ->
        [{:built, %{at: rule.at, from: nil, through: nil}}]

      typed != [] ->
        for {type, node} <- typed, do: {type, %{at: rule.at, from: node, through: node}}

      true ->
        inherited =
          for node <- nodes,
              types[unit(node)] == :open,
              not MapSet.member?(skip, unit(node)),
              {label, witness} <- Map.get(arriving, node, %{}),
              do: {label, %{at: rule.at, from: witness.from, through: node}}

        plain =
          for node <- nodes,
              types[unit(node)] != :open,
              do: {:plain, %{at: rule.at, from: node, through: node}}

        inherited ++ Enum.take(plain, 1)
    end
  end

  # The columns one subtype reaches and nothing else does.
  defp clean(reached) do
    for {unit, instances} <- reached,
        [type] <- [nominal(instances)],
        unvouched(instances) == nil,
        into: %{},
        do: {unit, {type, :flow}}
  end

  # A column nothing reaches is typed by the one subtype it is joined
  # against, and its being typed may settle another such column.
  defp joined_alone(proposed, reached, types, ctx) do
    more =
      for {unit, :open} <- types,
          not is_map_key(proposed, unit),
          Enum.all?(Map.get(reached, unit, []), fn {_instance, labels} -> labels == %{} end),
          [type] <- [unit |> beside(types, proposed, ctx) |> Enum.map(& &1.type) |> Enum.uniq()],
          into: %{},
          do: {unit, {type, :join}}

    if more == %{},
      do: proposed,
      else: joined_alone(Map.merge(proposed, more), reached, types, ctx)
  end

  # The typed columns a column is joined or compared with, or derived
  # into, under `proposed`.
  defp beside(unit, types, proposed, ctx) do
    for {other, at} <- Map.get(ctx.neighbours, unit, []),
        type = typed(other, types, proposed),
        is_binary(type),
        uniq: true,
        do: %{type: type, at: at, from: other}
  end

  defp typed(unit, types, proposed) do
    case proposed do
      %{^unit => {type, _by}} -> type
      _not_proposed -> with {:typed, type} <- types[unit], do: type
    end
  end

  # Proposals are withdrawn until every rule is one FlowLog accepts: a
  # head column takes a variable of its own type, and no variable or
  # comparison brings together two subtypes that do not meet.
  defp prune(proposed, types, ctx, conflicts) do
    typed = fn node -> typed(unit(node), types, proposed) end

    of = fn var, rule ->
      for {^var, node} <- rule.pos, type = typed.(node), is_binary(type), do: {type, node}
    end

    narrowed =
      for rule <- ctx.rules,
          {node, arg} <- rule.head,
          is_map_key(proposed, unit(node)),
          not fills?(arg, typed.(node), rule, of, ctx),
          uniq: true,
          do: unit(node)

    clashes =
      for rule <- ctx.rules,
          {{a, node}, {b, with_node}, var} <- meetings(rule, typed, of),
          not meets?(a, b, ctx.parents),
          {node, type, against, from} <- [{node, a, b, with_node}, {with_node, b, a, node}],
          is_map_key(proposed, unit(node)) do
        %{unit: unit(node), type: type, with: %{type: against, at: rule.at, from: from}, var: var}
      end

    withdrawn = narrowed ++ Enum.map(clashes, & &1.unit)

    if withdrawn == [],
      do: {proposed, conflicts},
      else: prune(Map.drop(proposed, withdrawn), types, ctx, clashes ++ conflicts)
  end

  defp fills?(:const, _type, _rule, _of, _ctx), do: true

  # A string is a value of a closed type only where the type lists it
  # (`H0505`), and of a subtype of one only where that one does. Of a
  # sealed type it is none (`H0507`): a column a rule or a fact writes a
  # string into is not typed with one.
  defp fills?({:const, text}, type, _rule, _of, ctx), do: member?(text, type, ctx)
  defp fills?({:cast, cast}, type, _rule, _of, ctx), do: widens?(cast, type, ctx.parents)

  defp fills?({:var, var}, type, rule, of, ctx),
    do: Enum.any?(of.(var, rule), fn {held, _node} -> widens?(held, type, ctx.parents) end)

  defp fills?(_built_or_plain, _type, _rule, _of, _ctx), do: false

  defp member?(text, type, ctx) do
    not MapSet.member?(ctx.sealed, type) and
      case ctx.closed do
        %{^type => members} -> text in members
        _open -> true
      end and
      case ctx.parents do
        %{^type => {:named, parent}} -> member?(text, parent, ctx)
        _root -> true
      end
  end

  # Every two typed columns a rule brings together: in one variable, or
  # on the two sides of a comparison.
  defp meetings(rule, typed, of) do
    in_variable =
      for {var, held} <- Enum.group_by(rule.pos ++ rule.neg, &elem(&1, 0), &elem(&1, 1)),
          one <- of.(var, rule),
          node <- held,
          type = typed.(node),
          is_binary(type),
          do: {one, {type, node}, var}

    compared =
      for {a, b} <- rule.eqs, one <- of.(a, rule), other <- of.(b, rule), do: {one, other, a}

    in_variable ++ compared
  end

  defp meets?(a, b, parents), do: widens?(a, b, parents) or widens?(b, a, parents)

  defp widens?(same, same, _parents), do: true

  defp widens?(sub, sup, parents) do
    case parents do
      %{^sub => {:named, parent}} -> widens?(parent, sup, parents)
      _root -> false
    end
  end

  # ---------------------------------------------------------------------------
  # The report
  # ---------------------------------------------------------------------------

  defp report(state, columns, ctx) do
    shown = fn unit -> Map.take(Map.fetch!(columns, unit), [:name, :sites, :root]) end

    # A column as a witness names it: in its instance, when it has one.
    name = fn
      nil ->
        "a cast"

      {_class, nil, _index} = node ->
        Map.fetch!(columns, unit(node)).name

      {_class, instance, _index} = node ->
        field = Map.fetch!(columns, unit(node)).name |> String.split(".") |> List.last()
        "#{instance}.#{field}"

      {_class, _index} = unit ->
        Map.fetch!(columns, unit).name
    end

    witness = fn type, w -> %{type: type, at: w.at, from: name.(w.from)} end
    sorted = fn entries -> Enum.sort_by(entries, & &1.column.name) end
    untouched = for {unit, :open} <- state.types, do: unit

    left = fn why ->
      sorted.(
        for {:left, unit, ^why, w} <- state.log do
          %{column: shown.(unit), at: w && w.at, from: w && w.from && name.(w.from)}
        end
      )
    end

    crossed =
      for unit <- untouched,
          beside = beside(unit, state.types, %{}, ctx),
          types = beside |> Enum.map(& &1.type) |> Enum.uniq(),
          Enum.any?(types, fn a -> Enum.any?(types, &(not meets?(a, &1, ctx.parents))) end) do
        with = for type <- types, w = Enum.find(beside, &(&1.type == type)), do: witness.(type, w)
        %{column: shown.(unit), with: with}
      end

    %{
      typed:
        sorted.(
          for {:typed, unit, type, by} <- state.log,
              do: %{column: shown.(unit), type: type, by: by}
        ),
      mixed:
        sorted.(
          for {:mixed, unit, instances} <- state.log do
            arrivals =
              for type <- Enum.sort(nominal(instances)) do
                witness.(
                  type,
                  Enum.find_value(instances, fn {_instance, labels} -> labels[type] end)
                )
              end

            by_instance =
              for {instance, labels} <- Enum.sort(instances),
                  types = for({type, _w} <- Enum.sort(labels), is_binary(type), do: type),
                  types != [],
                  do: {instance, types}

            %{
              column: shown.(unit),
              arrivals: arrivals,
              instances: by_instance,
              generic: Enum.all?(by_instance, &match?({_instance, [_one]}, &1))
            }
          end
        ),
      joined:
        sorted.(
          for {:joined, conflict} <- state.log do
            %{
              column: shown.(conflict.unit),
              type: conflict.type,
              with: witness.(conflict.with.type, conflict.with),
              var: conflict.var
            }
          end
        ),
      crossed: sorted.(crossed),
      left: %{
        none: untouched |> Enum.map(shown) |> Enum.sort_by(& &1.name),
        built: left.(:built),
        plain: left.(:plain),
        unvouched: left.(:unvouched)
      }
    }
  end

  # ---------------------------------------------------------------------------
  # Writing the types
  # ---------------------------------------------------------------------------

  @doc """
  `source` with the type of each field in `edits` replaced: `{line,
  field, type}` names the `relation` statement starting at `line`, a
  field of it and the type to declare it with. Only the type's own token
  is replaced, so every comment and all layout stay as written.

  Raises `ArgumentError` when a line holds no `relation`, the relation no
  such field, or the field's type is not a single name.
  """
  @spec retype(String.t(), [{pos_integer(), String.t(), String.t()}]) :: String.t()
  def retype(source, edits) when is_binary(source) and is_list(edits) do
    ast = Code.string_to_quoted!(source, columns: true)

    {_ast, relations} =
      Macro.prewalk(ast, %{}, fn
        {:relation, meta, [{_name, _meta, [fields]} | _opts]} = node, acc when is_list(fields) ->
          {node, Map.put(acc, meta[:line], fields)}

        node, acc ->
          {node, acc}
      end)

    edits
    |> Enum.map(fn {line, field, type} ->
      with %{^line => fields} <- relations,
           {_field, {old, meta, context}} when is_atom(old) and is_atom(context) <-
             Enum.find(fields, fn {name, _type} -> Atom.to_string(name) == field end) do
        {meta[:line], meta[:column], Atom.to_string(old), type}
      else
        _missing ->
          raise ArgumentError,
                "line #{line} declares no relation with a field `#{field}` of one type's name"
      end
    end)
    |> Enum.uniq()
    |> Enum.sort(:desc)
    |> Enum.reduce(String.split(source, "\n"), fn {line, column, old, type}, lines ->
      List.update_at(lines, line - 1, fn text ->
        {before, rest} = String.split_at(text, column - 1)
        ^old <> later = rest
        before <> type <> later
      end)
    end)
    |> Enum.join("\n")
  end
end
