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
    test "is the hash of the constructor's tag and its fields, an inner value by its id" do
      context = Values.type(@program, "Context")
      inner = Values.hash(["Context.canonical", "f"])

      assert Values.id({:canonical, "f"}, context) == inner

      assert Values.id({:called, "s", {:canonical, "f"}}, context) ==
               Values.hash(["Context.called", "s", inner])

      assert Values.id({:nowhere}, context) == Values.hash(["Context.nowhere"])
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

      assert Values.id({:canonical, "f"}, salted) == Values.hash([3, "Context.canonical", "f"])
      assert Values.id({:canonical, "f"}, salted) != Values.id({:canonical, "f"}, plain)

      assert Values.id({:canonical, "f"}, narrow) ==
               rem(Values.id({:canonical, "f"}, plain), 16)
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

  describe "souffle/1" do
    test "spells a value as Soufflé prints one" do
      assert Values.souffle({:called, "s", {:canonical, "f"}}) == "$Called(s, $Canonical(f))"
      assert Values.souffle({:nowhere}) == "$Nowhere"
      assert Values.souffle([]) == "nil"
      assert Values.souffle(["a", "b"]) == "[a, [b, nil]]"
      assert Values.souffle({2, []}) == "[2, nil]"
      assert Values.souffle([{{2, ["n"]}, "rows"}]) == "[[2, [n, nil]], rows, nil]"
      assert Values.souffle({:integer, -3}) == "$Integer(-3)"
      assert Values.souffle({:some_thing, [{:nowhere}]}) == "$SomeThing([$Nowhere, nil])"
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

      assert Values.souffle(axes, named.("axes"), s) ==
               "[[2, [n, nil]], rows, [[3, nil], nil, nil]]"

      assert Values.souffle([], named.("axes"), s) == "nil"
    end

    test "holds a named record whole in its list's cell", %{schema: s, named: named} do
      tensor = {[], [{{2, []}, "rows"}]}
      assert Values.souffle(tensor, named.("tensor"), s) == "[nil, [[2, nil], rows, nil]]"

      assert Values.souffle([tensor, {[], []}], named.("tensors"), s) ==
               "[[nil, [[2, nil], rows, nil]], [[nil, nil], nil]]"

      # Read without its type, the cell is laid flat, which is not what Soufflé prints.
      assert Values.souffle([tensor]) == "[nil, [[2, nil], rows, nil], nil]"
    end

    test "names a constructor as Soufflé does", %{schema: s, named: named} do
      value = named.("value")
      assert Values.souffle({:tensor, {[], []}}, value, s) == "$Tensor([nil, nil])"
      assert Values.souffle({:nothing}, value, s) == "$Nothing"
      assert Values.souffle({:plain_number, -3}, value, s) == "$PlainNumber(-3)"

      assert Values.souffle({:plain_number, -3}, value, s, %{"plain_number" => "Number"}) ==
               "$Number(-3)"
    end
  end
end
