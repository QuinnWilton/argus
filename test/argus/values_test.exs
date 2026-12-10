defmodule Argus.ValuesTest do
  @moduledoc """
  `Argus.Values`: a producer's values as the ids and given rows a
  lowered program reads, held to Herbrand's own encoding of the same
  values (`Herbrand.Values.encode/2`), and read back.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Test.Values.Extractor
  alias Argus.Values

  doctest Argus.Values

  defmodule Copies do
    @moduledoc "A program that reads both of the extractor's relations."
    use Herbrand.Rules

    include Argus.Test.Values.Facts

    relation calls(caller: func_id, target: target)
    output calls
    relation idles(func: func_id, target: target)
    output idles

    rule calls(f, t), do: value_call(f, t)
    rule idles(f, t), do: value_idle(f, t)
  end

  defp boundary do
    {:ok, prepared} =
      Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(Herbrand.Link.link!(Copies)))

    prepared.boundary
  end

  defp func, do: member_of(["M:f/0", "M:g/1", "N:h/2"])
  defp text, do: member_of(["a", "b", "", "tab\there", "ünï"])

  defp callee do
    one_of([
      map(tuple({text(), text(), integer(0..3)}), fn {m, n, a} -> {:known, m, n, a} end),
      map(text(), &{:erlang, &1})
    ])
  end

  defp target do
    one_of([
      map(tuple({text(), callee()}), fn {site, callee} -> {:aimed, site, callee} end),
      constant({:idle})
    ])
  end

  defp rows, do: list_of(map(tuple({func(), target()}), &Tuple.to_list/1), max_length: 6)

  # Rows by relation as sets of text rows, the empty ones left out.
  defp sets(rows) do
    for {name, rows} <- rows, rows != [], into: %{} do
      {to_string(name), rows |> Enum.map(&Herbrand.FlowLog.text/1) |> MapSet.new()}
    end
  end

  defmodule Returned do
    @moduledoc "A program that reads a relation of the schema's that holds a `source`."
    use Herbrand.Rules

    include Argus.Rules.Layer2

    relation returned(func: func_id, source: source)
    output returned

    rule returned(f, s), do: return_var(f, s)
  end

  # Each constructor a lowered program is given rows of: its type and
  # name, and the given relation's name and width.
  defp given(%Herbrand.Values.Boundary{} = boundary) do
    for {constructor, relation} <- boundary.given, into: %{} do
      width = 1 + length(Herbrand.Values.Schema.columns(boundary.schema, constructor))
      {{constructor.type, constructor.name}, {relation, width}}
    end
  end

  defp given(types) do
    for %{name: name, type: type, constructor: constructor, columns: columns} <-
          Values.given(types),
        into: %{} do
      {{to_string(type), to_string(constructor)}, {to_string(name), length(columns)}}
    end
  end

  test "a constructor's given relation is named and laid out as the lowering reads it" do
    declared = Values.declared([Extractor])

    # A program is given the constructors of the types its inputs hold:
    # the extractor's two for one that reads the extractor's relations,
    # the schema's `source` for one that reads a relation with a column
    # of it, with the `object` a source may hold.
    theirs = given(boundary())

    {:ok, returned} =
      Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(Herbrand.Link.link!(Returned)))

    sources = given(returned.boundary)

    # A function is a value of the schema's `func_id`, which every one of
    # these relations has a column of: its one constructor is given too.
    function = given(Enum.filter(Argus.Schema.types(), &(&1.name == :func_id)))
    assert Map.keys(function) == [{"func_id", "mfa"}]

    # The rules declare one type more than the extractor, which no fact holds.
    extractors = Map.drop(theirs, [{"hop", "direct"}, {"hop", "from"}])
    assert extractors == Map.merge(given(Extractor.declarations().types), function)
    assert map_size(extractors) == 4 + map_size(function)

    assert sources ==
             given(Enum.filter(Argus.Schema.types(), &(&1.name in [:source, :func_id, :object])))

    assert Enum.all?(
             Map.keys(sources),
             &match?({type, _constructor} when type in ["source", "func_id", "object"], &1)
           )

    # What a run with the extractor declares is the extractor's with the schema's.
    assert given(declared.types) == Map.merge(extractors, given(Argus.Schema.types()))

    assert map_size(given(declared.types)) ==
             map_size(extractors) - map_size(function) + map_size(given(Argus.Schema.types()))
  end

  property "ids and given rows are those Herbrand computes for the same values" do
    declared = Values.declared([Extractor])

    boundary = boundary()

    check all(calls <- rows(), idles <- rows()) do
      # Herbrand is handed a function as the value, which the host
      # holds as its ID.
      valued = fn rows -> for [func, target] <- rows, do: [Values.function(func), target] end

      {:ok, theirs} =
        Herbrand.Values.encode(
          %{"value_call" => valued.(calls), "value_idle" => valued.(idles)},
          boundary
        )

      ours = Values.encode(%{value_call: calls, value_idle: idles}, declared)

      assert sets(ours) == sets(theirs)

      for {_relation, rows} <- ours, row <- rows, column <- row, do: assert(is_binary(column))
    end
  end

  property "rows read back hold the values that were handed" do
    declared = Values.declared([Extractor])

    check all(calls <- rows(), idles <- rows(), max_runs: Argus.Test.Runs.runs(50)) do
      facts = %{value_call: calls, value_idle: idles, other: [["kept", "as it is"]]}
      encoded = Values.encode(facts, declared)
      assert Values.decode(encoded, declared) == facts

      assert Map.fetch!(encoded, :other) == [["kept", "as it is"]]
    end
  end

  describe "a column of a closed type" do
    # A relation with a closed column, a row of it whose closed columns
    # hold members, and one of those columns to write a word into.
    defp closed_row do
      gen all(
            {relation, held} <- member_of(Enum.sort(Argus.Schema.closed_columns())),
            {:ok, columns} = Argus.Schema.columns(relation),
            words <-
              fixed_list(
                Enum.map(held, fn {_at, _column, _type, members} -> member_of(members) end)
              ),
            others <- fixed_list(Enum.map(columns, fn {_name, kind} -> cell(kind) end)),
            {at, column, type, members} <- member_of(held)
          ) do
        row =
          held
          |> Enum.zip(words)
          |> Enum.reduce(others, fn {{at, _column, _type, _members}, word}, row ->
            List.replace_at(row, at, word)
          end)

        %{relation: relation, row: row, at: at, column: column, type: type, members: members}
      end
    end

    # A word that is none of `members`: near one of them, or any text.
    defp stranger(members) do
      near =
        gen all(member <- member_of(members), how <- member_of([:upcase, :suffix, :prefix, :cut])) do
          case how do
            :upcase -> String.upcase(member)
            :suffix -> member <> "s"
            :prefix -> ":" <> member
            :cut -> String.slice(member, 0..-2//1)
          end
        end

      filter(one_of([near, string(:printable, max_length: 8)]), &(&1 not in members))
    end

    # No relation here has a column of a value's type to this run.
    @no_values %{types: %{}, columns: %{}}

    property "holds a member, and refuses any other word with the relation, the column and the word" do
      check all(
              %{relation: relation, row: row} = made <- closed_row(),
              word <- stranger(made.members)
            ) do
        # A number's column holds the integer, which is spelled.
        spelled = Enum.map(row, &if(is_integer(&1), do: Integer.to_string(&1), else: &1))

        assert Values.encode(%{relation => [row, row]}, @no_values) == %{
                 relation => [spelled, spelled]
               }

        wrong = List.replace_at(row, made.at, word)

        error =
          assert_raise ArgumentError, fn ->
            Values.encode(%{relation => [row, wrong]}, @no_values)
          end

        message = Exception.message(error)
        assert message =~ "#{inspect(word)} is no member of the closed type #{made.type}"
        assert message =~ "the column #{made.column} of the relation #{relation}"
        assert message =~ inspect(wrong, limit: :infinity)
        for member <- made.members, do: assert(message =~ inspect(member))
      end
    end

    test "is declared for every closed type, and the rules hold the same members" do
      closed = Argus.Schema.closed()
      assert closed != []

      used =
        for {_relation, held} <- Argus.Schema.closed_columns(),
            {_at, _column, type, members} <- held,
            uniq: true,
            do: {type, members}

      assert Enum.sort(used) ==
               Enum.sort(for %{name: name, members: members} <- closed, do: {name, members})

      declared =
        for %Herbrand.IR.TypeDecl{name: name, members: members} when is_list(members) <-
              Herbrand.Link.link!(Argus.Rules.Types).statements,
            into: %{},
            do: {name, members}

      for %{name: name, members: members} <- closed do
        assert Map.fetch(declared, Atom.to_string(name)) == {:ok, members}
      end
    end
  end

  describe "a column of a number" do
    # A relation of the schema's with a column of a number and none of a
    # value or a closed type, a row of it, and one of its numbers' places.
    defp numbered_row do
      plain =
        for {relation, fields} <- Enum.sort(Argus.Schema.numeric()),
            not is_map_key(Argus.Schema.valued(), relation),
            not is_map_key(Argus.Schema.closed_columns(), relation),
            do: {relation, fields}

      gen all(
            {relation, fields} <- member_of(plain),
            row <- fixed_list(Enum.map(fields, fn {_name, kind} -> cell(kind) end)),
            {{column, kind}, at} <-
              member_of(
                for {{_, kind}, _} = numbered <- Enum.with_index(fields),
                    kind in [:number, :int64, :label],
                    do: numbered
              )
          ) do
        %{relation: relation, fields: fields, row: row, at: at, column: column, kind: kind}
      end
    end

    defp cell(:number), do: integer(-0x80000000..0x7FFFFFFF)
    defp cell(:label), do: integer(0..0x7FFFFFFF)
    defp cell(:int64), do: integer(-0x8000000000000000..0x7FFFFFFFFFFFFFFF)
    defp cell(_text), do: string(:alphanumeric, max_length: 6)

    # Past the kind's range, on either side.
    defp outside(:number), do: one_of([constant(-0x80000001), constant(0x80000000)])
    defp outside(:label), do: one_of([constant(-1), constant(0x80000000)])

    defp outside(:int64),
      do: one_of([constant(-0x8000000000000001), constant(0x8000000000000000)])

    property "holds the integer, spelled in decimal, and refuses its digits and any integer past its range" do
      declared = Values.declared()

      check all(
              %{relation: relation, row: row, at: at} = made <- numbered_row(),
              far <- outside(made.kind)
            ) do
        spelled =
          Enum.map(row, fn
            cell when is_integer(cell) -> Integer.to_string(cell)
            cell -> cell
          end)

        assert Values.encode(%{relation => [row]}, declared) == %{relation => [spelled]}

        for wrong <- [
              List.replace_at(row, at, Enum.at(spelled, at)),
              List.replace_at(row, at, far)
            ] do
          error =
            assert_raise ArgumentError, fn ->
              Values.encode(%{relation => [row, wrong]}, declared)
            end

          message = Exception.message(error)

          assert message =~
                   "the column #{made.column} of the relation #{relation} holds a #{made.kind}"

          assert message =~ inspect(wrong, limit: :infinity)
        end
      end
    end

    test "inside a value is held to the same range" do
      declared = Values.declared([Extractor])
      far = {:aimed, "M:f/0#1", {:known, "M", "g", 0x80000000}}

      assert_raise ArgumentError, ~r/2147483648 is no number/, fn ->
        Values.encode(%{value_call: [["M:f/0", far]]}, declared)
      end
    end
  end

  test "a module is handed as the text an extractor writes, and read back as it" do
    types = Map.new(Argus.Schema.types(), &{&1.name, &1})
    declared = %{types: types, columns: %{asks: [site: :symbol, server: {:value, :module}]}}

    facts = %{
      asks: [
        ["a", "Demo.Server"],
        ["b", ":gen_server"],
        ["c", "via:Demo.Registry"],
        ["d", "dynamic"],
        ["e", "Demo.Server"]
      ]
    }

    encoded = Values.encode(facts, declared)

    # A fact file holds ids: one for each different module, the same for
    # the same, and each constructor's rows beside them.
    ids = for [_site, id] <- encoded.asks, do: id
    assert Enum.all?(ids, &(&1 =~ ~r/^[0-9]+$/))
    assert length(Enum.uniq(ids)) == 4
    assert Enum.at(ids, 0) == Enum.at(ids, 4)

    assert encoded.module__mod__given |> Enum.map(&Enum.at(&1, 1)) |> Enum.sort() ==
             [":gen_server", "Demo.Server"]

    assert [[_, "Demo.Registry"]] = encoded.module__via_registry__given
    assert [[_]] = encoded.module__dynamic__given

    # A reader of rows is given the text again.
    assert Values.decode(encoded, declared).asks == facts.asks

    # What a process runs is text in the same way: a function's ID, a
    # module, or the word.
    started = %{types: types, columns: %{starts: [site: :symbol, runs: {:value, :runs}]}}
    starts = %{starts: [["a", "Demo:loop/1"], ["b", "Demo.Server"], ["c", "dynamic"]]}
    held = Values.encode(starts, started)

    assert [[_, function]] = held.runs__function__given
    assert [[^function, "Demo", "loop", "1"]] = held.func_id__mfa__given
    assert [[_, "Demo.Server"]] = held.runs__module__given
    assert [[_]] = held.runs__dynamic__given
    assert Values.decode(held, started).starts == starts.starts

    # The value itself is accepted where a producer hands one.
    assert Values.encode(%{asks: [["d", {:dynamic}]]}, declared).asks ==
             Values.encode(%{asks: [["d", "dynamic"]]}, declared).asks
  end

  test "an object is handed as the name an extractor writes, and read back as it" do
    types = Map.new(Argus.Schema.types(), &{&1.name, &1})

    declared = %{
      types: types,
      columns: %{
        holds: [site: :symbol, object: {:value, :object}],
        comes: [site: :symbol, source: {:value, :source}]
      }
    }

    facts = %{
      holds: [
        ["a", "Demo:run/1#3"],
        ["b", "Demo:run/1#3/0.pair(Demo:run/1#2).1"],
        ["c", "server Demo:run/1#3"],
        ["d", "table Demo:run/1#3"],
        ["e", "Demo:run/1#3"]
      ],
      comes: [
        ["a", {:term, "Demo:run/1#3"}],
        ["b", {:process, "agent Demo:run/1#9"}],
        ["c", {:table, "table Demo:run/1#3"}],
        ["d", {:param, 0}]
      ]
    }

    encoded = Values.encode(facts, declared)

    # A fact file holds ids, the same for the same object, and each
    # constructor's rows beside them: a term by its instruction, a part
    # of a call's result by the instruction and its path, a process by
    # its kind, a table.
    ids = for [_site, id] <- encoded.holds, do: id
    assert Enum.all?(ids, &(&1 =~ ~r/^[0-9]+$/))
    assert length(Enum.uniq(ids)) == 4
    assert Enum.at(ids, 0) == Enum.at(ids, 4)

    assert [[term, "Demo:run/1#3"]] = encoded.object__alloc__given
    assert term == Enum.at(ids, 0)

    assert [[_, "Demo:run/1#3", "0.pair(Demo:run/1#2).1"]] = encoded.object__part__given

    assert encoded.object__started__given |> Enum.map(&tl/1) |> Enum.sort() ==
             [["agent", "Demo:run/1#9"], ["server", "Demo:run/1#3"]]

    assert [[table, "Demo:run/1#3"]] = encoded.object__ets__given

    # A source that holds an object holds its id: the same object.
    assert [[_, ^term]] = encoded.source__term__given
    assert [[_, ^table]] = encoded.source__table__given

    # A reader of rows is given the names again, inside a source too.
    decoded = Values.decode(encoded, declared)
    assert decoded.holds == facts.holds
    assert decoded.comes == facts.comes

    # An object a rule builds is handed as its value, and read back as
    # the name the rules always gave it.
    built = %{
      holds: [
        ["a", {:kept, "Demo:run/1#4"}],
        ["b", {:kept_result, "Demo:run/1#4"}],
        ["c", {:built, "Demo:run/1#4", "Demo:new/0#1"}],
        ["d", {:pair, {:alloc, "Demo:new/0#1"}}],
        ["e", {:outside, "Other:start_link/1"}],
        ["f", {:child, "Demo.Sup", 0}]
      ]
    }

    assert Values.decode(Values.encode(built, declared), declared).holds == [
             ["a", "start Demo:run/1#4"],
             ["b", "result Demo:run/1#4"],
             ["c", "built Demo:run/1#4 Demo:new/0#1"],
             ["d", "pair Demo:new/0#1"],
             ["e", "outside Other:start_link/1"],
             ["f", "child Demo.Sup#0"]
           ]

    # The value itself is accepted where a producer hands one.
    assert Values.encode(%{holds: [["c", {:started, "server", "Demo:run/1#3"}]]}, declared).holds ==
             Values.encode(%{holds: [["c", "server Demo:run/1#3"]]}, declared).holds
  end

  test "an object's name is read only as an extractor writes one" do
    # A path's steps may name other terms: the instruction is the
    # shortest beginning of the name that is one.
    assert Values.spelled(:object, "Demo:run/1#3/0.base(Demo:run/1#2/1)") ==
             {:part, "Demo:run/1#3", "0.base(Demo:run/1#2/1)"}

    # A function's name may hold a space, a slash and a hash.
    assert Values.spelled(:object, ~s(Demo:a b/1#3)) == {:alloc, "Demo:a b/1#3"}
    assert Values.spelled(:object, ~s(spawn Demo:a b/1#3)) == {:started, "spawn", "Demo:a b/1#3"}

    # The names the rules give their own objects are not read back: an
    # instruction's ID may hold a space, so `built <call> <object>` has
    # no one reading. Nor is text that names nothing.
    for name <- [
          "start Demo:run/1#3",
          "result Demo:run/1#3",
          "pair Demo:run/1#3",
          "built Demo:run/1#3 Demo:new/0#1",
          "outside Demo:run/1",
          "child Demo.Sup#0",
          "table Demo",
          "server Srv",
          "Demo:run/1#3/",
          "o1",
          ""
        ] do
      assert_raise ArgumentError, ~r/is no object's name as an extractor writes one/, fn ->
        Values.spelled(:object, name)
      end
    end

    # A function's name may hold a slash and a number sign, so this is
    # an instruction of `run/1#3/0.Demo:new/0` and a part of what the
    # call at `Demo:run/1#3` builds. Neither is chosen for the writer.
    both = "Demo:run/1#3/0.Demo:new/0#2"
    assert {:ok, %Argus.InstrId{}} = Argus.InstrId.parse(both)
    assert_raise ArgumentError, fn -> Values.spelled(:object, both) end

    # Handed as the value, either is itself.
    for value <- [{:alloc, both}, {:part, "Demo:run/1#3", "0.Demo:new/0#2"}] do
      assert Values.spelling(:object, value) == both
    end

    # So a producer that writes such a name fails by it.
    types = Map.new(Argus.Schema.types(), &{&1.name, &1})
    declared = %{types: types, columns: %{holds: [site: :symbol, object: {:value, :object}]}}

    assert_raise ArgumentError, ~r/"o1" is no object's name/, fn ->
      Values.encode(%{holds: [["a", "o1"]]}, declared)
    end
  end

  test "a value's id does not depend on the rows around it" do
    declared = Values.declared([Extractor])
    value = {:aimed, "M:f/0#1", {:known, "M", "g", 1}}

    [[_, id]] = Values.encode(%{value_call: [["M:f/0", value]]}, declared).value_call
    assert id == Integer.to_string(Values.id(value, :target, declared))
    # The id's low bit says which of the type's two constructors the
    # value is of.
    assert rem(Values.id(value, :target, declared), 2) == 0
    assert rem(Values.id({:idle}, :target, declared), 2) == 1
  end

  test "a term that is no value of its column's type is refused, naming it" do
    declared = Values.declared([Extractor])

    assert_raise ArgumentError, ~r/is no value of the type target/, fn ->
      Values.encode(%{value_call: [["M:f/0", "M:f/0#1"]]}, declared)
    end

    assert_raise ArgumentError, ~r/"1" is no number/, fn ->
      Values.encode(%{value_call: [["M:f/0", {:aimed, "s", {:known, "M", "g", "1"}}]]}, declared)
    end

    assert_raise ArgumentError, ~r/expects 2 fields/, fn ->
      Values.encode(%{value_call: [["M:f/0"]]}, declared)
    end

    assert_raise ArgumentError, ~r/has no given row/, fn ->
      Values.decode(%{value_call: [["M:f/0", "12"]]}, declared)
    end
  end

  test "a value of a constructor its type does not declare is refused with an error of its own" do
    declared = Values.declared([Extractor])

    # A name the type has no constructor of, in a value inside the column's.
    row = ["M:f/0", {:aimed, "s", {:unknown}}]

    error =
      assert_raise Values.ConstructorError, fn ->
        Values.encode(%{value_call: [row]}, declared)
      end

    assert %{relation: :value_call, column: :target, row: ^row} = error
    assert %{type: :callee, value: {:unknown}} = error
    assert {:known, 3} in error.declared

    # The constructor with another number of fields, and one misspelt.
    for value <- [{:aimed, "s"}, {:aimd, "s", {:known, "M", "g", 1}}] do
      error =
        assert_raise Values.ConstructorError, fn ->
          Values.encode(%{value_call: [["M:f/0", value]]}, declared)
        end

      assert %{relation: :value_call, column: :target, type: :target, value: ^value} = error
    end

    # Asked for alone, the value has no row to name.
    assert_raise Values.ConstructorError, fn -> Values.id({:unknown}, :callee, declared) end
  end

  test "a row of another width than its relation's is refused when read, as when written" do
    declared = Values.declared([Extractor])
    value = {:aimed, "M:f/0#1", {:known, "M", "g", 1}}
    encoded = Values.encode(%{value_call: [["M:f/0", value]]}, declared)
    [[func, id]] = encoded.value_call

    assert %{value_call: [["M:f/0", ^value]]} = Values.decode(encoded, declared)

    # Read column by column, the short row would lose its value and the
    # long one would pass for a row of the relation.
    for row <- [[func], [func, id, "more"]] do
      assert_raise ArgumentError, fn ->
        Values.decode(%{encoded | value_call: [row]}, declared)
      end
    end
  end

  defmodule Apart do
    @moduledoc false
    def declarations do
      %{types: [%{name: :callee, constructors: [%{name: :known, fields: [mod: :symbol]}]}]}
    end
  end

  defmodule Shipped do
    @moduledoc false
    def declarations, do: %{relations: [%{name: :remote_call, fields: [id: :instr_id]}]}
  end

  defmodule Undeclared do
    @moduledoc false
    def declarations, do: %{relations: [%{name: :loose, fields: [x: {:value, :nothing}]}]}
  end

  test "declarations that cannot stand together are refused" do
    assert_raise ArgumentError, ~r/callee is declared twice, apart/, fn ->
      Values.declared([Extractor, Apart])
    end

    assert_raise ArgumentError, ~r/remote_call is the schema's/, fn ->
      Values.declared([Shipped])
    end

    assert_raise ArgumentError, ~r/type nothing, which is not declared/, fn ->
      Values.declared([Undeclared])
    end
  end

  test "the valued relations and the given relations follow the schema" do
    all_valued = Argus.Schema.valued()

    # Both sorts are there: a relation that holds a union beside its
    # functions, and one that holds functions alone.
    union? = fn columns ->
      Enum.any?(columns, fn {_field, kind} ->
        match?({:value, type} when type != :func_id, kind)
      end)
    end

    assert Enum.any?(all_valued, fn {_relation, columns} -> union?.(columns) end)
    assert Enum.any?(all_valued, fn {_relation, columns} -> not union?.(columns) end)

    # Every type a column names is one the schema declares.
    types = Map.new(Argus.Schema.types(), &{&1.name, &1.constructors})

    for {relation, columns} <- all_valued, {field, {:value, type}} <- columns do
      assert is_map_key(types, type), "#{relation}.#{field} is of the undeclared type #{type}"
    end

    # So a run with no extractor of a caller's own holds values, and its
    # facts a given relation for each constructor.
    declared = Values.declared()
    assert Values.any?(declared)
    assert declared.columns == all_valued
    assert Enum.sort(Map.keys(declared.types)) == Enum.sort(Map.keys(types))

    # A given relation for each constructor of each type, in order of the
    # types' names.
    assert Enum.map(Values.given(declared.types), & &1.name) ==
             for(
               {type, constructors} <- Enum.sort(types),
               %{name: constructor} <- constructors,
               do: :"#{type}__#{constructor}__given"
             )

    assert Values.any?(Values.declared([Extractor]))
  end
end
