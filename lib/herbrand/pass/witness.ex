defmodule Herbrand.Pass.Witness do
  @moduledoc false

  # Lowers witness columns to lattice relations of one column each, joined
  # after their fixpoint.
  #
  # A relation with witness columns holds one row for each value of its
  # other columns: of the rows derived for them, the one with the best
  # lattice value, and among those the one whose witnesses are least
  # (`docs/herbrand/semantics.md`, "Witnesses"). An engine whose lattices
  # are of one column cannot keep such a row as it goes, so for a relation
  # `r` the pass makes:
  #
  #   * `r__value`, `r` without its witnesses: the lattice value of each
  #     key, solved as any lattice relation is, inside its recursion;
  #   * `r__found`, the key and the witnesses: every witness that some
  #     rule gives for the key's final value. Each rule of `r` derives it
  #     a second time, after `r__value` is solved, with the rule's own
  #     lattice value held to the final one;
  #   * `r__least_<column>` for each witness column: the least value of
  #     the column, among the rows of `r__found` that have the least of
  #     the columns before it;
  #   * and `r` itself, a plain relation: the value joined with the least
  #     witnesses.
  #
  # So
  #
  #     relation near(root: symbol, func: symbol, depth: min(number), via: witness(symbol))
  #
  #     rule near(r, r, 0, r), do: root(r)
  #
  #     rule near(r, h, d + 1, g) do
  #       near(r, g, d, _)
  #       edge(g, h)
  #     end
  #
  # becomes
  #
  #     relation near__value(root: symbol, func: symbol, depth: min(number))
  #     relation near__found(root: symbol, func: symbol, via: symbol)
  #     relation near__least_via(root: symbol, func: symbol, via: min(symbol))
  #     relation near(root: symbol, func: symbol, depth: number, via: symbol)
  #     rule near__least_via(root, func, via), do: near__found(root, func, via)
  #
  #     rule near(root, func, depth, via) do
  #       near__value(root, func, depth)
  #       near__least_via(root, func, via)
  #     end
  #
  #     rule near__value(r, r, 0), do: root(r)
  #
  #     rule near__found(r, r, r) do
  #       root(r)
  #       near__value(r, r, 0)
  #     end
  #
  #     rule near__value(r, h, d + 1) do
  #       near__value(r, g, d)
  #       edge(g, h)
  #     end
  #
  #     rule near__found(r, h, g) do
  #       near__value(r, g, d)
  #       edge(g, h)
  #       value = d + 1
  #       near__value(r, h, value)
  #     end
  #
  # ## Atoms that read a witness relation
  #
  # A positive atom that reads no witness (each is `_`) reads `r__value`.
  # One that carries its witnesses into the head's (every witness a
  # variable the rule names nowhere else but in the same witness column
  # of a head that has as many) reads `r__value`, and in the rule that
  # derives the head's `__found` also `r__found`: every witness found for
  # the row it reads. Any other atom reads `r`, the final rows, and so
  # does a negated atom and an atom of an aggregate. `Herbrand.Check`
  # allows only the first two inside the relation's own recursion
  # (`H082`), where `r` is not yet solved.
  #
  # A rule of several heads or of a disjunction that derives or reads a
  # witness relation is written as the rules it stands for, one for each
  # head and alternative, in its place.

  @behaviour Herbrand.Pass

  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Program

  @impl true
  def feature, do: :witness

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.Relation{fields: fields}), do: shape(fields) != nil
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @doc """
  The names the pass makes for a relation named `name` whose witness
  columns are named `witnesses`, in the columns' order.
  """
  @spec generated(String.t(), [String.t()]) :: [String.t()]
  def generated(name, witnesses),
    do: [value(name), found(name) | Enum.map(witnesses, &least(name, &1))]

  @doc """
  The relation of `program`, as it is written, that a limit on
  `relation` in the lowered program is the limit of: the witness
  relation whose values `relation` holds, or `relation` itself.
  """
  @spec limited(IR.Program.t(), String.t()) :: String.t()
  def limited(%IR.Program{statements: statements}, relation) when is_binary(relation) do
    with true <- String.ends_with?(relation, "__value"),
         written = String.replace_suffix(relation, "__value", ""),
         local = written |> String.split(".") |> List.last() |> String.downcase(),
         true <- Enum.any?(statements, &declares?(&1, local)) do
      written
    else
      _other -> relation
    end
  end

  defp declares?(%IR.Relation{name: name, fields: fields}, local),
    do: String.downcase(name) == local and shape(fields) != nil

  defp declares?(%IR.Component{body: body}, local), do: Enum.any?(body, &declares?(&1, local))
  defp declares?(_other, _local), do: false

  defp value(name), do: name <> "__value"
  defp found(name), do: name <> "__found"
  defp least(name, column), do: "#{name}__least_#{column}"

  # Where a witness relation's columns are: its witnesses, its lattice
  # column, and its key, which is every other column.
  defp shape(fields) do
    indexed = Enum.with_index(fields)

    case for({%IR.Field{type: {:witness, _}}, at} <- indexed, do: at) do
      [] ->
        nil

      witnesses ->
        lattice =
          Enum.find_value(indexed, fn
            {%IR.Field{type: {kind, _}}, at} when kind in [:min, :max] -> at
            _other -> nil
          end)

        keys = for {_field, at} <- indexed, at != lattice, at not in witnesses, do: at
        %{witnesses: witnesses, lattice: lattice, keys: keys}
    end
  end

  @impl true
  def lower(%IR.Program{} = program) do
    resolutions = Program.resolutions(program)

    # The shape of the witness relation a statement's reference names,
    # or `nil` for any other relation.
    shape = fn id, spelled ->
      declared = resolutions |> Map.get(id, %{}) |> Map.get(spelled, [])

      case Enum.uniq(Enum.map(declared, &shape(&1.fields))) do
        [] ->
          nil

        [shape] ->
          shape

        _mixed ->
          raise Herbrand.Pass.Error,
                "`#{spelled}` names a relation with witnesses in one instance and another " <>
                  "relation in another; instantiate the program first " <>
                  "(`Herbrand.Pass.Instantiate`)"
      end
    end

    Pass.rewrite(program, fn
      %IR.Relation{fields: fields} = relation, _id ->
        case shape(fields) do
          nil -> [relation]
          shape -> declaration(relation, shape)
        end

      %IR.Rule{} = rule, id ->
        rule(rule, &shape.(id, &1))

      %IR.Fact{relation: spelled, args: args} = fact, id ->
        case shape.(id, spelled) do
          nil -> [fact]
          shape -> fact(spelled, positional!(spelled, args), shape)
        end

      # The relation's rows are its keys, one row each, and `r__value`
      # holds a row for each key as it is found. A rule that reads no
      # witness reads `r__value` alone, so a limit left on `r` would
      # hold a relation that nothing need compute.
      %IR.Limit{relation: spelled} = limit, id ->
        case shape.(id, spelled) do
          nil -> [limit]
          _shape -> [%{limit | relation: value(spelled)}]
        end

      other, _id ->
        [other]
    end)
  end

  defp positional!(_relation, args) when is_list(args), do: args

  defp positional!(relation, {:named, _named}) do
    raise Herbrand.Pass.Error,
          "`#{relation}` names its arguments; a pass lowers a linked program (`Herbrand.Link`)"
  end

  # ---------------------------------------------------------------------------
  # The declaration, and the rules that choose the least witness
  # ---------------------------------------------------------------------------

  defp declaration(%IR.Relation{name: name, fields: fields} = relation, shape) do
    plain = fn
      %IR.Field{type: {kind, type}} = field when kind in [:min, :max, :witness] ->
        %{field | type: type}

      field ->
        field
    end

    made = fn name, fields ->
      %IR.Relation{name: name, fields: fields, library: relation.library}
    end

    var = &%IR.Var{name: &1.name}
    keys = at(fields, shape.keys)
    witnesses = Enum.map(at(fields, shape.witnesses), plain)
    valued = Enum.reject(fields, &match?(%IR.Field{type: {:witness, _}}, &1))

    # Each witness column in turn, with the columns before it.
    steps =
      for count <- 1..length(witnesses) do
        {before, [column]} = Enum.split(Enum.take(witnesses, count), -1)
        {before, column}
      end

    least_relations =
      for {before, column} <- steps do
        made.(
          least(name, column.name),
          keys ++ before ++ [%{column | type: {:min, column.type}}]
        )
      end

    least_rules =
      for {{before, column}, index} <- Enum.with_index(steps) do
        row = Enum.map(keys ++ before ++ [column], var)
        rest = Enum.map(Enum.drop(witnesses, index + 1), fn _later -> %IR.Wildcard{} end)

        narrowed =
          case before do
            [] ->
              []

            before ->
              previous = List.last(before)

              [
                %IR.Atom{
                  relation: least(name, previous.name),
                  args: Enum.map(keys ++ before, var)
                }
              ]
          end

        %IR.Rule{
          heads: [%IR.Atom{relation: least(name, column.name), args: row}],
          body: [%IR.Atom{relation: found(name), args: row ++ rest} | narrowed]
        }
      end

    final = %IR.Rule{
      heads: [%IR.Atom{relation: name, args: Enum.map(fields, var)}],
      body: [
        %IR.Atom{relation: value(name), args: Enum.map(valued, var)},
        %IR.Atom{
          relation: least(name, List.last(witnesses).name),
          args: Enum.map(keys ++ witnesses, var)
        }
      ]
    }

    [made.(value(name), valued), made.(found(name), keys ++ witnesses)] ++
      least_relations ++
      [%{relation | fields: Enum.map(fields, plain)}] ++ least_rules ++ [final]
  end

  defp at(list, positions), do: Enum.map(positions, &Enum.at(list, &1))

  # ---------------------------------------------------------------------------
  # Facts and rules
  # ---------------------------------------------------------------------------

  # A fact gives its key a value, and a witness for that value where it
  # is the key's final one.
  defp fact(spelled, args, shape) do
    valued = without(args, shape.witnesses)

    [
      %IR.Fact{relation: value(spelled), args: valued},
      %IR.Rule{
        heads: [
          %IR.Atom{
            relation: found(spelled),
            args: at(args, shape.keys) ++ at(args, shape.witnesses)
          }
        ],
        body: [%IR.Atom{relation: value(spelled), args: valued}]
      }
    ]
  end

  defp without(args, positions) do
    for {arg, at} <- Enum.with_index(args), at not in positions, do: arg
  end

  defp rule(%IR.Rule{heads: heads, body: body} = rule, shape) do
    derives? = Enum.any?(heads, &(shape.(&1.relation) != nil))

    if derives? or reads?(body, shape),
      do: rule |> Pass.conjunctive() |> Enum.flat_map(&conjunction(&1, shape)),
      else: [rule]
  end

  defp reads?(body, shape) do
    Enum.any?(body, fn
      %IR.Atom{relation: relation} -> shape.(relation) != nil
      %IR.Or{alternatives: alternatives} -> Enum.any?(alternatives, &reads?(&1, shape))
      _other -> false
    end)
  end

  # A rule of one head and one conjunction.
  defp conjunction(%IR.Rule{heads: [head], body: body} = rule, shape) do
    head_shape = shape.(head.relation)
    head_args = positional!(head.relation, head.args)
    counts = Enum.frequencies(Pass.variables(rule))

    read =
      Enum.map(body, fn
        %IR.Atom{relation: relation, args: args} = atom ->
          case shape.(relation) do
            nil ->
              {atom, :plain}

            atom_shape ->
              args = positional!(relation, args)
              witnesses = at(args, atom_shape.witnesses)

              cond do
                Enum.all?(witnesses, &match?(%IR.Wildcard{}, &1)) ->
                  {%{atom | args: args}, {:value, atom_shape}}

                head_shape != nil and
                    carried?(witnesses, at(head_args, head_shape.witnesses), counts) ->
                  {%{atom | args: args}, {:carried, atom_shape}}

                true ->
                  {atom, :plain}
              end
          end

        literal ->
          {literal, :plain}
      end)

    valued =
      Enum.map(read, fn
        {atom, :plain} -> atom
        {atom, {_how, atom_shape}} -> value_atom(atom, atom_shape)
      end)

    case head_shape do
      nil ->
        [%{rule | body: valued}]

      head_shape ->
        [
          value_rule(rule, head, head_args, head_shape, valued),
          found_rule(rule, head, head_args, head_shape, read)
        ]
    end
  end

  # An atom's witnesses are carried when each is a variable the rule
  # names twice: there, and as the same witness of the head.
  defp carried?(witnesses, head_witnesses, counts) do
    length(witnesses) == length(head_witnesses) and
      witnesses == Enum.uniq(witnesses) and
      Enum.all?(Enum.zip(witnesses, head_witnesses), fn
        {%IR.Var{name: name} = var, var} -> counts[name] == 2
        _other -> false
      end)
  end

  defp value_atom(%IR.Atom{relation: relation, args: args}, shape),
    do: %IR.Atom{relation: value(relation), args: without(args, shape.witnesses)}

  # The head's value, from the rule's body read without witnesses. A
  # witness that is computed must still have a value for the rule to
  # derive anything, so each is held to one here: an expression equals
  # itself where it has a value, and holds nowhere else. (A variable
  # bound to it would say the same, and be a variable nothing reads.)
  defp value_rule(rule, head, head_args, shape, valued) do
    witnesses = at(head_args, shape.witnesses)

    bound =
      for %struct{} = computed <- witnesses,
          struct not in [IR.Var, IR.Int, IR.Str, IR.Bool],
          do: %IR.Compare{op: :eq, left: computed, right: computed}

    unnamed(
      %{
        rule
        | heads: [
            %IR.Atom{relation: value(head.relation), args: without(head_args, shape.witnesses)}
          ],
          body: valued ++ bound
      },
      for(%IR.Var{name: name} <- witnesses, do: name)
    )
  end

  # A witness the head named and the value's head does not may be left
  # named once, in the atom that gave it. Nothing reads it there, so it
  # is `_`: a rule module warns of a variable used once, and the lowered
  # program is written as rule modules too.
  defp unnamed(%IR.Rule{body: body} = rule, names) do
    counts = Enum.frequencies(Pass.variables(rule))
    once = for name <- names, counts[name] == 1, do: name

    blank = fn
      %IR.Var{name: name} = var -> if name in once, do: %IR.Wildcard{}, else: var
      other -> other
    end

    body =
      Enum.map(body, fn
        %IR.Atom{args: args} = atom when is_list(args) -> %{atom | args: Enum.map(args, blank)}
        literal -> literal
      end)

    %{rule | body: body}
  end

  # The head's witnesses, from the same body, for the rows of it that
  # give the head's key its final value.
  defp found_rule(rule, head, head_args, shape, read) do
    {body, taken} =
      Enum.flat_map_reduce(read, [], fn
        {atom, :plain}, taken ->
          {[atom], taken}

        {atom, {:value, atom_shape}}, taken ->
          {[value_atom(atom, atom_shape)], taken}

        {%IR.Atom{relation: relation, args: args}, {:carried, atom_shape}}, taken ->
          # The value and the witnesses are two relations' rows of one
          # key, so the key is named in full.
          {args, taken} =
            args
            |> Enum.with_index()
            |> Enum.map_reduce(taken, fn
              {%IR.Wildcard{}, at}, taken ->
                if at in atom_shape.keys do
                  name = Pass.fresh("key", rule, taken)
                  {%IR.Var{name: name}, [name | taken]}
                else
                  {%IR.Wildcard{}, taken}
                end

              {arg, _at}, taken ->
                {arg, taken}
            end)

          atoms = [
            %IR.Atom{relation: value(relation), args: without(args, atom_shape.witnesses)},
            %IR.Atom{
              relation: found(relation),
              args: at(args, atom_shape.keys) ++ at(args, atom_shape.witnesses)
            }
          ]

          {atoms, taken}
      end)

    {final, bound, _taken} = bind(without(head_args, shape.witnesses), "value", rule, taken)

    %{
      rule
      | heads: [
          %IR.Atom{
            relation: found(head.relation),
            args: at(head_args, shape.keys) ++ at(head_args, shape.witnesses)
          }
        ],
        body: body ++ bound ++ [%IR.Atom{relation: value(head.relation), args: final}]
    }
  end

  # Values as an atom's arguments: a variable or a constant as it is,
  # and anything computed as a new variable an equality binds.
  defp bind(values, stem, rule, taken) do
    {args, {bound, taken}} =
      Enum.map_reduce(values, {[], taken}, fn
        %struct{} = simple, acc when struct in [IR.Var, IR.Int, IR.Str, IR.Bool] ->
          {simple, acc}

        computed, {bound, taken} ->
          name = Pass.fresh(stem, rule, taken)
          var = %IR.Var{name: name}
          {var, {[%IR.Compare{op: :eq, left: var, right: computed} | bound], [name | taken]}}
      end)

    {args, Enum.reverse(bound), taken}
  end
end
