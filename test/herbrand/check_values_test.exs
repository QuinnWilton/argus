defmodule Herbrand.CheckValuesTest do
  @moduledoc """
  What the checker says of union values and lists (`H100` to `H106`,
  `H111`, and `H035` of a term's fields; `H107` and a name two unions
  declare are `Herbrand.ValuesSharedNamesTest`'s), as a reader sees it:
  each fault rendered against the rule module it was written in, at the
  construct the author wrote.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link

  @shapes {"lib/rules/shapes.ex",
           ~S"""
           defmodule Herbrand.CheckValuesTest.Shapes do
             use Herbrand.Rules

             type shape :: circle(r: number) | square(side: number) | dot()
             type names :: list(symbol)
             type axis :: record(size: number, name: symbol)
             type axes :: list(axis)

             relation n(x: number), mode: :mutable
             input n
             relation made(tag: symbol, shape: shape)
             relation shaped(tag: symbol, axes: axes)
             relation labels(tag: symbol, names: names)

             rule made("c", {:circle, x}), do: n(x)
             rule shaped("m", [{x, "rows"}]), do: n(x)
             rule labels("l", ["a"]), do: n(_)
           end
           """}

  # What the case shows, its entry module, the rule module it adds to
  # the shapes above (a file and its text), and the one error it makes,
  # as rendered.
  @goldens [
    {"a list type declared in a component", Inside,
     {"lib/rules/inside.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Inside do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        component Box do
          type inner :: list(symbol)
          relation held(x: number)
          rule held(x), do: n(x)
        end

        instance one = Box

        relation out(x: number)
        output out

        rule out(x), do: one.held(x)
      end
      """},
     ~S"""
     error[H100]: the list type `inner` is declared in a component
        ╭─[lib/rules/inside.ex:7:10]
        │
      5 │
      6 │   component Box do
      7 │     type inner :: list(symbol)
        •          ──┬──
        •            ╰── here
      8 │     relation held(x: number)
      9 │     rule held(x), do: n(x)
     10 │   end
     11 │
     12 │   instance one = Box
        •   ───┬────
        •      ╰── in the instance made here
     13 │
     14 │   relation out(x: number)
        │
        ╰─────
          note: a union or a list type is one type of the whole program, declared at the top level: an instance's relations may hold its values
     """},
    {"a subtype of a union type", Subtype,
     {"lib/rules/subtype.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Subtype do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        type round :: subtype(shape)

        relation out(x: number)
        output out

        rule out(x), do: n(x)
      end
      """},
     ~S"""
     error[H100]: `round` is declared a subtype of `shape`, a union or list type
       ╭─[lib/rules/subtype.ex:6:8]
       │
     4 │   include Herbrand.CheckValuesTest.Shapes
     5 │
     6 │   type round :: subtype(shape)
       •        ──┬──
       •          ╰── here
     7 │
     8 │   relation out(x: number)
       │
       ╰─────
         note: a union or list type has no subtypes; an alias (`type a :: b`) is the same type
     """},
    {"a term of no constructor, with the nearest one as help", Misspelt,
     {"lib/rules/misspelt.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Misspelt do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          n(x)
          made(_, {:circel, x})
        end
      end
      """},
     ~S"""
     error[H101]: no constructor of `shape` is named `circel`
        ╭─[lib/rules/misspelt.ex:11:14]
        │
      9 │   rule out(x) do
     10 │     n(x)
     11 │     made(_, {:circel, x})
        •              ───┬───
        •                 ╰── a `shape` is held here
     12 │   end
     13 │ end
        │
        ╰─────
          note: a `shape` is made with `circle`, `dot`, `square`
          note: a tuple that opens with an atom is a union value: the constructor, then its fields
          help: did you mean `circle`?
     """},
    {"a term of no constructor where a number is held", MisspeltNumber,
     {"lib/rules/misspelt_number.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.MisspeltNumber do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          n(x)
          n({:circel, x})
        end
      end
      """},
     ~S"""
     error[H101]: no constructor is named `circel`, and a `number` is held here
        ╭─[lib/rules/misspelt_number.ex:11:8]
        │
      9 │   rule out(x) do
     10 │     n(x)
     11 │     n({:circel, x})
        •        ───┬───
        •           ╰── here
     12 │   end
     13 │ end
        │
        ╰─────
          note: a tuple that opens with an atom is a union value: the constructor, then its fields
          help: did you mean `circle`?
     """},
    {"a term of no constructor where nothing says what is held", MisspeltNowhere,
     {"lib/rules/misspelt_nowhere.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.MisspeltNowhere do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          n(x)
          v = {:circel, x}
          v != v
        end
      end
      """},
     ~S"""
     error[H101]: no constructor is named `circel`
        ╭─[lib/rules/misspelt_nowhere.ex:12:5]
        │
     10 │     n(x)
     11 │     v = {:circel, x}
     12 │     v != v
        •     ──┬───
        •       ╰── here
     13 │   end
     14 │ end
        │
        ╰─────
          note: a tuple that opens with an atom is a union value: the constructor, then its fields
          help: did you mean `circle`?
     """},
    {"a term of no constructor given to a variable that nothing reads", MisspeltUnread,
     {"lib/rules/misspelt_unread.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.MisspeltUnread do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          n(x)
          v = {:circel, x}
        end
      end
      """},
     ~S"""
     error[H101]: no constructor is named `circel`
        ╭─[lib/rules/misspelt_unread.ex:11:10]
        │
      9 │   rule out(x) do
     10 │     n(x)
     11 │     v = {:circel, x}
        •          ───┬───
        •             ╰── here
     12 │   end
     13 │ end
        │
        ╰─────
          note: a tuple that opens with an atom is a union value: the constructor, then its fields
          help: did you mean `circle`?
     """},
    {"a term with a field too many", Wide,
     {"lib/rules/wide.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Wide do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          made(_, v)
          v = {:circle, x, x}
        end
      end
      """},
     ~S"""
     error[H101]: `:circle` is given 2 fields and `shape`'s `circle` has 1
        ╭─[lib/rules/wide.ex:11:10]
        │
      9 │   rule out(x) do
     10 │     made(_, v)
     11 │     v = {:circle, x, x}
        •          ───┬───
        •             ╰── its fields are `r`
     12 │   end
     13 │ end
        │
        ╰─────
     """},
    {"a union value in a head where a list is held", Misplaced,
     {"lib/rules/misplaced.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Misplaced do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(tag: symbol, names: names)
        output out

        rule out(t, {:circle, x}) do
          made(t, _)
          n(x)
        end
      end
      """},
     ~S"""
     error[H102]: `:circle` makes a `shape`, and `out.names` holds a `names`
        ╭─[lib/rules/misplaced.ex:9:16]
        │
      7 │   output out
      8 │
      9 │   rule out(t, {:circle, x}) do
        •                ───┬───
        •                   ╰── a constructor of `shape`
     10 │     made(t, _)
     11 │     n(x)
        │
        ╰─────
     """},
    {"a list's element of the wrong type, in an atom's term", Element,
     {"lib/rules/element.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Element do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(tag: symbol)
        output out

        rule out(t) do
          labels(t, [x | _])
          n(x)
        end
      end
      """},
     ~S"""
     error[H102]: a `number` is given where an element of `names` holds a `symbol`
        ╭─[lib/rules/element.ex:10:16]
        │
      8 │
      9 │   rule out(t) do
     10 │     labels(t, [x | _])
        •                ┬
        •                ╰── here
     11 │     n(x)
     12 │   end
        │
        ╰─────
     """},
    {"a list compared with nothing that says its type", Untyped,
     {"lib/rules/untyped.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Untyped do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          n(x)
          [] != ["a"]
        end
      end
      """},
     ~S"""
     error[H102]: a list is compared, and nothing says which list type it is of
        ╭─[lib/rules/untyped.ex:11:5]
        │
      9 │   rule out(x) do
     10 │     n(x)
     11 │     [] != ["a"]
        •     ┬─
        •     ╰── here
     12 │   end
     13 │ end
        │
        ╰─────
          note: a list type is known by its name: two of one element type are two types
          help: compare it with a variable that a column of the list's type binds
     """},
    {"two values put in order", Ordered,
     {"lib/rules/ordered.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Ordered do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(tag: symbol)
        output out

        rule out(t) do
          made(t, v)
          made(_, w)
          v < w
        end
      end
      """},
     ~S"""
     error[H103]: a `shape` has no order to compare by
        ╭─[lib/rules/ordered.ex:12:5]
        │
     10 │     made(t, v)
     11 │     made(_, w)
     12 │     v < w
        •     ┬
        •     ╰── here
     13 │   end
     14 │ end
        │
        ╰─────
          note: union values and lists compare with `=` and `!=` only
     """},
    {"a witness column of values", Witness,
     {"lib/rules/witness.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Witness do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation best(tag: symbol, d: min(number), via: witness(shape))
        output best

        rule best(t, 1, v), do: made(t, v)
      end
      """},
     ~S"""
     error[H103]: `best.via` is a witness column of `shape`, which has no order
       ╭─[lib/rules/witness.ex:6:46]
       │
     4 │   include Herbrand.CheckValuesTest.Shapes
     5 │
     6 │   relation best(tag: symbol, d: min(number), via: witness(shape))
       •                                              ─┬─
       •                                               ╰── here
     7 │   output best
     8 │
       │
       ╰─────
         note: union values and lists compare with `=` and `!=` only
     """},
    {"a negated atom's term that names a variable of its own", Unbound,
     {"lib/rules/unbound.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Unbound do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(tag: symbol)
        output out

        rule out(t) do
          made(t, _)
          not labels(t, [first, first | _])
        end
      end
      """},
     ~S"""
     error[H104]: `first` stands in a term of the negated atom `labels` and is bound by nothing else
        ╭─[lib/rules/unbound.ex:11:20]
        │
      9 │   rule out(t) do
     10 │     made(t, _)
     11 │     not labels(t, [first, first | _])
        •                    ──┬──
        •                      ╰── `first` has no value here
     12 │   end
     13 │ end
        │
        ╰─────
          note: a negated atom tests the values it is given: the term of one matches nothing and binds nothing
          help: write `_` for a field that may hold anything, or bind `first` with a positive atom
     """},
    {"an input whose values reach a boolean field, for an engine that holds ids", Given,
     {"lib/rules/given.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Given do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        type flag :: set(on: bool) | unset()

        relation given(tag: symbol, flag: flag), mode: :mutable
        input given
        relation out(tag: symbol)
        output out

        rule out(t) do
          given(t, {:unset})
          n(_)
        end
      end
      """},
     ~S"""
     error[H106]: input relation `given` holds values of `flag`, and the constructor `set` they reach has a boolean field, `on`
        ╭─[lib/rules/given.ex:9:9]
        │
      7 │
      8 │   relation given(tag: symbol, flag: flag), mode: :mutable
      9 │   input given
        •         ──┬──
        •           ╰── here
     10 │   relation out(tag: symbol)
     11 │   output out
        │
        ╰─────
          note: an engine that holds a value as an id is given an input's values as their constructors' rows, and exchanges rows of strings and numbers
     """},
    {"a relation named as a constructor's relation is", Reserved,
     {"lib/rules/reserved.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Reserved do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation shape__circle__at0(x: number)
        output shape__circle__at0

        rule shape__circle__at0(x), do: n(x)
      end
      """},
     ~S"""
     error[H111]: relation `shape__circle__at0` has a name that lowering the type `shape` makes
       ╭─[lib/rules/reserved.ex:6:12]
       │
     4 │   include Herbrand.CheckValuesTest.Shapes
     5 │
     6 │   relation shape__circle__at0(x: number)
       •            ────────┬─────────
       •                    ╰── here
     7 │   output shape__circle__at0
     8 │
       │
       ╰─────
         note: an engine that holds a value as an id holds each constructor as relations named `type__constructor...`, and what it makes beside them is named `herbrand__...`
         help: name `shape__circle__at0` otherwise
     """},
    {"a record a term holds, whole in a negated atom", Whole,
     {"lib/rules/whole.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Whole do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation seen(axis: axis)
        relation out(tag: symbol)
        output out

        rule seen({x, "n"}), do: n(x)

        rule out(t) do
          shaped(t, [a | _])
          not seen(a)
        end
      end
      """},
     ~S"""
     error[H035]: `a` is a record that a term holds, and stands in an atom that only tests
        ╭─[lib/rules/whole.ex:14:14]
        │
     12 │   rule out(t) do
     13 │     shaped(t, [a | _])
     14 │     not seen(a)
        •              ┬
        •              ╰── here
     15 │   end
     16 │ end
        │
        ╰─────
          note: a negated atom and an atom of a count take variables and constants that a positive atom gives; a record inside a union value or a list is its fields
          help: take the record apart where the term holds it: `{a, b}` for `a`
     """},
    {"a computed field in a negated atom's term", Computed,
     {"lib/rules/computed.ex",
      ~S"""
      defmodule Herbrand.CheckValuesTest.Computed do
        use Herbrand.Rules

        include Herbrand.CheckValuesTest.Shapes

        relation out(x: number)
        output out

        rule out(x) do
          n(x)
          not made("c", {:circle, x + 1})
        end
      end
      """},
     ~S"""
     error[H035]: a term in an atom that only tests has a computed field
        ╭─[lib/rules/computed.ex:11:29]
        │
      9 │   rule out(x) do
     10 │     n(x)
     11 │     not made("c", {:circle, x + 1})
        •                             ┬
        •                             ╰── here
     12 │   end
     13 │ end
        │
        ╰─────
          note: a negated atom and an atom of a count take variables and constants, in a term's fields too
          help: bind the field's value with a positive atom, or compare it after reading it
     """}
  ]

  setup_all do
    {file, source} = @shapes
    Code.compile_string(source, file)
    :ok
  end

  defp unpadded(text),
    do: text |> String.split("\n") |> Enum.map_join("\n", &String.trim_trailing/1)

  describe "rendered" do
    for {title, entry, {file, source}, expected} <- @goldens do
      test title do
        file = unquote(file)
        source = unquote(source)
        # A case may warn as well (a variable nothing reads): the fault is what is shown.
        Code.with_diagnostics(fn -> Code.compile_string(source, file) end)
        {:ok, linked} = Link.trace(Module.concat(__MODULE__, unquote(entry)))

        assert [diagnostic] = Enum.filter(Check.check(linked), &Diagnostic.error?/1)
        rendered = Diagnostic.format(diagnostic, sources: Map.new([@shapes, {file, source}]))
        assert unpadded(rendered) <> "\n" == unquote(expected)
      end
    end
  end

  describe "programs as data" do
    defp codes(statements, opts \\ [interface: false]) do
      for %Diagnostic{severity: :error, code: code} <-
            Check.check(%IR.Program{statements: statements}, opts),
          uniq: true,
          do: code
    end

    defp program(types, more \\ []) do
      types ++
        [
          %IR.Relation{name: "n", fields: [%IR.Field{name: "x", type: :int32}], mode: :mutable},
          %IR.Input{relation: "n"},
          %IR.Relation{name: "out", fields: [%IR.Field{name: "x", type: :int32}]},
          %IR.Output{relation: "out"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "out", args: [%IR.Var{name: "x"}]}],
            body: [%IR.Atom{relation: "n", args: [%IR.Var{name: "x"}]}]
          }
        ] ++ more
    end

    # What lowering names for one relation or type is no name it makes
    # for another, and none a program declares.
    defp reserved_messages(statements) do
      for %Diagnostic{code: "H111", message: message} <-
            Check.check(%IR.Program{statements: statements}, interface: false),
          do: message
    end

    defp built(name, shape, more) do
      [
        %IR.Relation{name: name, fields: [%IR.Field{name: "s", type: {:named, shape}}]},
        %IR.Output{relation: name},
        %IR.Rule{
          heads: [%IR.Atom{relation: name, args: [%IR.Construct{constructor: "dot", args: []}]}],
          body: [%IR.Atom{relation: "n", args: [%IR.Wildcard{}]}]
        }
      ] ++ more
    end

    test "a constructor is not named as what lowering makes beside a constructor's relation" do
      union = fn constructors, limit ->
        %IR.TypeDecl{
          name: "shape",
          kind: :alias,
          type: {:union, [{"dot", []} | constructors]},
          limit: limit
        }
      end

      for {constructors, named} <- [
            {[{"ids", []}], "ids"},
            {[{"Ids", []}], "Ids"},
            {[{"at", []}, {"at__given", []}], "at__given"},
            {[{"dot__compared", []}], "dot__compared"}
          ] do
        assert [message] =
                 reserved_messages(program([union.(constructors, 3)], built("made", "shape", [])))

        assert message =~ "constructor `#{named}` of `shape`"
      end

      assert reserved_messages(
               program([union.([{"idsx", []}, {"at_given", []}], 3)], built("made", "shape", []))
             ) == []
    end

    test "a relation lowering makes relations for is not named as a union or list type is" do
      near = %IR.TypeDecl{
        name: "near",
        kind: :alias,
        type: {:union, [{"dot", []}, {"value", []}]}
      }

      witnessed = fn name ->
        [
          %IR.Relation{
            name: name,
            fields: [
              %IR.Field{name: "k", type: :int32},
              %IR.Field{name: "d", type: {:min, :int32}},
              %IR.Field{name: "via", type: {:witness, :int32}}
            ]
          },
          %IR.Output{relation: name},
          %IR.Rule{
            heads: [
              %IR.Atom{
                relation: name,
                args: [%IR.Var{name: "x"}, %IR.Var{name: "x"}, %IR.Var{name: "x"}]
              }
            ],
            body: [%IR.Atom{relation: "n", args: [%IR.Var{name: "x"}]}]
          }
        ]
      end

      preferred =
        [
          %IR.Relation{
            name: "Near",
            fields: [%IR.Field{name: "k", type: :int32}],
            prefer: ["k"]
          },
          %IR.Output{relation: "Near"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "Near", args: [%IR.Var{name: "x"}]}],
            body: [%IR.Atom{relation: "n", args: [%IR.Var{name: "x"}]}]
          }
        ]

      assert [message] =
               reserved_messages(program([near], built("made", "near", witnessed.("near"))))

      assert message =~ "relation `near` has the name of the type `near`"

      assert [message] = reserved_messages(program([near], built("made", "near", preferred)))
      assert message =~ "relation `Near` has the name of the type `near`"

      # A relation of the type's name that lowering leaves as it is, and
      # a witness relation of another name, are no fault.
      assert reserved_messages(program([near], built("near", "near", witnessed.("nearest")))) ==
               []
    end

    test "a relation is not named as a gate's are, where a limit may be gated" do
      shape = fn limit ->
        %IR.TypeDecl{name: "shape", kind: :alias, type: {:union, [{"dot", []}]}, limit: limit}
      end

      gate = fn name ->
        [
          %IR.Relation{name: name, fields: [%IR.Field{name: "x", type: :int32}]},
          %IR.Output{relation: name},
          %IR.Rule{
            heads: [%IR.Atom{relation: name, args: [%IR.Var{name: "x"}]}],
            body: [%IR.Atom{relation: "n", args: [%IR.Var{name: "x"}]}]
          }
        ]
      end

      limit = [%IR.Limit{relation: "made", rows: 5}]

      for name <- ["made__held", "made__allowed", "other__Wanted"] do
        assert [message] =
                 reserved_messages(
                   program([shape.(nil)], built("made", "shape", gate.(name) ++ limit))
                 )

        assert message =~ "relation `#{name}` has a name that confirming a limit makes"

        assert [_message] =
                 reserved_messages(program([shape.(4)], built("made", "shape", gate.(name))))

        # With nothing held to a number no limit is ever gated.
        assert reserved_messages(program([shape.(nil)], built("made", "shape", gate.(name)))) ==
                 []
      end
    end

    test "a rule that only gives its head a union value or a list is a fact, as one of a number is" do
      shape = %IR.TypeDecl{
        name: "shape",
        kind: :alias,
        type: {:union, [{"circle", [{"r", :int32}]}, {"dot", []}]}
      }

      sizes = %IR.TypeDecl{name: "sizes", kind: :alias, type: {:list, :int32, nil}}
      x = %IR.Var{name: "x"}

      stated = fn type, value ->
        [
          %IR.Relation{name: "stated", fields: [%IR.Field{name: "x", type: type}]},
          %IR.Output{relation: "stated"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "stated", args: [x]}],
            body: [%IR.Compare{op: :eq, left: x, right: value}]
          }
        ]
      end

      circle = %IR.Construct{constructor: "circle", args: [%IR.Int{value: 1}]}
      ones = %IR.Cons{head: %IR.Int{value: 1}, tail: %IR.Nil{}}

      for {type, value, row} <- [
            {:int32, %IR.Int{value: 1}, [1]},
            {{:named, "shape"}, circle, [{:circle, 1}]},
            {{:named, "sizes"}, ones, [[1]]}
          ] do
        statements = program([shape, sizes], stated.(type, value))
        assert codes(statements) == [], inspect(value)

        assert {:ok, %{"stated" => [^row]}} =
                 Herbrand.Reference.solve(%IR.Program{statements: statements}, %{"n" => [[1]]})
      end

      # A value that reads a variable nothing binds is no constant.
      open = %IR.Construct{constructor: "circle", args: [%IR.Var{name: "r"}]}

      assert codes(program([shape], stated.({:named, "shape"}, open))) != []
    end

    test "a value given to a variable that nothing reads is held to its type" do
      shape = %IR.TypeDecl{
        name: "shape",
        kind: :alias,
        type: {:union, [{"circle", [{"r", :int32}]}, {"dot", []}]}
      }

      unread = fn value ->
        %IR.Rule{
          heads: [%IR.Atom{relation: "out", args: [%IR.Var{name: "x"}]}],
          body: [
            %IR.Atom{relation: "n", args: [%IR.Var{name: "x"}]},
            %IR.Compare{op: :eq, left: %IR.Var{name: "v"}, right: value}
          ]
        }
      end

      term = &%IR.Construct{constructor: &1, args: &2}
      x = %IR.Var{name: "x"}

      assert codes(program([shape], [unread.(term.("circle", [x]))])) == []
      assert codes(program([shape], [unread.(term.("circel", [x]))])) == ["H101"]
      assert codes(program([shape], [unread.(term.("circle", [x, x]))])) == ["H101"]
      assert codes(program([shape], [unread.(term.("circle", [%IR.Str{value: "a"}]))])) != []

      # Through a second variable that nothing reads either.
      chained = unread.(term.("circel", [x]))
      again = %IR.Compare{op: :eq, left: %IR.Var{name: "w"}, right: %IR.Var{name: "v"}}
      assert codes(program([shape], [%{chained | body: chained.body ++ [again]}])) == ["H101"]

      # Inside an aggregate's body.
      counted = %IR.Rule{
        heads: [%IR.Atom{relation: "out", args: [%IR.Var{name: "c"}]}],
        body: [
          %IR.Compare{
            op: :eq,
            left: %IR.Var{name: "c"},
            right: %IR.Aggregate{
              op: :count,
              body: [
                %IR.Atom{relation: "n", args: [x]},
                %IR.Compare{op: :eq, left: %IR.Var{name: "v"}, right: term.("circel", [x])}
              ]
            }
          }
        ]
      }

      assert codes(program([shape], [counted])) == ["H101"]
    end

    test "a union with no constructor, and a field named twice" do
      assert codes(program([%IR.TypeDecl{name: "none", kind: :alias, type: {:union, []}}])) ==
               ["H100"]

      twice = {:union, [{"both", [{"at", :int32}, {"at", :symbol}]}]}
      assert codes(program([%IR.TypeDecl{name: "span", kind: :alias, type: twice}])) == ["H100"]
    end

    test "a union or a list written in place, where a type is named" do
      inline = {:tuple, [{"inner", {:list, :symbol, nil}}]}
      assert codes(program([%IR.TypeDecl{name: "boxed", kind: :alias, type: inline}])) == ["H100"]

      held = %IR.Relation{
        name: "held",
        fields: [%IR.Field{name: "v", type: {:union, [{"one", []}]}}]
      }

      assert "H100" in codes(program([], [held]))
    end

    test "a bound that bounds nothing" do
      list = fn max -> %IR.TypeDecl{name: "names", kind: :alias, type: {:list, :symbol, max}} end
      for max <- [1, 6, 254], do: assert(codes(program([list.(max)])) == [])
      for max <- [0, -1, 255, 1_000], do: assert(codes(program([list.(max)])) == ["H105"])

      union = fn limit ->
        %IR.TypeDecl{name: "t", kind: :alias, type: {:union, [{"one", []}]}, limit: limit}
      end

      for limit <- [1, 1_000_000], do: assert(codes(program([union.(limit)])) == [])
      for limit <- [0, -3], do: assert(codes(program([union.(limit)])) == ["H105"])

      assert codes(program([%{list.(nil) | limit: 10}])) == []

      record = %IR.TypeDecl{name: "r", kind: :alias, type: {:tuple, [{"a", :symbol}]}, limit: 3}
      subtype = %IR.TypeDecl{name: "id", kind: :subtype, type: :symbol, limit: 3}
      alias_of = %IR.TypeDecl{name: "u", kind: :alias, type: {:named, "t"}, limit: 3}

      assert codes(program([record])) == ["H105"]
      assert codes(program([subtype])) == ["H105"]
      assert codes(program([union.(nil), alias_of])) == ["H105"]
    end

    test "a bound that bounds nothing says which, and how to bound" do
      list = %IR.TypeDecl{name: "names", kind: :alias, type: {:list, :symbol, 255}}

      assert [%Diagnostic{code: "H105", message: message, help: help}] =
               Enum.filter(
                 Check.check(%IR.Program{statements: program([list])}, interface: false),
                 &Diagnostic.error?/1
               )

      assert message == "the list type `names` bounds its length at 255"
      assert help =~ "254"
    end

    test "a type may be named before it is declared, by a union, a list and a record" do
      types = [
        %IR.TypeDecl{
          name: "tree",
          kind: :alias,
          type:
            {:union,
             [{"node", [{"kids", {:named, "trees"}}, {"at", {:named, "place"}}]}, {"leaf", []}]}
        },
        %IR.TypeDecl{name: "trees", kind: :alias, type: {:list, {:named, "tree"}, nil}},
        %IR.TypeDecl{
          name: "place",
          kind: :alias,
          type: {:tuple, [{"line", :int32}, {"under", {:named, "trees"}}]}
        }
      ]

      assert codes(program(types)) == []
    end

    test "an alias of a union type is that type" do
      types = [
        %IR.TypeDecl{name: "shape", kind: :alias, type: {:union, [{"dot", []}]}},
        %IR.TypeDecl{name: "figure", kind: :alias, type: {:named, "shape"}}
      ]

      more = [
        %IR.Relation{name: "a", fields: [%IR.Field{name: "v", type: {:named, "shape"}}]},
        %IR.Relation{name: "b", fields: [%IR.Field{name: "v", type: {:named, "figure"}}]},
        %IR.Rule{
          heads: [%IR.Atom{relation: "a", args: [%IR.Construct{constructor: "dot", args: []}]}],
          body: [%IR.Atom{relation: "n", args: [%IR.Wildcard{}]}]
        },
        %IR.Rule{
          heads: [%IR.Atom{relation: "b", args: [%IR.Var{name: "v"}]}],
          body: [%IR.Atom{relation: "a", args: [%IR.Var{name: "v"}]}]
        },
        %IR.Output{relation: "b"}
      ]

      assert codes(program(types, more)) == []
    end

    test "an output whose values reach a boolean field is refused for an engine alone" do
      types = [
        %IR.TypeDecl{
          name: "flag",
          kind: :alias,
          type: {:union, [{"set", [{"on", :bool}]}, {"unset", []}]}
        },
        %IR.TypeDecl{name: "flags", kind: :alias, type: {:list, {:named, "flag"}, nil}}
      ]

      more = [
        %IR.Relation{name: "held", fields: [%IR.Field{name: "v", type: {:named, "flags"}}]},
        %IR.Output{relation: "held"},
        %IR.Rule{
          heads: [
            %IR.Atom{
              relation: "held",
              args: [
                %IR.Cons{
                  head: %IR.Construct{constructor: "set", args: [%IR.Bool{value: true}]},
                  tail: %IR.Nil{}
                }
              ]
            }
          ],
          body: [%IR.Atom{relation: "n", args: [%IR.Wildcard{}]}]
        }
      ]

      assert codes(program(types, more)) == []
      assert codes(program(types, more), interface: true) == ["H023"]

      # The same values in a relation no engine writes are no fault.
      kept = Enum.reject(more, &is_struct(&1, IR.Output))
      assert codes(program(types, kept), interface: true) == []
    end

    test "an input that holds values is one an engine is given" do
      types = [%IR.TypeDecl{name: "shape", kind: :alias, type: {:union, [{"dot", []}]}}]

      more = [
        %IR.Relation{
          name: "given",
          fields: [%IR.Field{name: "v", type: {:named, "shape"}}],
          mode: :mutable
        },
        %IR.Input{relation: "given"},
        %IR.Relation{name: "seen", fields: [%IR.Field{name: "x", type: :int32}]},
        %IR.Output{relation: "seen"},
        %IR.Rule{
          heads: [%IR.Atom{relation: "seen", args: [%IR.Int{value: 1}]}],
          body: [%IR.Atom{relation: "given", args: [%IR.Construct{constructor: "dot", args: []}]}]
        }
      ]

      assert codes(program(types, more)) == []
      assert codes(program(types, more), interface: true) == []
    end

    test "an input whose values reach a boolean field is refused for an engine alone" do
      types = [
        %IR.TypeDecl{
          name: "flag",
          kind: :alias,
          type: {:union, [{"set", [{"on", :bool}]}, {"unset", []}]}
        }
      ]

      more = [
        %IR.Relation{
          name: "given",
          fields: [%IR.Field{name: "v", type: {:named, "flag"}}],
          mode: :mutable
        },
        %IR.Input{relation: "given"},
        %IR.Relation{name: "seen", fields: [%IR.Field{name: "x", type: :int32}]},
        %IR.Output{relation: "seen"},
        %IR.Rule{
          heads: [%IR.Atom{relation: "seen", args: [%IR.Int{value: 1}]}],
          body: [
            %IR.Atom{relation: "given", args: [%IR.Construct{constructor: "unset", args: []}]}
          ]
        }
      ]

      assert codes(program(types, more)) == []
      assert codes(program(types, more), interface: true) == ["H106"]
    end
  end
end
