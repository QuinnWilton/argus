defmodule Herbrand.ValuesTest do
  @moduledoc """
  `Herbrand.Values`: FlowLog's `hash` on the BEAM, the id of a value,
  an answer of ids read back as values, and Soufflé's spelling.
  """

  use ExUnit.Case, async: true

  alias Herbrand.IR
  alias Herbrand.Values
  alias Herbrand.Values.Boundary
  alias Herbrand.Values.Schema

  @program %IR.Program{
    statements: [
      %IR.TypeDecl{
        name: "Context",
        kind: :alias,
        type:
          {:union,
           [
             {"canonical", [{"function", :symbol}]},
             {"called", [{"site", :symbol}, {"caller", {:named, "Context"}}]},
             {"nowhere", []}
           ]}
      },
      %IR.TypeDecl{name: "factors", kind: :alias, type: {:list, :symbol, nil}},
      %IR.TypeDecl{
        name: "size",
        kind: :alias,
        type: {:tuple, [{"coefficient", :int32}, {"factors", {:named, "factors"}}]}
      },
      %IR.TypeDecl{
        name: "axis",
        kind: :alias,
        type: {:tuple, [{"size", {:named, "size"}}, {"name", :symbol}]}
      },
      %IR.TypeDecl{name: "axes", kind: :alias, type: {:list, {:named, "axis"}, nil}},
      %IR.TypeDecl{name: "ctx", kind: :alias, type: {:named, "Context"}},
      %IR.TypeDecl{name: "site_id", kind: :subtype, type: :symbol}
    ]
  }

  describe "hash/1" do
    test "is FlowLog's, on the vectors its own tests hold" do
      # `flowlog-runtime/src/hash.rs`, and the id the design's spike
      # computed for `$Opaque("")`.
      assert Values.hash(["Called", 7, "ctx"]) == 5_487_416_791_946_292_471
      assert Values.hash(["Value.Opaque", ""]) == 122_661_698_621_909_739
    end

    test "tells a string from a number, a boolean from both, and one order from another" do
      ids = [
        Values.hash(["1"]),
        Values.hash([1]),
        Values.hash([true]),
        Values.hash([1, 2]),
        Values.hash([2, 1]),
        Values.hash(["", ""]),
        Values.hash([""]),
        Values.hash([-1]),
        Values.hash([18_446_744_073_709_551_615])
      ]

      assert ids == Enum.uniq(ids)
    end
  end

  describe "the schema" do
    test "knows a union and a list by name, through an alias and without regard to case" do
      schema = Schema.new(@program)

      assert {:union, "Context", [_, _, _]} = Schema.kind(schema, {:named, "context"})
      assert {:union, "Context", _} = Schema.kind(schema, {:named, "ctx"})
      assert {:list, "factors", :symbol} = Schema.kind(schema, {:named, "factors"})
      assert {:tuple, [_, _]} = Schema.kind(schema, {:named, "size"})
      assert {:scalar, :symbol} = Schema.kind(schema, {:named, "site_id"})
      assert Schema.kind(schema, {:named, "missing"}) == :unknown

      assert Schema.declared(schema) == ["axes", "Context", "factors"]
      assert Schema.holds?(schema, {:named, "axis"})
      refute Schema.holds?(schema, {:named, "site_id"})
      assert Schema.reached(schema, {:named, "axes"}) == ["axes", "factors"]
    end

    test "lays a record's fields flat in its constructor's columns" do
      schema = Schema.new(@program)
      [cell] = Schema.constructors(schema, "axes")

      assert for(column <- Schema.columns(schema, cell), do: {column.name, column.path}) == [
               {"size__coefficient", [0, 0, 0]},
               {"size__factors", [0, 0, 1]},
               {"name", [0, 1]},
               {"tail", [1]}
             ]
    end
  end

  describe "id/2" do
    test "is the hash of the constructor's tag and its fields, an inner value by its id, with the constructor's place in its low bits" do
      context = Values.type(@program, "Context")

      # Three constructors: two bits say which, and the hash keeps the rest.
      tagged = fn hash, place -> Bitwise.bor(Bitwise.band(hash, Bitwise.bnot(3)), place) end
      inner = tagged.(Values.hash(["Context.canonical", "f"]), 0)

      assert Values.id({:canonical, "f"}, context) == inner

      assert Values.id({:called, "s", {:canonical, "f"}}, context) ==
               tagged.(Values.hash(["Context.called", "s", inner]), 1)

      assert Values.id({:nowhere}, context) == tagged.(Values.hash(["Context.nowhere"]), 2)

      for value <- [{:canonical, "f"}, {:called, "s", {:nowhere}}, {:nowhere}] do
        {:ok, constructor} =
          Schema.constructor(Schema.new(@program), Atom.to_string(elem(value, 0)))

        {place, 2} = Schema.tag(Schema.new(@program), constructor)
        assert Values.place_of(Values.id(value, context), 2) == place
      end
    end

    test "of a type's only constructor is its hash whole: there is nothing to tell apart" do
      program = %IR.Program{
        statements: [
          %IR.TypeDecl{name: "only", kind: :alias, type: {:union, [{"one", [{"n", :symbol}]}]}}
        ]
      }

      schema = Schema.new(program)
      {:ok, one} = Schema.constructor(schema, "one")

      assert Schema.tag(schema, one) == nil

      assert Values.id({:one, "a"}, Values.type(program, "only")) ==
               Values.hash(["only.one", "a"])
    end

    test "two values of two constructors never share an id, however few bits are kept" do
      narrow = Values.type(@program, "Context", bits: 1)

      ids =
        for value <- [
              {:canonical, "f"},
              {:canonical, "g"},
              {:nowhere},
              {:called, "s", {:nowhere}}
            ],
            do: {elem(value, 0), Values.id(value, narrow)}

      for {one, id} <- ids, {other, id2} <- ids, one != other, do: assert(id != id2)

      # One bit of the hash is kept above the two that say the constructor.
      assert Enum.all?(ids, fn {_constructor, id} -> id < 8 end)
      assert Values.tag_mask(1, 2) == 4
      assert Values.tag_mask(64, 2) == Bitwise.bnot(3) |> Bitwise.band(0xFFFFFFFFFFFFFFFF)
      assert Values.tag_mask(63, 2) == Values.tag_mask(64, 2)
      assert Values.identify(0xFFFF, 4, {:tag, 2, 2}) == 0b111110
    end

    test "of the empty list is 0, and of a cell the hash of its head and its tail's id" do
      factors = Values.type(@program, "factors")
      tail = Values.hash(["factors", "b", 0])

      assert Values.id([], factors) == 0
      assert Values.id(["a", "b"], factors) == Values.hash(["factors", "a", tail])
    end

    test "of a list of a type that bounds its length carries the length in its low byte" do
      bounded = %IR.Program{
        statements: [%IR.TypeDecl{name: "few", kind: :alias, type: {:list, :symbol, 3}}]
      }

      few = Values.type(bounded, "few")
      mask = Values.length_mask()
      one = Bitwise.bor(Bitwise.band(Values.hash(["few", "b", 0]), mask), 1)
      two = Bitwise.bor(Bitwise.band(Values.hash(["few", "a", one]), mask), 2)

      assert Values.id([], few) == 0
      assert Values.id(["b"], few) == one
      assert Values.id(["a", "b"], few) == two
      assert Values.length_of(Values.id(["a", "b", "c"], few)) == 3

      # A list past the bound is no value a solve builds.
      assert_raise ArgumentError, ~r/at most 3/, fn -> Values.id(~w[a b c d], few) end

      # The low bits kept are the hash's: the length's byte is whole.
      short = Values.type(bounded, "few", bits: 12)
      assert Values.id(["a", "b"], short) |> Values.length_of() == 2
      assert Values.id(["a", "b"], short) < 4096
      assert Values.identify(0xFFFF, 4, 2) == 2
      assert Values.identify(0xFFFF, 64, 300) == 0xFFFF
      assert Values.identify(0xFFFF, 64, nil) == 0xFFFF
    end

    test "lays a record element's fields in the cell" do
      axes = Values.type(@program, "axes")
      factors = Values.hash(["factors", "n", 0])

      assert Values.id([{{2, ["n"]}, "rows"}], axes) ==
               Values.hash(["axes", 2, factors, "rows", 0])
    end

    test "takes a salt before the tag, and keeps the low bits asked for" do
      plain = Values.type(@program, "Context")
      salted = Values.type(@program, "Context", salt: 3)
      narrow = Values.type(@program, "Context", bits: 4)

      assert Values.id({:canonical, "f"}, salted) ==
               Values.identify(Values.hash([3, "Context.canonical", "f"]), 64, {:tag, 0, 2})

      assert Values.id({:canonical, "f"}, salted) != Values.id({:canonical, "f"}, plain)

      # Four bits of the hash, above the two that say the constructor.
      assert Values.id({:canonical, "f"}, narrow) ==
               rem(Values.id({:canonical, "f"}, plain), 64)
    end

    test "refuses what is no value of the type" do
      context = Values.type(@program, "Context")

      assert_raise ArgumentError, fn -> Values.id({:canonical, 1}, context) end
      assert_raise ArgumentError, fn -> Values.id({:called, "s"}, context) end
      assert_raise ArgumentError, fn -> Values.id({:unknown}, context) end
      assert_raise ArgumentError, fn -> Values.id(["a"], context) end
      assert_raise ArgumentError, fn -> Values.id(1, Values.type(@program, :int32)) end
      assert_raise ArgumentError, fn -> Values.type(@program, "missing") end
    end

    # A string is text. An engine holds no byte that is not UTF-8 as the
    # byte, so the id hashed from one is an id no solve computes for
    # the value: a rule that built the value would never join it.
    test "refuses a string that is not UTF-8, which an engine holds as another" do
      context = Values.type(@program, "Context")

      for bytes <- [<<0xFF>>, "a" <> <<0xFF>> <> "b", <<0xC3>>] do
        error = assert_raise ArgumentError, fn -> Values.id({:canonical, bytes}, context) end
        assert error.message =~ "UTF-8"
        assert error.message =~ inspect(bytes)
      end

      assert is_integer(Values.id({:canonical, "ünï"}, context))
      assert is_integer(Values.id({:canonical, <<0x10FFFF::utf8>>}, context))
    end
  end

  describe "decode/2" do
    setup do
      schema = Schema.new(@program)
      [cell] = Schema.constructors(schema, "axes")
      [factor] = Schema.constructors(schema, "factors")

      boundary = %Boundary{
        schema: schema,
        outputs: %{"shaped" => {"shaped", [:symbol, {:named, "axes"}]}},
        constructors: %{
          "axes" => [%{constructor: cell, relation: "axes__cons"}],
          "factors" => [%{constructor: factor, relation: "factors__cons"}]
        },
        collision: "herbrand__collision"
      }

      %{boundary: boundary}
    end

    test "reads ids back as values, records rebuilt from their columns", %{boundary: boundary} do
      rows = %{
        "shaped" => [["m", 10], ["e", 0]],
        "axes__cons" => [[10, 2, 30, "rows", 11], [11, 3, 0, "cols", 0]],
        "factors__cons" => [[30, "n", 0]],
        "herbrand__collision" => []
      }

      assert Values.decode(rows, boundary) ==
               {:ok, %{"shaped" => [["e", []], ["m", [{{2, ["n"]}, "rows"}, {{3, []}, "cols"}]]]}}
    end

    test "answers a collision and no rows", %{boundary: boundary} do
      rows = %{"shaped" => [["m", 10]], "herbrand__collision" => [["axes"]]}
      assert Values.decode(rows, boundary) == {:collision, "axes"}
    end

    test "answers a bound reached and no rows, and a collision before it", %{boundary: boundary} do
      boundary = %{boundary | bound: "herbrand__bound"}
      rows = %{"shaped" => [["m", 10]], "herbrand__bound" => [["axes"]]}
      assert Values.decode(rows, boundary) == {:bound, "axes"}

      rows = Map.put(rows, "herbrand__collision", [["factors"]])
      assert Values.decode(rows, boundary) == {:collision, "factors"}
    end

    test "refuses an id no constructor row holds", %{boundary: boundary} do
      rows = %{"shaped" => [["m", 10]], "axes__cons" => [], "factors__cons" => []}
      assert_raise ArgumentError, ~r/no constructor row/, fn -> Values.decode(rows, boundary) end
    end
  end

  describe "encode/2" do
    setup do
      schema = Schema.new(@program)
      [cell] = Schema.constructors(schema, "axes")
      [factor] = Schema.constructors(schema, "factors")
      [canonical, called, nowhere] = Schema.constructors(schema, "Context")

      boundary = %Boundary{
        schema: schema,
        outputs: %{},
        constructors: %{},
        collision: "herbrand__collision",
        inputs: %{
          "Shaped" => {"shaped", [:symbol, {:named, "axes"}], true},
          "at" => {"at", [{:named, "Context"}], true},
          "unread" => {"unread", [{:named, "Context"}], false}
        },
        given: %{
          cell => "axes__cons__given",
          factor => "factors__cons__given",
          canonical => "context__canonical__given",
          called => "context__called__given",
          nowhere => "context__nowhere__given"
        }
      }

      %{boundary: boundary, schema: schema}
    end

    test "writes each value as its id, and a row for it and for every value inside it", %{
      boundary: boundary,
      schema: schema
    } do
      id = fn value, type -> Values.id(value, Values.type(schema, type)) end
      axes = [{{2, ["n"]}, "rows"}, {{3, []}, "cols"}]
      inner = {:called, "s", {:canonical, "f"}}

      rows = %{
        "shaped" => [["m", axes], ["e", []], ["t", tl(axes)]],
        "at" => [[inner], [{:canonical, "f"}], [{:nowhere}]],
        "plain" => [[1, "x"]]
      }

      assert {:ok, encoded} = Values.encode(rows, boundary)

      # An input with no value column is answered as given, and an input
      # is found whatever the case of its name.
      assert encoded["plain"] == [[1, "x"]]

      assert encoded["shaped"] == [
               ["m", id.(axes, "axes")],
               ["e", 0],
               ["t", id.(tl(axes), "axes")]
             ]

      assert encoded["at"] == [
               [id.(inner, "Context")],
               [id.({:canonical, "f"}, "Context")],
               [id.({:nowhere}, "Context")]
             ]

      # Each value once: the tail two rows share, and the value two
      # values hold. A record is laid flat, and the empty list is no row.
      assert encoded["axes__cons__given"] ==
               Enum.sort([
                 [id.(axes, "axes"), 2, id.(["n"], "factors"), "rows", id.(tl(axes), "axes")],
                 [id.(tl(axes), "axes"), 3, 0, "cols", 0]
               ])

      assert encoded["factors__cons__given"] == [[id.(["n"], "factors"), "n", 0]]
      assert encoded["context__canonical__given"] == [[id.({:canonical, "f"}, "Context"), "f"]]

      assert encoded["context__called__given"] ==
               [[id.(inner, "Context"), "s", id.({:canonical, "f"}, "Context")]]

      assert encoded["context__nowhere__given"] == [[id.({:nowhere}, "Context")]]

      # What `decode/2` reads back is what was given.
      back = %{
        boundary
        | outputs: %{"shaped" => {"shaped", [:symbol, {:named, "axes"}]}},
          constructors: %{
            "axes" => [
              %{constructor: hd(Schema.constructors(schema, "axes")), relation: "axes__cons"}
            ],
            "factors" => [
              %{
                constructor: hd(Schema.constructors(schema, "factors")),
                relation: "factors__cons"
              }
            ]
          }
      }

      held = %{
        "shaped" => encoded["shaped"],
        "axes__cons" => encoded["axes__cons__given"],
        "factors__cons" => encoded["factors__cons__given"]
      }

      assert Values.decode(held, back) == {:ok, %{"shaped" => Enum.sort(rows["shaped"])}}
    end

    test "gives every constructor's input its rows, where no value is of it", %{
      boundary: boundary
    } do
      assert {:ok, encoded} = Values.encode(%{"at" => [], "shaped" => []}, boundary)

      for relation <- Map.values(boundary.given), do: assert(encoded[relation] == [])
    end

    test "leaves out an input no output depends on, and its values", %{boundary: boundary} do
      assert {:ok, encoded} = Values.encode(%{"unread" => [[{:canonical, "f"}]]}, boundary)
      refute is_map_key(encoded, "unread")
      assert encoded["context__canonical__given"] == []
    end

    test "computes ids with the boundary's salt and bits, and keeps two values of one id", %{
      boundary: boundary,
      schema: schema
    } do
      narrow = %{boundary | salt: 5, bits: 1}
      values = for name <- ~w[a b c], do: {:canonical, name}

      assert {:ok, encoded} = Values.encode(%{"at" => Enum.map(values, &[&1])}, narrow)

      ids =
        for value <- values,
            do: Values.id(value, Values.type(schema, "Context", salt: 5, bits: 1))

      assert Enum.map(encoded["at"], &hd/1) == ids
      # Three values under two ids at most: every one has its row.
      assert length(encoded["context__canonical__given"]) == 3
    end

    test "answers the same for a value met again, with its id kept or computed anew", %{
      boundary: boundary,
      schema: schema
    } do
      id = fn value, type -> Values.id(value, Values.type(schema, type)) end
      inner = {:called, "s", {:canonical, "f"}}
      outer = {:called, "t", inner}
      axes = [{{2, ["n"]}, "rows"}, {{3, []}, "cols"}]

      # A value alone, inside another, and after the one that holds it;
      # a list, its own tail, and the same list in another relation's row.
      rows = %{
        "at" => [[{:canonical, "f"}], [outer], [inner], [outer], [{:canonical, "f"}]],
        "shaped" => [["m", axes], ["t", tl(axes)], ["again", axes]]
      }

      assert {:ok, encoded} = Values.encode(rows, boundary)
      assert Values.encode(rows, boundary, memo: false) == {:ok, encoded}

      assert Enum.map(encoded["at"], &hd/1) ==
               Enum.map(
                 [{:canonical, "f"}, outer, inner, outer, {:canonical, "f"}],
                 &id.(&1, "Context")
               )

      # One row for each different value, however often it stands.
      assert length(encoded["context__canonical__given"]) == 1
      assert length(encoded["context__called__given"]) == 2
      assert length(encoded["axes__cons__given"]) == 2
    end

    test "answers the bound for a list longer than its type's" do
      program = Herbrand.Link.link!(Herbrand.Conformance.Bounds.GivenWalk)
      boundary = Herbrand.Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).boundary

      assert {:ok, %{"from" => [["a", id]], "names__cons__given" => [_, _, _]}} =
               Values.encode(%{"from" => [["a", ["x", "y", "z"]]]}, boundary)

      assert Values.length_of(id) == 3

      assert Values.encode(%{"from" => [["a", ["w", "x", "y", "z"]]]}, boundary) ==
               {:bound, "names"}

      # The same with each id computed anew, and where the list that is
      # too long is met after its own tail, which is not.
      late = %{"from" => [["a", ["x", "y", "z"]], ["b", ["w", "x", "y", "z"]]]}
      assert Values.encode(late, boundary) == {:bound, "names"}
      assert Values.encode(late, boundary, memo: false) == {:bound, "names"}
    end

    test "refuses a term that is no value of its column's type", %{boundary: boundary} do
      assert_raise ArgumentError, ~r/no value of/, fn ->
        Values.encode(%{"at" => [[{:unknown, 1}]]}, boundary)
      end
    end
  end

  describe "souffle/1" do
    test "spells a value as Soufflé prints one" do
      assert Herbrand.Souffle.print({:called, "s", {:canonical, "f"}}) ==
               "$Called(s, $Canonical(f))"

      assert Herbrand.Souffle.print({:nowhere}) == "$Nowhere"
      assert Herbrand.Souffle.print([]) == "nil"
      assert Herbrand.Souffle.print(["a", "b"]) == "[a, [b, nil]]"
      assert Herbrand.Souffle.print({2, []}) == "[2, nil]"
      assert Herbrand.Souffle.print([{{2, ["n"]}, "rows"}]) == "[[2, [n, nil]], rows, nil]"
      assert Herbrand.Souffle.print({:integer, -3}) == "$Integer(-3)"
      assert Herbrand.Souffle.print({:some_thing, [{:nowhere}]}) == "$SomeThing([$Nowhere, nil])"
    end
  end

  describe "souffle/4" do
    # The Nx tensor package's types, in part: a list whose cell holds its
    # element's fields, and a list of a record that has a name.
    setup do
      alias Herbrand.IR.TypeDecl
      named = &{:named, &1}

      schema =
        Herbrand.Values.Schema.new([
          %TypeDecl{name: "factors", kind: :alias, type: {:list, :symbol, nil}},
          %TypeDecl{
            name: "size",
            kind: :alias,
            type: {:tuple, [{"coefficient", :int32}, {"factors", named.("factors")}]}
          },
          %TypeDecl{
            name: "axes",
            kind: :alias,
            type: {:list, {:tuple, [{"size", named.("size")}, {"name", :symbol}]}, nil}
          },
          %TypeDecl{
            name: "tensor",
            kind: :alias,
            type: {:tuple, [{"vectorized", named.("axes")}, {"axes", named.("axes")}]}
          },
          %TypeDecl{name: "tensors", kind: :alias, type: {:list, named.("tensor"), nil}},
          %TypeDecl{
            name: "value",
            kind: :alias,
            type:
              {:union,
               [
                 {"tensor", [{"tensor", named.("tensor")}]},
                 {"plain_number", [{"value", :int32}]},
                 {"nothing", []}
               ]}
          }
        ])

      %{schema: schema, named: named}
    end

    test "lays a record written in a list's declaration in the cell", %{schema: s, named: named} do
      axes = [{{2, ["n"]}, "rows"}, {{3, []}, "nil"}]

      assert Herbrand.Souffle.print(axes, named.("axes"), s) ==
               "[[2, [n, nil]], rows, [[3, nil], nil, nil]]"

      assert Herbrand.Souffle.print([], named.("axes"), s) == "nil"
    end

    test "holds a named record whole in its list's cell", %{schema: s, named: named} do
      tensor = {[], [{{2, []}, "rows"}]}
      assert Herbrand.Souffle.print(tensor, named.("tensor"), s) == "[nil, [[2, nil], rows, nil]]"

      assert Herbrand.Souffle.print([tensor, {[], []}], named.("tensors"), s) ==
               "[[nil, [[2, nil], rows, nil]], [[nil, nil], nil]]"

      # Read without its type, the cell is laid flat, which is not what Soufflé prints.
      assert Herbrand.Souffle.print([tensor]) == "[nil, [[2, nil], rows, nil], nil]"
    end

    test "names a constructor as Soufflé does", %{schema: s, named: named} do
      value = named.("value")
      assert Herbrand.Souffle.print({:tensor, {[], []}}, value, s) == "$Tensor([nil, nil])"
      assert Herbrand.Souffle.print({:nothing}, value, s) == "$Nothing"
      assert Herbrand.Souffle.print({:plain_number, -3}, value, s) == "$PlainNumber(-3)"

      assert Herbrand.Souffle.print({:plain_number, -3}, value, s, %{"plain_number" => "Number"}) ==
               "$Number(-3)"
    end
  end
end
