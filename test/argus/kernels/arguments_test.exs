defmodule Argus.Kernels.ArgumentsTest do
  @moduledoc """
  The arguments kernel (`Argus.Kernels.Arguments`): what its rows say of
  a module written for it, the contract it is under, and, over real
  modules, that its rows hold together: an argument is at most one of a
  term, a parameter and a call's result, and every term a row names is
  taken apart by the rows that should.
  """

  use ExUnit.Case, async: true

  alias Argus.Kernels.Arguments
  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript

  @modules [
    Argus.Tsv,
    Argus.InstrId,
    Argus.Test.Fixtures.ClosureModule,
    Argus.Test.Fixtures.MyGenServer,
    Logger.Formatter,
    GenServer,
    :gen_server,
    :lists
  ]

  defp disassembled(module) do
    {:ok, [path]} = Disassemble.resolve_paths([module])
    {:ok, data} = Disassemble.disassemble_path(path)
    data
  end

  # Every function's rows, merged by relation.
  defp rows(data) do
    Enum.reduce(data.functions, %{}, fn function, all ->
      Map.merge(all, Arguments.rows(data.module, function), fn _relation, a, b -> a ++ b end)
    end)
  end

  setup_all do
    [{_module, beam}] =
      Code.compile_string("""
      defmodule Argus.Kernels.ArgumentsTest.Calls do
        def term(pid), do: GenServer.call(pid, {:get, 1}, :infinity)
        def built(x), do: helper([x, :b], 3.5)
        def result(n), do: Enum.count(Enum.to_list(n))
        def improper, do: helper({["a" | "b"]}, &String.to_atom/1)
        def applied(mod, socket), do: mod.setopts(socket, active: :once)
        def joined(flag), do: helper(if(flag, do: [:a], else: [:b]), 9_999_999_999_999_999_999_999)
        def agreed(a, b, flag), do: helper(if(flag, do: [a], else: [b]), 0)
        def field(%{ref: ref}), do: helper(ref, 1)
        def element(record), do: helper(elem(record, 1), 2)
        def tuple(a, %{table: table}), do: helper({:users, a}, {table, 7, a})

        def row_key(table) do
          case :ets.lookup(table, :config) do
            [{key, _value}] -> helper(key, 3)
            _none -> nil
          end
        end

        def text, do: helper("#{String.duplicate("long ", 30)}", 4)
        def helper(x, y), do: {x, y}
      end
      """)

    {:ok, data} = Disassemble.disassemble_path(beam)
    %{data: data, rows: rows(data)}
  end

  # The rows of one relation for the calls of one function, less the
  # instruction: `{pos, ...}`.
  defp of(rows, relation, function) do
    for row <- Map.get(rows, relation, []),
        [id | rest] = Tuple.to_list(row),
        String.contains?(id, ":#{function}#"),
        do: List.to_tuple(rest)
  end

  describe "the contract" do
    test "a function-grained kernel over reaching definitions that reads the row reads" do
      assert Arguments.grain() == :function
      assert Arguments.requires() == [Argus.Kernels.Reaching]
      # The one table a row of the kernel rests on, and a table of facts.
      assert Arguments.tables() == [:row_read_api]

      assert Map.has_key?(
               Argus.Tables.rows(Argus.Rules.Clientlib.RowReads),
               Atom.to_string(hd(Arguments.tables()))
             )

      assert Code.ensure_loaded?(Arguments.relations())
    end

    test "a transcript's function has the rows its disassembly has", %{data: data} do
      transcript = Transcript.new(data)

      for function <- transcript.functions do
        disassembled = Transcript.Function.to_disassembled(function)
        assert Arguments.run(function) == Arguments.rows(data.module, disassembled)
      end
    end

    test "every relation it writes is one the producer declares", %{rows: rows} do
      declared = Argus.Extractors.Arguments.relations()
      assert Map.keys(rows) -- declared == []
    end
  end

  describe "an argument" do
    test "a parameter, a literal tuple taken apart, and an atom with its text", %{rows: rows} do
      assert {0, 0} in of(rows, :arg_param, "term/1")
      assert {1, "tuple", "{:get, 1}"} in of(rows, :arg_term, "term/1")
      assert {2, "atom", ":infinity"} in of(rows, :arg_term, "term/1")

      assert {"{:get, 1}", 2} in rows.term_size
      assert {"{:get, 1}", 0, "atom", ":get"} in rows.term_element
      assert {"{:get, 1}", 1, "int", "1"} in rows.term_element
      assert {"1", 1} in rows.integer_text
      assert {":infinity", "infinity"} in rows.atom_name
    end

    test "a list the function builds: its unknown element, and its cells", %{rows: rows} do
      assert {0, "list", "[:dynamic, :b]"} in of(rows, :arg_term, "built/1")
      assert {"[:dynamic, :b]", 0, "unknown", ""} in rows.term_element
      assert {"[:dynamic, :b]", 1, "atom", ":b"} in rows.term_element
      assert {0, 2} in of(rows, :arg_cells, "built/1")
      assert {1, "float", "3.5"} in of(rows, :arg_term, "built/1")
    end

    test "the result of an earlier call names that call", %{rows: rows} do
      assert [{0, call}] = of(rows, :arg_result, "result/1")
      assert call =~ ~r/:result\/1#\d+$/
    end

    test "an improper list inside a term has a tail, and an external fun the function it names",
         %{rows: rows} do
      # An argument that is itself an improper list is no term: no list
      # operation takes one.
      assert [{0, "tuple", tuple}] =
               for({0, _, _} = row <- of(rows, :arg_term, "improper/0"), do: row)

      assert [{^tuple, 0, "improper", name}] =
               for({^tuple, _, _, _} = row <- rows.term_element, do: row)

      assert [{^name, "binary", _}] = for({^name, _, _} = row <- rows.term_tail, do: row)
      assert [{^name, 0, "binary", _}] = for({^name, _, _, _} = row <- rows.term_element, do: row)
      refute Enum.any?(rows.term_size, &match?({^name, _}, &1))

      assert [{1, "fun", fun}] =
               for({1, _, _} = row <- of(rows, :arg_term, "improper/0"), do: row)

      # The compiler has `String.to_atom/1` as the BIF it is.
      assert {fun, ":erlang", "binary_to_atom", 1} in rows.term_fun
    end

    test "an apply is a site whose module and function are arguments", %{rows: rows} do
      assert [{func, 2}] = of(rows, :apply_site, "applied/2")
      assert func =~ ~r/:applied\/2$/
      # The arguments, then the module (the caller's first parameter) and
      # the function.
      assert {0, 1} in of(rows, :arg_param, "applied/2")
      assert {2, 0} in of(rows, :arg_param, "applied/2")
      assert {3, "atom", ":setopts"} in of(rows, :arg_term, "applied/2")
      assert {1, "list", "[active: :once]"} in of(rows, :arg_term, "applied/2")
    end

    test "two paths that build other lists of one length have cells and no term", %{rows: rows} do
      assert {0, 1} in of(rows, :arg_cells, "joined/1")
      refute Enum.any?(of(rows, :arg_term, "joined/1"), &match?({0, _, _}, &1))
      assert {1, "bigint", "9999999999999999999999"} in of(rows, :arg_term, "joined/1")
      refute {"9999999999999999999999", 9_999_999_999_999_999_999_999} in rows.integer_text
    end

    test "two paths agree on a term where they differ only in parts neither knows", %{rows: rows} do
      # `Resolve` compares the terms with their unknown parts alike, so a
      # list of one parameter and a list of another are one list of one
      # unknown element.
      assert {0, "list", "[:dynamic]"} in of(rows, :arg_term, "agreed/3")
      assert {"[:dynamic]", 0, "unknown", ""} in rows.term_element
    end
  end

  describe "what names an argument" do
    test "a map key it was read from, and an element of a parameter", %{rows: rows} do
      assert of(rows, :arg_field, "field/1") == [{0, ":ref"}]
      assert of(rows, :arg_element, "element/1") == [{0, 0, 1}]
    end

    test "the first two elements of a tuple the function builds", %{rows: rows} do
      assert Enum.sort(of(rows, :arg_tuple, "tuple/2")) == [
               {0, 0, {:literal, ":users"}},
               {0, 1, {:param, 0}},
               {1, 0, {:field, ":table"}},
               {1, 1, {:literal, "7"}}
             ]
    end

    test "the key matched out of a row is the literal the read was asked for", %{rows: rows} do
      assert of(rows, :arg_row_key, "row_key/1") == [{0, ":config"}]
      refute Enum.any?(of(rows, :arg_term, "row_key/1"), &match?({0, _kind, _value}, &1))
    end

    test "an atom, a number, a binary and a parameter are named by nothing else", %{rows: rows} do
      # `term/1` hands on a parameter, a tuple and an atom; `text/0` a
      # binary and an integer.
      for relation <- [:arg_field, :arg_element, :arg_row_key, :arg_tuple],
          {function, positions} <- [{"term/1", [0, 2]}, {"text/0", [0, 1]}],
          row <- of(rows, relation, function) do
        refute elem(row, 0) in positions
      end
    end

    test "a binary is its whole spelling, however long", %{rows: rows} do
      spelled = inspect(String.duplicate("long ", 30))
      assert String.length(spelled) > 96
      assert {0, "binary", spelled} in of(rows, :arg_term, "text/0")
    end

    test "a called module of the runtime is said to be one, the program's is not", %{rows: rows} do
      assert {"GenServer"} in rows.runtime_module
      assert {":ets"} in rows.runtime_module
      refute {"Argus.Kernels.ArgumentsTest.Calls"} in rows.runtime_module
    end
  end

  describe "over real modules" do
    test "an argument is at most one of a term, a parameter and a call's result" do
      for module <- @modules do
        rows = module |> disassembled() |> rows()

        held =
          for relation <- [:arg_term, :arg_param, :arg_result],
              row <- Map.get(rows, relation, []),
              do: {elem(row, 0), elem(row, 1)}

        assert held == Enum.uniq(held), inspect(module)
      end
    end

    test "a tuple or a list of known length has its size, and an improper list its tail" do
      for module <- @modules do
        rows = module |> disassembled() |> rows()

        named =
          for({_id, _pos, kind, name} <- Map.get(rows, :arg_term, []), do: {kind, name}) ++
            for({_term, _index, kind, name} <- Map.get(rows, :term_element, []), do: {kind, name}) ++
            for {_term, kind, name} <- Map.get(rows, :term_tail, []), do: {kind, name}

        sized = MapSet.new(Map.get(rows, :term_size, []), &elem(&1, 0))
        tailed = MapSet.new(Map.get(rows, :term_tail, []), &elem(&1, 0))
        valued = MapSet.new(Map.get(rows, :integer_text, []), &elem(&1, 0))

        # A list whose last element is unknown may be a list consed onto
        # a tail nobody read, and has no size.
        elements = Map.get(rows, :term_element, [])

        open =
          for {name, _index, "unknown", _} = row <- elements,
              row == Enum.max_by(for({^name, _, _, _} = r <- elements, do: r), &elem(&1, 1)),
              into: MapSet.new(),
              do: name

        for {kind, name} <- named do
          case kind do
            "tuple" -> assert name in sized, inspect({module, name})
            "list" -> assert name in sized != name in open, inspect({module, name})
            "improper" -> assert name in tailed, inspect({module, name})
            "int" -> assert name in valued, inspect({module, name})
            _other -> :ok
          end
        end
      end
    end

    test "a size is the number of elements" do
      for module <- @modules do
        rows = module |> disassembled() |> rows()
        elements = Enum.frequencies_by(Map.get(rows, :term_element, []), &elem(&1, 0))

        for {name, size} <- Enum.uniq(Map.get(rows, :term_size, [])) do
          indexes =
            for {^name, index, _, _} <- Enum.uniq(Map.get(rows, :term_element, [])), do: index

          assert Enum.sort(indexes) == Enum.to_list(0..(size - 1)//1),
                 inspect({module, name, Map.get(elements, name)})
        end
      end
    end
  end
end
