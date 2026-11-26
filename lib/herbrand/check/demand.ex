defmodule Herbrand.Check.Demand do
  @moduledoc false

  # What a relation's `demand:` asks of the program around it.
  #
  # A demanded relation's rules are read with the demand relation's atom
  # in their bodies (`Herbrand.Pass.Demand`), and the checker reads them
  # so: types, safety and stratification are the guarded rule's. Here is
  # what is said of the declaration and of the rules before that:
  #
  #   * `H1001` — the demand relation is not one of the scope the
  #     relation is declared in;
  #   * `H1002` — the key is not the demand relation's: a key column the
  #     relation does not have, more or fewer of them than the demand
  #     relation has columns, or a column whose values are of another
  #     kind than the demand relation's (two nominal types of one kind
  #     are the guarded rule's to refuse, as in any rule);
  #   * `H1005` — a relation that cannot be demanded, or cannot be a
  #     demand relation: an input, whose rows no guard holds back; a key
  #     column that is a lattice's or a witness; a demand relation with
  #     such a column or with a preference; a relation that demands
  #     itself; and a demanded member that an instance gives a relation;
  #   * `H1007` — a rule that cannot be read with its guard: one of
  #     several heads that take different guards, and a component's
  #     rule of a demanded relation the component does not declare;
  #   * `H1009`, a warning — a rule that writes its relation's guard
  #     itself, beside other literals: the demand relation's atom over
  #     the head's own key values, a term the head takes apart among
  #     them. A rule whose whole body is the guard is how a rule with
  #     variables says "every key asked for", since a rule has a body,
  #     and is no fault.
  #
  # A fact of a demanded relation is no fault: it is the rule whose body
  # is the guard, and holds where its key is asked for. An inline demand
  # relation is none either: the guard is written into the rule, and the
  # inline relation's rules into the guard's place.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Program

  @typedoc "A fault, with how grave it is and the statement it is in."
  @type found :: {:error | :warning, map(), Program.origin()}

  @typedoc """
  What the check answers: the faults; the keys of the relations whose
  declarations are at fault in a way that leaves their rules unread;
  and, for each rule read with a guard, where in its body the guard
  starts and a note that says so.
  """
  @type t :: %{
          faults: [found()],
          broken: [String.t()],
          guards: %{Program.origin() => %{from: non_neg_integer(), note: String.t()}}
        }

  @doc """
  The faults of a flat program's demands. `relations` holds each
  relation by its key with its resolved columns, as `Herbrand.Check`
  keeps them, and `inputs` the keys of the relations given from
  outside.
  """
  @spec check(Program.read(), %{String.t() => map()}, %{String.t() => term()}) :: t()
  def check(flat, relations, inputs) do
    declared =
      for %{demand: %{}} = relation <- flat.relations,
          entry = relations[relation.key],
          # A relation declared twice is read as its first declaration.
          entry != nil and entry.origin == origin(relation),
          do: {relation, entry}

    verdicts =
      for {relation, entry} <- declared do
        {relation, entry, declaration(relation, entry, relations, inputs)}
      end

    # A relation whose guard the rules were read with.
    sound =
      for {relation, entry, {verdict, _faults}} <- verdicts,
          verdict != :unread,
          into: %{},
          do: {relation.key, {relation, entry}}

    unguarded = Map.new(flat.unguarded, fn {_rule, origin} -> {origin, true} end)

    guards =
      for {%IR.Rule{heads: [head | _], body: body}, origin} <- flat.rules,
          not is_map_key(unguarded, origin),
          {relation, entry} <- List.wrap(sound[key(head.relation)]),
          from = guard_at(head, body, relation, entry),
          from != nil,
          into: %{} do
        {origin, %{from: from, note: note(relation, Enum.at(body, from))}}
      end

    %{
      faults:
        for({relation, _entry, {_verdict, faults}} <- verdicts, fault <- faults) do
          {:error, fault, origin(relation)}
        end ++
          unguarded(flat, sound) ++
          by_hand(flat.rules, guards, sound) ++
          unasked(flat, sound, inputs) ++
          negated(flat, sound),
      broken:
        for({relation, _entry, {verdict, _faults}} <- verdicts, verdict != :ok, do: relation.key),
      guards: guards
    }
  end

  defp origin(%{id: id, via: via}), do: %{id: id, via: via}

  # ---------------------------------------------------------------------------
  # A demanded relation negated or counted where the rule does not ask
  # ---------------------------------------------------------------------------

  # A demanded relation holds no row at a key nothing asked for, so a
  # negation of it holds there and a count of it is 0. A rule that
  # negates or counts one at a key it brings therefore says, in its own
  # body, that the key is asked for: beside the atom stands a positive
  # atom of the relation of the keys asked, at the same key; or of the
  # demanded relation itself, which holds a row only where its key is
  # asked; or an atom that some rule asks by, alone and at the same key
  # (`r_asked(k) :- seen(k)` beside a reader's `seen(k)`). Anything else
  # is warned of: the keys may all be asked by rules this reading does
  # not follow, and the rule then means what it reads as.
  #
  # A count that ranges over the key is not warned of. Where a key's
  # variable stands nowhere in the rule outside the count (or the key is
  # `_`), the rule brings no key to the count: it counts the rows the
  # relation holds, which are those asked for, and there is no key at
  # which it reads "none" for "nothing asked".
  defp negated(%{rules: rules} = flat, sound) do
    asked_keys =
      Map.new(sound, fn {_key, {relation, _entry}} -> {key(relation.demand.relation), true} end)

    # The rules that ask by one positive atom: the atom, and where in it
    # each key of the head stands.
    asking =
      for {%IR.Rule{heads: [%IR.Atom{relation: asked, args: head}], body: [%IR.Atom{} = by]},
           _origin} <-
            rules,
          is_map_key(asked_keys, key(asked)),
          places = places(head, by.args),
          places != nil,
          by = %{by | args: IR.values(by.args)},
          reduce: %{} do
        acc -> Map.update(acc, asked, [{by, places}], &[{by, places} | &1])
      end

    asking = shared(asking, flat, asked_keys)

    for {%IR.Rule{heads: heads, body: body}, origin} <- rules,
        brought = MapSet.new(IR.outer_variables(heads) ++ IR.outer_variables(body)),
        {path, %IR.Atom{relation: name, args: args}, how, positives} <- tests(body, [], []),
        {relation, entry} <- List.wrap(sound[key(name)]),
        length(args) == length(entry.columns),
        keys = keys(args, relation, entry),
        how == :negated or brought?(keys, brought),
        not asked?(keys, relation, positives, asking, sound) do
      local = last(relation.name)
      spelled = last(relation.demand.spelled)
      asked = "#{spelled}(#{Enum.map_join(keys, ", ", &(Types.spelled(&1) || "_"))})"

      fault =
        %{
          code: :demand_negated,
          at: {path, local},
          notes: [
            "`#{local}` is declared `demand: #{said(relation.demand.columns)}`, and holds rows " <>
              "only for the keys `#{spelled}` holds"
          ]
        }
        |> Map.merge(said(how, local, asked))

      {:warning, fault, origin}
    end
  end

  # What the warning says of a negation and of a count. Each help names
  # the literal that says the key is asked for, and where it goes. For a
  # count that is inside the count, where it changes no answer: the
  # relation holds rows only at keys asked for, so the count is of the
  # same rows. Beside the count the literal would hold the rule itself
  # to the keys asked for, which is another rule, and is said as such.
  defp said(:negated, local, asked) do
    %{
      message: "`#{local}` is negated at a key this rule does not say is asked for",
      label: "at a key nothing asked for this holds: `#{local}` has no row there",
      help: "say the key is asked for: write `#{asked}` beside the negation"
    }
  end

  defp said(:counted, local, asked) do
    %{
      message: "`#{local}` is counted at a key this rule does not say is asked for",
      label: "at a key nothing asked for this counts none: `#{local}` has no row there",
      help:
        "if counting none there is meant, say so inside the count, which counts the same " <>
          "rows: `count(#{local}(...) and #{asked})`; to leave such keys out of the rule, " <>
          "write `#{asked}` beside the count instead"
    }
  end

  # Whether a count is at a key the rule brings to it: no key is `_`,
  # and every key that is a variable stands somewhere in the rule
  # outside an aggregate.
  defp brought?(keys, brought) do
    Enum.all?(keys, fn
      %IR.Wildcard{} -> false
      %IR.Var{name: name} -> MapSet.member?(brought, name)
      _constant -> true
    end)
  end

  # One relation's keys are often another's: `b_asked(k) :- a_asked(k)`
  # and no other way to ask for `b`. The two then hold the same keys,
  # and what asks for either asks for both.
  defp shared(asking, flat, asked_keys) do
    ways =
      for({%IR.Rule{heads: heads}, _origin} <- flat.rules, head <- heads, do: key(head.relation)) ++
        for({%IR.Fact{relation: name}, _origin} <- flat.facts, do: key(name)) ++
        for(binding <- flat.bindings, do: key(binding.bound))

    ways = Enum.frequencies(ways)

    for {asked, [{%IR.Atom{relation: by, args: pattern}, places}]} <- asking,
        ways[key(asked)] == 1,
        is_map_key(asked_keys, key(by)),
        places == Enum.to_list(0..(length(pattern) - 1)//1),
        reduce: asking do
      acc ->
        back = {%IR.Atom{relation: asked, args: pattern}, places}
        Map.update(acc, by, [back], &[back | &1])
    end
  end

  # Every atom a body negates or counts, with its path, how it is read,
  # and the positive atoms that hold wherever it is read.
  defp tests(body, path, outer) do
    positives = for(%IR.Atom{} = atom <- body, do: atom) ++ outer

    body
    |> Enum.with_index()
    |> Enum.flat_map(fn {literal, index} ->
      at = path ++ [{:body, index}]

      own =
        case literal do
          %IR.Not{literal: %IR.Atom{} = atom} ->
            [{at, atom, :negated, positives}]

          %IR.Or{alternatives: alternatives} ->
            alternatives
            |> Enum.with_index()
            |> Enum.flat_map(fn {inner, alt} -> tests(inner, at ++ [{:alt, alt}], positives) end)

          _other ->
            []
        end

      # What is counted is counted for one binding of the rule's
      # variables: the atoms beside the count hold there, as the others
      # inside it do.
      counted =
        for %IR.Aggregate{body: inner} <- aggregates(literal),
            inside = for(%IR.Atom{} = atom <- inner, do: atom),
            atom <- inside,
            do: {at, atom, :counted, (inside -- [atom]) ++ positives}

      own ++ counted
    end)
  end

  defp aggregates(%IR.Atom{args: args}), do: args |> IR.values() |> Enum.flat_map(&aggregates/1)
  defp aggregates(%IR.Not{literal: literal}), do: aggregates(literal)
  defp aggregates(%IR.Or{}), do: []
  defp aggregates(%IR.Aggregate{} = aggregate), do: [aggregate]
  defp aggregates(%{left: left, right: right}), do: aggregates(left) ++ aggregates(right)
  defp aggregates(%_struct{} = value), do: value |> IR.parts() |> Enum.flat_map(&aggregates/1)
  defp aggregates(_other), do: []

  # An atom's arguments in its relation's key columns, in the key's order.
  defp keys(args, relation, entry) do
    by_name = entry.columns |> Enum.map(& &1.name) |> Enum.zip(args) |> Map.new()
    Enum.map(relation.demand.columns, &Map.fetch!(by_name, &1))
  end

  defp asked?(keys, relation, positives, asking, sound) do
    asked = key(relation.demand.relation)

    not Enum.any?(keys, &is_struct(&1, IR.Wildcard)) and
      positives
      |> Enum.map(&%{&1 | args: IR.values(&1.args)})
      |> known(sound)
      |> follow(asking, 3)
      |> Enum.any?(fn %IR.Atom{relation: name, args: args} ->
        key(name) == asked and args == keys
      end)
  end

  # A positive atom of a demanded relation holds a row only where its
  # key is asked: it says the atom of the keys asked, at its own key.
  defp known(positives, sound) do
    positives ++
      for %IR.Atom{relation: name, args: args} <- positives,
          {relation, entry} <- List.wrap(sound[key(name)]),
          length(args) == length(entry.columns),
          do: %IR.Atom{relation: relation.demand.relation, args: keys(args, relation, entry)}
  end

  # What the atoms ask by the rules that ask by one atom, followed a few
  # steps: one relation's keys are often asked by another's.
  defp follow(atoms, _asking, 0), do: atoms

  defp follow(atoms, asking, steps) do
    more =
      for {asked, rules} <- asking,
          {%IR.Atom{relation: by, args: pattern}, places} <- rules,
          %IR.Atom{relation: name, args: args} <- atoms,
          key(by) == key(name) and length(pattern) == length(args),
          pattern
          |> Enum.zip(args)
          |> Enum.all?(fn
            {%IR.Var{}, _any} -> true
            {%IR.Wildcard{}, _any} -> true
            {constant, arg} -> constant == arg
          end),
          atom = %IR.Atom{relation: asked, args: Enum.map(places, &Enum.at(args, &1))},
          atom not in atoms,
          uniq: true,
          do: atom

    if more == [], do: atoms, else: follow(atoms ++ more, asking, steps - 1)
  end

  # Where in an asking rule's one atom each key of its head stands: the
  # place of each head variable among the atom's arguments, each
  # variable once there, or `nil` for a rule that asks any other way.
  defp places(head, by) do
    by = IR.values(by)
    variables = for %IR.Var{name: name} <- by, do: name

    places =
      Enum.map(head, fn
        %IR.Var{name: name} -> Enum.find_index(by, &match?(%IR.Var{name: ^name}, &1))
        _computed -> nil
      end)

    if Enum.all?(places) and variables == Enum.uniq(variables), do: places
  end

  # ---------------------------------------------------------------------------
  # A demanded relation nothing asks for
  # ---------------------------------------------------------------------------

  # A demanded relation that some rule reads holds rows only for the
  # keys asked for. Where no rule, no fact and no binding derives the
  # relation of those keys, and it is no input, nothing asks: the
  # relation is empty in every solve, and a negation of it holds
  # everywhere. That is what the rules that asked look like once they
  # are left out, so it is an error and not an empty relation.
  defp unasked(flat, sound, inputs) do
    derived =
      for({%IR.Rule{heads: heads}, _origin} <- flat.rules, head <- heads, do: key(head.relation)) ++
        for({%IR.Fact{relation: name}, _origin} <- flat.facts, do: key(name)) ++
        for(binding <- flat.bindings, do: key(binding.bound))

    derived = MapSet.new(derived)

    read =
      for {%IR.Rule{body: body}, _origin} <- flat.rules,
          {_how, name} <- IR.body_references(body),
          into: MapSet.new(),
          do: key(name)

    for {key, {relation, _entry}} <- Enum.sort(sound),
        MapSet.member?(read, key),
        asked = key(relation.demand.relation),
        not MapSet.member?(derived, asked),
        not is_map_key(inputs, asked) do
      name = last(relation.name)
      spelled = relation.demand.spelled

      fault = %{
        code: :demand_unasked,
        message: "`#{name}` is demanded, and nothing asks for it",
        at: {[], name},
        label: "no rule, fact or binding derives `#{last(spelled)}`",
        notes: [
          "a demanded relation holds rows only for the keys asked for: with none asked, " <>
            "`#{name}` is empty in every solve, and `not #{name}(...)` holds everywhere"
        ],
        help:
          "ask for the keys that are read: `rule #{last(spelled)}(#{Enum.join(relation.demand.columns, ", ")}), do: ...`"
      }

      {:error, fault, origin(relation)}
    end
  end

  # ---------------------------------------------------------------------------
  # The declaration
  # ---------------------------------------------------------------------------

  # `:unread` for a declaration the rules were not read with, `:mistyped`
  # for one whose guard is of the wrong types, `:ok` for any other, with
  # the declaration's faults.
  defp declaration(relation, entry, relations, inputs) do
    %{relation: demand, spelled: spelled, columns: columns} = relation.demand
    held = relations[key(demand)]
    names = Enum.map(entry.columns, & &1.name)
    said = said(columns)

    cond do
      # A dotted name is another scope's, unless it is this relation's
      # own scope written out: a module's private relation and the
      # relation of its keys are both named with the module.
      String.contains?(spelled, ".") and scope(spelled) != scope(relation.name) ->
        fault = %{
          code: :demand_relation,
          message: "`#{relation.name}` demands `#{spelled}`, a relation of another scope",
          at: {[], last(spelled)},
          notes: [same_scope()],
          help:
            "declare a relation beside `#{last(relation.name)}`, and derive it from " <>
              "`#{spelled}` by a rule"
        }

        {:unread, [fault]}

      held == nil ->
        prefix = String.replace_suffix(relation.key, key(last(relation.name)), "")

        beside =
          for {key, %{name: name}} <- relations,
              String.starts_with?(key, prefix),
              local = String.slice(name, String.length(prefix)..-1//1),
              not String.contains?(local, "."),
              do: local

        fault = %{
          code: :unknown_relation,
          message: "no relation is named `#{spelled}`",
          at: {[], spelled},
          label: "`#{last(relation.name)}` is declared `demand: #{said}`",
          notes: [same_scope()],
          help: Types.nearest(spelled, beside)
        }

        {:unread, [fault]}

      key(demand) == relation.key ->
        fault = %{
          code: :demand_relation,
          message: "`#{last(relation.name)}` demands itself",
          at: {[], spelled},
          notes: [
            "every rule of a demanded relation is read with its demand relation's atom in " <>
              "its body: a relation that demands itself holds no row"
          ]
        }

        {:unread, [fault]}

      (missing = Enum.find(columns, &(&1 not in names))) != nil ->
        fault = %{
          code: :demand_relation,
          message: "`#{last(relation.name)}` has no column `#{missing}`",
          at: {[], missing},
          label: "`#{last(relation.name)}` is declared `demand: #{said}`",
          notes: ["a demand names the columns of its relation that are the key asked for"],
          help: Types.nearest(missing, names)
        }

        {:unread, [fault]}

      length(columns) != length(held.columns) ->
        fault = %{
          code: :demand_relation,
          message:
            "`demand: #{said}` names #{count(length(columns), "key column")}, and " <>
              "`#{spelled}` has #{count(length(held.columns), "column")}",
          at: {[], spelled},
          notes: [
            "a demand gives its relation's key columns in the order of the demand " <>
              "relation's columns, one for each"
          ]
        }

        {:unread, [fault]}

      true ->
        mistyped = mistyped(relation, entry, held, said)

        plain =
          plain(relation, entry, held, inputs)
          |> Enum.map(&Map.put(&1, :at, {[], last(relation.name)}))

        {if(mistyped == [], do: :ok, else: :mistyped), mistyped ++ plain}
    end
  end

  defp same_scope do
    "a demand relation is declared in the scope its relation is declared in: both at the " <>
      "top level, or both in one component, where an instance may give it a relation"
  end

  defp mistyped(relation, entry, held, said) do
    %{spelled: spelled, columns: columns} = relation.demand
    by_name = Map.new(entry.columns, &{&1.name, &1})

    for {column, asked} <- Enum.zip(columns, held.columns),
        own = Map.fetch!(by_name, column),
        own.data != asked.data do
      %{
        code: :demand_relation,
        message:
          "the key column `#{column}` of `#{last(relation.name)}` is #{type(own.tid)}, and " <>
            "`#{spelled}` holds #{type(asked.tid)} in `#{asked.name}`",
        at: {[], column},
        label: "`#{last(relation.name)}` is declared `demand: #{said}`",
        notes: [
          "the guard `#{spelled}(...)` is read over the head's values in the key columns, " <>
            "so each is of the type of the demand relation's column"
        ]
      }
    end
  end

  defp type(tid), do: "`#{Types.name(tid)}`"

  # What can be neither side of a demand.
  defp plain(relation, entry, held, inputs) do
    %{spelled: spelled, columns: columns} = relation.demand
    name = last(relation.name)

    input =
      if is_map_key(inputs, relation.key) do
        [
          %{
            code: :demanded_input,
            message: "the input relation `#{name}` is demanded",
            notes: [
              "a demand guards the rules that derive a relation; an input's rows are given " <>
                "whole, asked for or not"
            ],
            help: "demand a relation the program derives from `#{name}`"
          }
        ]
      else
        []
      end

    keyed =
      for %{name: column} = held_column <- entry.columns,
          column in columns,
          held_column.lattice != nil or held_column.witness do
        %{
          code: :demand_key,
          message: "the key column `#{column}` of `#{name}` is a lattice's or a witness",
          notes: ["a key is asked for as it is, and a lattice value changes as a solve goes"]
        }
      end

    why =
      cond do
        Enum.any?(held.columns, &(&1.lattice != nil or &1.witness)) ->
          "has a lattice or witness column"

        held.prefer != nil ->
          "has a preference"

        true ->
          nil
      end

    demand =
      if why do
        [
          %{
            code: :demand_relation,
            message: "the demand relation `#{spelled}` #{why}",
            notes: ["a demand relation holds the keys asked for, and is a relation of rows"]
          }
        ]
      else
        []
      end

    input ++ keyed ++ demand
  end

  # ---------------------------------------------------------------------------
  # Rules that take no guard
  # ---------------------------------------------------------------------------

  defp unguarded(flat, sound) do
    bindings = Map.new(flat.bindings, &{%{id: &1.id, via: &1.via}, &1})

    for {%IR.Rule{heads: heads}, origin} <- flat.unguarded,
        {%IR.Atom{relation: name, args: args}, index} <- Enum.with_index(heads),
        {relation, entry} <- List.wrap(sound[key(name)]),
        # A head of the wrong width is said so, and takes no guard.
        length(args) == length(entry.columns) do
      %{spelled: spelled, columns: columns} = relation.demand
      said = "demand: " <> said(columns)

      fault =
        case bindings do
          %{^origin => binding} ->
            %{
              code: :demanded_member_bound,
              message:
                "the instance `#{binding.instance}` gives the demanded relation " <>
                  "`#{binding.member}` a relation",
              at: {[], binding.member},
              notes: [
                "`#{binding.member}` is declared `#{said}`: a binding gives a member " <>
                  "every row of a relation, asked for or not"
              ],
              help:
                "write the rule `rule #{binding.instance}.#{binding.member}(...), do: " <>
                  "#{binding.relation}(...)`, which is read with the guard"
            }

          _several_heads ->
            %{
              code: :demand_heads,
              message: "a rule of several heads derives the demanded relation `#{name}`",
              at: {[{:head, index}], last(name)},
              notes: [
                "`#{last(name)}` is declared `#{said}`: each rule of it is read with " <>
                  "`#{spelled}(...)` over its head's key, which the rule's other heads do " <>
                  "not share"
              ],
              help: "write the rule once for each head"
            }
        end

      {:error, fault, origin}
    end
    |> Enum.uniq()
  end

  # ---------------------------------------------------------------------------
  # Rules read with a guard
  # ---------------------------------------------------------------------------

  # Where the guard a rule was read with starts in its body: after
  # everything the rule's author wrote.
  defp guard_at(%IR.Atom{args: args}, body, relation, entry)
       when length(args) == length(entry.columns) do
    at =
      entry.columns
      |> Enum.with_index()
      |> Map.new(fn {column, index} -> {column.name, index} end)

    computed =
      Enum.count(relation.demand.columns, fn column ->
        %struct{} = Enum.at(args, Map.fetch!(at, column))
        struct not in [IR.Var, IR.Int, IR.Str, IR.Float, IR.Bool]
      end)

    from = length(body) - 1 - computed

    case Enum.at(body, max(from, 0)) do
      %IR.Atom{relation: name} when from >= 0 ->
        if key(name) == key(relation.demand.relation), do: from

      _other ->
        nil
    end
  end

  defp guard_at(_head, _body, _relation, _entry), do: nil

  defp note(relation, %IR.Atom{args: args}) do
    %{spelled: spelled, columns: columns} = relation.demand
    values = Enum.map_join(args, ", ", &(Types.spelled(&1) || "..."))

    "`#{last(relation.name)}` is declared `demand: #{said(columns)}`, " <>
      "so this rule is read with `#{spelled}(#{values})` in its body"
  end

  # A rule that writes the atom its relation's guard already is.
  defp by_hand(rules, guards, sound) do
    for {%IR.Rule{heads: [head | _], body: body}, origin} <- rules,
        %{from: from} <- List.wrap(guards[origin]),
        # A rule has a body: one that is the guard alone is written so.
        from > 1,
        {relation, _entry} = Map.fetch!(sound, key(head.relation)),
        %IR.Atom{relation: guard, args: asked} = Enum.at(body, from),
        asked = spelled_out(asked, Enum.drop(body, from + 1)),
        {%IR.Atom{relation: name, args: ^asked}, index} <-
          body |> Enum.take(from) |> Enum.with_index(),
        key(name) == key(guard) do
      %{columns: columns} = relation.demand

      fault = %{
        code: :guard_written,
        message: "this rule writes the guard of `#{last(relation.name)}` itself",
        at: {[{:body, index}], last(name)},
        notes: [
          "`#{last(relation.name)}` is declared `demand: #{said(columns)}`, " <>
            "so every rule of it is read with this literal already"
        ],
        help: "drop the literal"
      }

      {:warning, fault, origin}
    end
  end

  # The guard's arguments as an author would write them: a key the head
  # computes or takes apart is held in a variable of the guard's own,
  # by an equality after its atom, and is that value here. So a rule
  # that writes `asked([x | rest])` beside the head `r([x | rest], ...)`
  # writes the guard, as one that writes `asked(x)` beside `r(x, ...)`
  # does.
  defp spelled_out(asked, equalities) do
    values =
      for %IR.Compare{op: :eq, left: %IR.Var{name: name}, right: value} <- equalities,
          into: %{},
          do: {name, value}

    Enum.map(asked, fn
      %IR.Var{name: name} = var -> Map.get(values, name, var)
      other -> other
    end)
  end

  # A demand as it is written: the columns asked by.
  defp said(columns), do: "[" <> Enum.map_join(columns, ", ", &":#{&1}") <> "]"

  defp count(1, what), do: "1 #{what}"
  defp count(n, what), do: "#{n} #{what}s"

  defp last(name), do: name |> String.split(".") |> List.last()

  # What a dotted name is named with: all of it but its last part.
  defp scope(name), do: name |> String.split(".") |> Enum.drop(-1)

  # The relation of the keys asked of a relation that is not demanded:
  # what is left where a `demand:` was dropped, or was never written.
  @doc false
  @spec undemanded(String.t(), [String.t()]) :: String.t() | nil
  def undemanded(name, declared) do
    with [_ | _] = demanded <- for(of <- declared, Herbrand.Rules.asked(of) == name, do: of) do
      "`#{hd(demanded)}` is not demanded: declare it `relation #{hd(demanded)}(...), demand: " <>
        "[:column, ...]`, which declares `#{name}`, or drop what asks"
    else
      [] -> nil
    end
  end
end
