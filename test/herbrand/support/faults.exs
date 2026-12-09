# A mutation check on the properties themselves, by hand-made faults.
#
#     elixir test/herbrand/support/faults.exs            # every fault
#     elixir test/herbrand/support/faults.exs NAME ...   # the faults named
#     elixir test/herbrand/support/faults.exs --all ...   # run the examples too
#     elixir test/herbrand/support/faults.exs --list
#
# Each fault below is one edit of the library's source that makes it
# wrong in a way a reader could have written. The script makes the edit,
# runs the properties (`mix test --only property`), puts the source back,
# and says which properties failed. A fault no property fails on is a
# claim the properties do not hold, and the script exits 1 for it. With
# `--all` the whole suite is run and the example tests that failed are
# listed beside the properties: what an example holds and no property
# does is a property to write, or an example to keep.
#
# It edits `lib/`, so it runs in a scratch export of the package
# (`export.sh`) and nowhere else: it refuses a tree that holds a host's
# code, and it is no part of the suite. A property is run at its default
# number of runs unless `HERBRAND_PROPERTY_RUNS` says otherwise. A
# generated program meets a fault or does not, so a fault is run at one
# seed after another (`HERBRAND_FAULT_SEEDS`, "1 2 3" unless given) until
# a property fails, and the report says at which: a fault caught only at
# a later seed is one the generators seldom reach.

defmodule Herbrand.Faults do
  @moduledoc false

  @doc """
  The faults: a name, what the fault is, the file, the text taken out
  and the text put in its place. The text taken out is in the file
  exactly once.
  """
  def faults do
    [
      %{
        name: "inline-call-unrenamed",
        what:
          "the inline pass leaves a rule's variables as they are inside a function's " <>
            "arguments (a rule that leaves a column to its reader, `y = range(0, x)`)",
        file: "lib/herbrand/pass/inline.ex",
        old: "  defp replace(value, renamed), do: IR.map_parts(value, &replace(&1, renamed))",
        new:
          "  defp replace(%IR.Call{} = call, _renamed), do: call\n" <>
            "  defp replace(value, renamed), do: IR.map_parts(value, &replace(&1, renamed))"
      },
      %{
        name: "inline-unnamed-held",
        what:
          "the reference engine holds a reader's `_` equal to a variable of an inline " <>
            "rule's head that the rule's body does not name, and so asks it for a value " <>
            "(a head that holds the variable in two columns)",
        file: "lib/herbrand/reference/inline.ex",
        old: "  defp unread?(%IR.Wildcard{}, value), do: given?(value, IR.variables(value))\n",
        new: ""
      },
      %{
        name: "inline-total-unread",
        what:
          "the reference engine holds a reader's `_` to a value of an inline rule's " <>
            "head that always has one (a cast of a variable), and so asks the variable " <>
            "for a value",
        file: "lib/herbrand/reference/inline.ex",
        old: "  defp unread?(%IR.Wildcard{}, value), do: given?(value, IR.variables(value))\n",
        new: "  defp unread?(%IR.Wildcard{}, %IR.Var{}), do: true\n"
      },
      %{
        name: "inline-lone-held",
        what:
          "the reference engine holds a reader's variable equal to a variable of an " <>
            "inline rule's head that nothing else in the rule names, and so asks two " <>
            "variables nothing binds for a value",
        file: "lib/herbrand/reference/inline.ex",
        old: "        not (is_struct(value, IR.Var) and named[value.name] == 1),\n",
        new: ""
      },
      %{
        name: "inline-blank-first-given",
        what:
          "the inline pass gives a variable an inline rule's head holds twice a variable " <>
            "of its own where the reader's `_` comes first, and holds the other column's " <>
            "argument equal to it: a reader's variable there has no value",
        file: "lib/herbrand/pass/inline.ex",
        old: "      |> Enum.sort_by(&match?({%IR.Wildcard{}, %IR.Var{}}, &1))\n",
        new: ""
      },
      %{
        name: "closed-type-open",
        what:
          "a closed type is no seal: a cast of a value and a computed string make a " <>
            "value of it that is no member",
        file: "lib/herbrand/check/types.ex",
        old: "    Map.merge(closed, Map.get(env, :sealed, %{}))",
        new: "    Map.merge(Map.take(closed, []), Map.get(env, :sealed, %{}))"
      },
      %{
        name: "closed-given-unheld",
        what:
          "the rows an input is given are not held to a closed type's members: a " <>
            "string that is none is a row, and a value of the type",
        file: "lib/herbrand/values/rows.ex",
        old: "      members == nil ->\n        nil\n",
        new: "      members == nil or is_binary(text) ->\n        nil\n"
      },
      %{
        name: "integers-meet-at-the-narrower",
        what:
          "two integer types meet at the narrower one, which does not hold the other's " <>
            "values",
        file: "lib/herbrand/check/types.ex",
        old:
          "    low = min(first.first, second.first)\n    high = max(first.last, second.last)\n",
        new: "    low = max(first.first, second.first)\n    high = min(first.last, second.last)\n"
      },
      %{
        name: "integer-into-a-narrower-column",
        what:
          "an integer fills a head's column, and is cast to a type, wherever some type " <>
            "holds both: an `int64` is derived into a `number` column with nothing written",
        file: "lib/herbrand/check/types.ex",
        old:
          "    do: integer?(kind) and integer?(expected) and holding(kind, expected) == expected\n",
        new: "    do: integer?(kind) and integer?(expected) and holding(kind, expected) != nil\n"
      },
      %{
        name: "head-widening-unwritten",
        what:
          "the elaboration leaves an integer in a head's column of a wider type as it is, " <>
            "so a reader of the elaborated program meets two types in one place",
        file: "lib/herbrand/elaborate.ex",
        old: "      Types.holding(held, asked) == asked -> %IR.Cast{expr: value, type: asked}\n",
        new: "      Types.holding(held, asked) == asked -> value\n"
      },
      %{
        name: "arithmetic-at-its-first-operands-type",
        what:
          "arithmetic of two integer types is typed by its first operand, as it was when " <>
            "the two could not meet: `(tiny + wide) * other` is widened as an `int8`",
        file: "lib/herbrand/typing.ex",
        old: "         wide when wide != nil <- Types.holding(one, other) do\n",
        new: "         wide when wide != nil <- one do\n"
      },
      %{
        name: "conversion-out-of-its-type",
        what:
          "a conversion to an integer type has a value where the type does not hold the " <>
            "number: `to_int8(128)` is 128",
        file: "lib/herbrand/reference/value.ex",
        old:
          "  def to_integer(value, type) when is_integer(value),\n" <>
            "    do: if(fits?(value, type), do: value, else: :none)\n",
        new: "  def to_integer(value, _type) when is_integer(value), do: value\n"
      },
      %{
        name: "widening-cast-left-to-the-engine",
        what:
          "lowering leaves a cast that widens an integer as a cast, which an engine of " <>
            "widths reads as a value of the narrower type",
        file: "lib/herbrand/pass/widen.ex",
        old: "      type == asked ->\n        conversion(inner, asked)\n",
        new: "      type == asked ->\n        %{cast | expr: inner}\n"
      },
      %{
        name: "mixed-float-help-of-one-side",
        what:
          "an integer beside an `f32` is said to be converted alone, which leaves an " <>
            "`f64` beside the `f32`: the help's rule does not check",
        file: "lib/herbrand/check/types.ex",
        old: "      {nil, %{kind: :f64} = float, [integer]} ->\n",
        new: "      {nil, %{} = float, [integer]} ->\n"
      },
      %{
        name: "float-sum-added-in-order",
        what:
          "a sum of floats is its values added one at a time, each addition rounded: " <>
            "it depends on their order, and is not the float nearest their sum",
        file: "lib/herbrand/reference/value.ex",
        old: "      {numerator, denominator} -> nearest(numerator, denominator, type)\n",
        new:
          "      {_numerator, _denominator} ->\n" <>
            "        Enum.reduce(values, 0.0, &float_arith(:add, type, &2, &1))\n"
      },
      %{
        name: "float-power-of-a-negative-base",
        what:
          "a negative float to a power that is no whole number is asked of the " <>
            "platform, which raises: a program that checks is not solved",
        file: "lib/herbrand/reference/value.ex",
        old: "    if a < 0 and not whole?(b) do\n",
        new: "    if a < 0 and not whole?(b) and b > 100.0 do\n"
      },
      %{
        name: "given-width-held-above-only",
        what:
          "a whole number below its column's type is a row: an input's rows are held " <>
            "to the type's greatest value alone",
        file: "lib/herbrand/values/rows.ex",
        old: "      value < low or value > high ->\n",
        new: "      value > high ->\n"
      },
      %{
        name: "given-column-miscounted",
        what:
          "a refused row's column is named by a place that is not its own, counted " <>
            "from nought",
        file: "lib/herbrand/values/rows.ex",
        old: "        [row, columns, 1..width]\n",
        new: "        [row, columns, 0..width]\n"
      },
      %{
        name: "given-rows-read-apart",
        what:
          "the rows on the way to an engine are not read as the reference engine " <>
            "reads them: a value inside a value is refused in other words, where its id " <>
            "is made",
        file: "lib/herbrand/flowlog.ex",
        old: "    case Values.Rows.fault(columns, given) || unexchanged(columns, given) do\n",
        new:
          "    case Values.Rows.fault(%{columns | inputs: %{}}, given) || " <>
            "unexchanged(columns, given) do\n"
      },
      %{
        name: "demand-unasked-accepted",
        what:
          "a demanded relation that is read and that nothing asks for is accepted: it " <>
            "holds no row in any solve",
        file: "lib/herbrand/check/demand.ex",
        old: "          unasked(flat, sound, inputs) ++\n",
        new: ""
      },
      %{
        name: "demand-negated-unwarned",
        what:
          "a rule that negates or counts a demanded relation at a key it does not ask " <>
            "for is not warned of: there it holds because nothing asked",
        file: "lib/herbrand/check/demand.ex",
        old: "          negated(flat, sound),\n",
        new: "          [],\n"
      },
      %{
        name: "demand-count-ranging-warned",
        what:
          "a count that ranges over the key of a demanded relation is warned of, though " <>
            "the rule brings no key to it and the literal that ends the warning " <>
            "restricts nothing",
        file: "lib/herbrand/check/demand.ex",
        old: "        how == :negated or brought?(keys, brought),\n",
        new: ""
      },
      %{
        name: "demand-count-help-beside",
        what:
          "a count of a demanded relation is read with the atoms beside it alone, so " <>
            "the help for a count, the atom of the keys asked for inside it, does not " <>
            "end the warning",
        file: "lib/herbrand/check/demand.ex",
        old: "(inside -- [atom]) ++ positives}",
        new: "positives}"
      },
      %{
        name: "demand-count-beside-unread",
        what:
          "a count of a demanded relation is not read with the atoms beside it, so a " <>
            "rule that asks for the key it counts at is warned of",
        file: "lib/herbrand/check/demand.ex",
        old: "(inside -- [atom]) ++ positives}",
        new: "inside -- [atom]}"
      },
      %{
        name: "inline-negated-test-opposite",
        what: "a negated test `not (a < b)` is written `a > b`, which forgets `a = b`",
        file: "lib/herbrand/pass/inline.ex",
        old: "@opposite %{eq: :ne, ne: :eq, lt: :ge, ge: :lt, gt: :le, le: :gt}",
        new: "@opposite %{eq: :ne, ne: :eq, lt: :gt, ge: :lt, gt: :le, le: :gt}"
      },
      %{
        name: "inline-unread-aggregate",
        what:
          "an aggregated column of an inline relation left unread is taken to have a " <>
            "value, where a `max` over nothing has none",
        file: "lib/herbrand/pass/inline.ex",
        old: "  defp total?(%IR.Aggregate{op: op}), do: op == :count",
        new: "  defp total?(%IR.Aggregate{}), do: true"
      },
      %{
        name: "inline-same-constant-never",
        what:
          "an inline rule whose head holds the constant its reader asks for is taken " <>
            "for one that holds another",
        file: "lib/herbrand/pass/inline.ex",
        old: "    do: if(a == b, do: :same, else: :differ)",
        new: "    do: if(a != b, do: :same, else: :differ)"
      },
      %{
        name: "inline-blanks-named-twice",
        what: "the inline pass writes `_` for a variable its rule names twice",
        file: "lib/herbrand/pass/inline.ex",
        old: "if counts[name] == 1, do: %IR.Wildcard{}, else: var",
        new: "if counts[name] <= 2, do: %IR.Wildcard{}, else: var"
      },
      %{
        name: "range-includes-its-high-end",
        what: "a range found by doubling holds the number it runs toward",
        file: "lib/herbrand/pass/range.ex",
        old: "          is.(:lt, op.(:add, number, p), u)",
        new: "          is.(:le, op.(:add, number, p), u)"
      },
      %{
        name: "instance-demand-unqualified",
        what:
          "an instance's demanded relation says its demand relation as its component " <>
            "spells it, and so by a name the flat program does not declare",
        file: "lib/herbrand/program/flat.ex",
        old: "relation.demand && {relation.demand.relation, relation.demand.columns}",
        new: "relation.demand && {relation.demand.spelled, relation.demand.columns}"
      },
      %{
        name: "instance-facts-left-out",
        what: "the flat program of a program with instances holds every statement but its facts",
        file: "lib/herbrand/program/flat.ex",
        old: "flat.rules ++ flat.facts ++ flat.inputs ++ flat.outputs ++ flat.limits do",
        new: "flat.rules ++ flat.inputs ++ flat.outputs ++ flat.limits do"
      },
      %{
        name: "negation-zero-whole-in-every-instance",
        what:
          "`-x` is `0 - x` with a whole number's zero whatever the type of `x`, so a " <>
            "component's rule that negates a float in one instance is not elaborated there",
        file: "lib/herbrand/elaborate.ex",
        old: "          do: {%IR.Float{text: \"0.0\"}, nil},",
        new: "          do: {zero, nil},"
      },
      %{
        name: "type-parameter-ungiven",
        what:
          "a type parameter is `symbol` in every instance, whatever type the instance " <>
            "gives it",
        file: "lib/herbrand/program/flat.ex",
        old: "        given.retype.(type)\n",
        new: "        :symbol\n"
      },
      %{
        name: "demand-guard-left-off",
        what: "a rule of more than one literal is given no guard of its demand",
        file: "lib/herbrand/pass/demand.ex",
        old: "      [literals] -> {:ok, rule, literals}",
        new:
          "      [literals] -> if(length(rule.body) > 1, do: :none, else: {:ok, rule, literals})"
      },
      %{
        name: "prefer-waits-on-no-tier",
        what: "a tier's rows stand whatever an earlier tier derived",
        file: "lib/herbrand/pass/prefer.ex",
        old: "          for before <- tiers, before < tier do",
        new: "          for before <- tiers, before < tier, before < 0 do"
      },
      %{
        name: "witness-left-for-flowlog",
        what: "FlowLog is taken to hold witness columns, and is given no pass for them",
        file: "lib/herbrand/pass.ex",
        old: "    flowlog: []",
        new: "    flowlog: [:witness]"
      },
      %{
        name: "apart-asks-the-wrong-constructor",
        what: "a value held apart from a term is asked for the constructor after the term's",
        file: "lib/herbrand/pass/constructors/term.ex",
        old:
          "        right: %IR.Int{value: Bitwise.bsl(1, width) - 1}\n      },\n" <>
            "      right: %IR.Int{value: place}",
        new:
          "        right: %IR.Int{value: Bitwise.bsl(1, width) - 1}\n      },\n" <>
            "      right: %IR.Int{value: place + 1}"
      },
      %{
        name: "value-not-held-to-width",
        what: "the reference engine keeps a sum that leaves its type's width",
        file: "lib/herbrand/reference/value.ex",
        old: "  defp settle(value, type), do: if(fits?(value, type), do: value, else: :none)",
        new: "  defp settle(value, _type), do: value"
      },
      %{
        name: "unbound-head-unchecked",
        what: "a head's variable that no literal binds is accepted (`H0601`)",
        file: "lib/herbrand/check/safety.ex",
        old: "          else: unbound_head(var, path, body)",
        new: "          else: nil"
      },
      %{
        name: "sealed-head-constant-unchecked",
        what: "a rule that is no maker writes a constant of a sealed type in its head (`H0507`)",
        file: "lib/herbrand/check.ex",
        old: "      Types.sealed_casts(normal, env) ++ sealed_constants(normal, env)",
        new: "      Types.sealed_casts(normal, env)"
      },
      %{
        name: "prefer-in-recursion-accepted",
        what:
          "a relation with a preference that a recursion derives is accepted: no tier " <>
            "of it is complete where the preference is decided",
        file: "lib/herbrand/check.ex",
        old: "        Features.recursive(live, graph, state.relations) ++\n",
        new: ""
      },
      %{
        name: "errors-elsewhere-unsaid",
        what:
          "a program refused for an error at a rule module `of:` leaves out answers no " <>
            "error at all: `{:error, []}`, with nothing to read",
        file: "lib/herbrand/check.ex",
        old:
          "    if errors == [] or errors?(asked), do: asked, else: asked ++ [elsewhere(errors)]\n",
        new: "    if errors == [] or true, do: asked, else: asked ++ [elsewhere(errors)]\n"
      },
      %{
        name: "own-default-answers-every-module",
        what:
          "a check that is not told whose diagnostics to answer answers every module's: " <>
            "a program that includes a library hears of the library's unread relations",
        file: "lib/herbrand/check.ex",
        old: "      :own -> at(diagnostics, own(entry))\n",
        new: "      :own -> diagnostics\n"
      },
      %{
        name: "written-name-of-any-dotted-name",
        what:
          "every name with a dot is read back as a private relation of some module: an " <>
            "instance's relation is shown an author without its instance",
        file: "lib/herbrand/link.ex",
        old: "        module = Enum.find(Map.keys(modules), &(private_scope(&1) == scope))\n",
        new: "        module = modules |> Map.keys() |> List.first()\n"
      },
      %{
        name: "named-blank-twice-accepted",
        what:
          "a rule that writes one `_name` twice compiles: the two are arguments that " <>
            "join nothing, where Elixir would hold them equal",
        file: "lib/herbrand/rules.ex",
        old: "    blanks!({heads, body}, env)\n",
        new: ""
      },
      %{
        name: "aggregates-shared-variable-one-named",
        what:
          "a variable two aggregates share is said to be bound only inside one of " <>
            "them, as though the rule named it somewhere outside both",
        file: "lib/herbrand/check/safety.ex",
        old: "        |> Enum.reduce(acc, &Map.put_new(&2, &1, {:aggregate, op, path}))\n",
        new: "        |> Enum.reduce(acc, &Map.put_new(&2, &1, true))\n"
      },
      %{
        name: "unknown-option-left-at-its-default",
        what:
          "a statement given an option it does not take compiles, the option left out: " <>
            "a misspelt `private:` declares a relation every module may read",
        file: "lib/herbrand/rules.ex",
        old: "    case Vocabulary.unknown_options(owner, opts) do\n",
        new: "    case [] do\n"
      },
      %{
        name: "private-relation-read",
        what:
          "a statement of one module names a relation that another keeps private, and " <>
            "is not told so: the name is said to be no relation at all",
        file: "lib/herbrand/link.ex",
        old: "            owner != module.(index),\n",
        new: "            owner != module.(index) and false,\n"
      },
      %{
        name: "private-name-unqualified",
        what:
          "a private relation is linked under the name its module wrote, so a module " <>
            "that includes it cannot declare a relation of that name",
        file: "lib/herbrand/link.ex",
        old: "            %{^module => own} -> {own(statement, own, components), origin}\n",
        new:
          "            %{^module => own} when own == %{} ->\n" <>
            "              {own(statement, own, components), origin}\n"
      },
      %{
        name: "private-member-renamed",
        what:
          "a component's own member of a private relation's name is read as the " <>
            "module's relation in the component's rules",
        file: "lib/herbrand/link.ex",
        old: "    own = Map.drop(own, members(component, components, []))\n",
        new: ""
      },
      %{
        name: "private-name-unresolved-in-component",
        what:
          "a component's rule that names its module's private relation finds no " <>
            "relation of the name the linker gave it",
        file: "lib/herbrand/program/flat.ex",
        old: "          MapSet.member?(scope.dotted, key(name)) ->\n            name\n\n",
        new: ""
      },
      %{
        name: "apart-field-untyped",
        what:
          "a field read out of a value to be held apart is compared with no type said: " <>
            "where an equality gives the value a term the field is a list the rule " <>
            "spells, and the lowering refuses the program",
        file: "lib/herbrand/pass/constructors/unspelled.ex",
        old:
          "    if Schema.value(schema, type), do: %IR.Cast{expr: field, type: type}, else: field",
        new: "    if false and Schema.value(schema, type), do: field, else: field"
      },
      %{
        name: "id-tag-without-its-type",
        what:
          "a union value's id is hashed from its constructor's name and not its type's: " <>
            "every id moves, on both sides of the boundary alike, and two types that " <>
            "name a constructor alike would share ids",
        file: "lib/herbrand/values.ex",
        old: "    do: if(name == Schema.cell(), do: type, else: type <> \".\" <> name)",
        new: "    do: if(name == Schema.cell(), do: type, else: name)"
      },
      %{
        name: "inner-id-hashed-as-a-number",
        what:
          "a rule that builds a value around another hashes the inner value's id as the " <>
            "number that writes it: the built value has another id than the same value given",
        file: "lib/herbrand/reference.ex",
        old: "          if id?, do: {:id, value}, else: value\n",
        new: "          if id? and false, do: {:id, value}, else: value\n"
      },
      %{
        name: "impossible-rule-unchecked",
        what:
          "a rule a comparison of constants makes impossible is dropped unread, as " <>
            "FlowLog drops it: a variable of its head that no literal binds is accepted",
        file: "lib/herbrand/check.ex",
        old: "        code in [:unbound_head, :unbound_read, :wildcard_value] do\n",
        new: "        code in [] do\n"
      },
      %{
        name: "argument-named-for-no-field",
        what:
          "an expression that is an atom's argument is written out with a variable " <>
            "named `value` whatever field it is given by",
        file: "lib/herbrand/rules.ex",
        old: "    name = Herbrand.Pass.fresh(field || \"value\", nil, taken)\n",
        new: "    name = Herbrand.Pass.fresh(\"value\", nil, taken)\n"
      },
      %{
        name: "argument-name-given-twice",
        what:
          "the variable an atom's expression is written out with is not kept from the " <>
            "next: two expressions of one atom are one variable, and their columns equal",
        file: "lib/herbrand/rules.ex",
        old: "    {expr, taken} = expr_out(expr, [name | taken])\n",
        new: "    {expr, taken} = expr_out(expr, taken)\n"
      },
      %{
        name: "argument-reads-unbound",
        what:
          "an expression that is an atom's argument may read a variable no other " <>
            "literal binds: the rule compiles, and the checker speaks of an equality " <>
            "its author did not write",
        file: "lib/herbrand/rules.ex",
        old: "        for name <- Enum.uniq(vars(expr)), not is_map_key(bound, name) do\n",
        new: "        for name <- Enum.uniq(vars(expr)), not is_map_key(bound, name), false do\n"
      },
      %{
        name: "argument-fault-a-comparison's",
        what:
          "an expression of the wrong type as an atom's argument is reported as a " <>
            "comparison of two types, which its author did not write",
        file: "lib/herbrand/check/types.ex",
        old: "      computed_argument!(left, r, path, bindings)\n",
        new: ""
      },
      %{
        name: "attribute-atom-read",
        what:
          "a module attribute that holds an atom is read as a constant, as one that " <>
            "holds a boolean is: the refusal no longer names the attribute",
        file: "lib/herbrand/rules.ex",
        old: "      value when is_boolean(value) or is_integer(value) or is_float(value) ->\n",
        new: "      value when is_atom(value) or is_integer(value) or is_float(value) ->\n"
      },
      %{
        name: "attribute-unset-read",
        what:
          "a module attribute that is not set is read as Elixir reads one, `nil`: the " <>
            "refusal says what it holds and not that nothing set it",
        file: "lib/herbrand/rules.ex",
        old: "    if not Module.has_attribute?(module, name) do\n",
        new: "    if false do\n"
      },
      %{
        name: "prepare-checked-for-itself",
        what:
          "the preparation for FlowLog checks a program as the reference engine's solve " <>
            "does, without the interface: a program no engine hosts is prepared",
        file: "lib/herbrand/flowlog.ex",
        old:
          "    with {:ok, elaborated} <- Herbrand.check(program, opts), do: lower(elaborated)\n",
        new:
          "    with {:ok, elaborated} <- Herbrand.check(program, Keyword.put_new(opts, :interface, false)),\n" <>
            "         do: lower(elaborated)\n"
      }
    ]
  end

  def main(args) do
    if File.dir?("lib/argus") or not File.exists?("lib/herbrand.ex") do
      IO.puts(
        :stderr,
        "faults.exs edits lib/: run it at the root of a scratch export of Herbrand"
      )

      System.halt(2)
    end

    case args do
      ["--list"] ->
        for fault <- faults(), do: IO.puts("#{fault.name}\n    #{fault.what}")

      args ->
        {all?, names} = {"--all" in args, args -- ["--all"]}
        chosen = Enum.filter(faults(), &(names == [] or &1.name in names))

        for name <- names, name not in Enum.map(faults(), & &1.name) do
          IO.puts(:stderr, "no fault is named #{name}")
          System.halt(2)
        end

        results = Enum.map(chosen, &{&1, run(&1, all?)})
        report(results)

        if Enum.any?(results, fn {_fault, caught} -> properties(caught) == [] end),
          do: System.halt(1)
    end
  end

  defp properties(caught), do: for({:property, name} <- caught, do: name)

  # The properties that fail with the fault in place, by name, and with
  # `all?` the tests too.
  defp run(%{name: name, file: file, old: old, new: new}, all?) do
    source = File.read!(file)

    case length(String.split(source, old)) - 1 do
      1 -> :ok
      found -> raise "#{name}: the text to take out of #{file} is there #{found} times, not once"
    end

    IO.puts("#{name} ...")
    File.write!(file, String.replace(source, old, new))

    try do
      seeds = "HERBRAND_FAULT_SEEDS" |> System.get_env("1 2 3") |> String.split()

      Enum.reduce_while(seeds, [], fn seed, _none ->
        failed = failed(name, seed, all?)
        if properties(failed) == [], do: {:cont, failed}, else: {:halt, [{:seed, seed} | failed]}
      end)
    after
      File.write!(file, source)
    end
  end

  # What fails at one seed with the fault in place.
  defp failed(name, seed, all?) do
    only = if all?, do: [], else: ["--only", "property"]

    {output, _status} =
      System.cmd("mix", ["test", "--seed", seed] ++ only,
        env: [{"MIX_ENV", "test"}],
        stderr_to_stdout: true
      )

    File.mkdir_p!("tmp/faults")
    File.write!("tmp/faults/#{name}-#{seed}.log", output)

    if output =~ "Compilation error" do
      raise "#{name}: the fault does not compile (tmp/faults/#{name}-#{seed}.log)"
    end

    for [_all, kind, failed] <- Regex.scan(~r/^\s+\d+\) (property|test) (.+)$/m, output),
        do: {String.to_atom(kind), failed}
  end

  defp report(results) do
    IO.puts("")

    for {fault, caught} <- results do
      held =
        case Keyword.fetch(caught, :seed) do
          {:ok, seed} -> "caught at seed #{seed}"
          :error -> "NOT CAUGHT"
        end

      IO.puts("#{held}  #{fault.name}: #{fault.what}")

      for {kind, failed} <- caught,
          kind != :seed,
          do: IO.puts("                  #{kind} #{failed}")
    end

    missed = Enum.count(results, fn {_fault, caught} -> properties(caught) == [] end)
    IO.puts("\n#{length(results) - missed} of #{length(results)} faults caught by a property")
  end
end

Herbrand.Faults.main(System.argv())
