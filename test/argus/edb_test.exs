defmodule Argus.EdbTest do
  @moduledoc """
  `Argus.Edb`: a transcript restated as rows of the primitive relations
  (`Argus.Rules.Edb`), each operand in the relation of its kind and
  at its laid-out position.
  """

  use ExUnit.Case, async: true

  alias Argus.Edb
  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript
  alias Argus.Transcript.Function

  defp function(instructions, opts \\ []) do
    %Function{
      module: Demo,
      name: :run,
      arity: 1,
      entry: Keyword.get(opts, :entry, 2),
      instructions: instructions,
      lines: Keyword.get(opts, :lines, %{}),
      exported?: Keyword.get(opts, :exported?, false)
    }
  end

  defp id(index), do: "Demo:run/1##{index}"

  describe "rows/2" do
    test "writes a function, its entry, and every instruction with the one after it" do
      rows =
        Edb.rows(
          function(
            [{:label, 1}, {:func_info, {:atom, Demo}, {:atom, :run}, 1}, {:label, 2}, :return],
            exported?: true
          )
        )

      assert rows.function == [["Demo:run/1", "Demo", "run", 1, 1]]
      assert rows.function_start == [["Demo:run/1", id(2)]]

      assert rows.instr == [
               [id(0), "Demo:run/1", "label"],
               [id(1), "Demo:run/1", "func_info"],
               [id(2), "Demo:run/1", "label"],
               [id(3), "Demo:run/1", "return"]
             ]

      assert rows.instr_index == for(index <- 0..3, do: [id(index), index])
      assert rows.follows == for(index <- 0..2, do: [id(index), id(index + 1)])

      # A label's number is its own operand, and an atom is spelled as
      # `inspect/1` spells it.
      assert [id(0), 0, 0, 1] in rows.operand_count
      assert [id(1), 0, 0, "Demo"] in rows.operand_atom
      assert [id(1), 1, 0, ":run"] in rows.operand_atom
    end

    test "puts each operand in the relation of its kind" do
      rows =
        Edb.rows(
          function([
            {:label, 2},
            {:move, {:integer, 7}, {:x, 0}},
            {:move, {:tr, {:y, 1}, {:t_integer, :any}}, {:fr, 2}},
            {:move, nil, {:x, 1}},
            {:move, {:literal, %{a: 1}}, {:x, 2}},
            {:move, {:integer, 0x1_0000_0000_0000_0000}, {:x, 3}},
            {:move, {:float, 1.5}, {:x, 4}},
            {:call_ext, 2, {:extfunc, :lists, :map, 2}},
            {:make_fun3, {Demo, :"-run/1-fun-0-", 1}, 0, 0, {:x, 0}, {:list, []}},
            {:allocate, {:alloc, [words: 3, floats: 0, funs: 1]}, 2}
          ])
        )

      assert [id(1), 0, 0, 7] in rows.operand_int
      assert [id(1), 1, 0, "x", 0] in rows.operand_reg
      assert [id(2), 0, 0, "y", 1] in rows.operand_reg
      assert [id(2), 1, 0, "fr", 2] in rows.operand_reg
      assert rows.operand_nil == [[id(3), 0, 0]]

      assert rows.operand_literal == [
               [id(4), 0, 0, "%{a: 1}"],
               [id(5), 0, 0, "18446744073709551616"],
               [id(6), 0, 0, "1.5"]
             ]

      assert rows.operand_mfa == [
               [id(7), 1, ":lists", "map", 2],
               [id(8), 0, "Demo", "-run/1-fun-0-", 1]
             ]

      assert [id(7), 0, 0, 2] in rows.operand_count
      assert [id(9), 0, 0, 3] in rows.operand_count
      assert [id(8), 4, 0] in rows.operand_list
      assert rows.operand_other == []
    end

    test "lays a test, a BIF and a select out by position, each list item at its own sub" do
      rows =
        Edb.rows(
          function([
            {:label, 2},
            {:test, :is_tagged_tuple, {:f, 3}, [{:x, 0}, 2, {:atom, :ok}]},
            {:gc_bif, :length, {:f, 0}, 1, [{:x, 0}], {:x, 1}},
            {:select_val, {:x, 0}, {:f, 3},
             {:list, [{:atom, :a}, {:f, 2}, {:atom, :b}, {:f, 3}]}},
            {:label, 3},
            :return
          ])
        )

      # The name bare at 0, the fail label at 1, the arguments at 3.
      assert [id(1), 0, 0, "is_tagged_tuple"] in rows.operand_name
      assert [id(1), 1, 0, id(4)] in rows.operand_label
      assert [id(1), 3, 0, "x", 0] in rows.operand_reg
      assert [id(1), 3, 1, 2] in rows.operand_count
      assert [id(1), 3, 2, ":ok"] in rows.operand_atom
      assert [id(1), 3, 3] in rows.operand_list

      # No label is no row; the live count at 2 and the destination at 4.
      refute Enum.any?(rows.operand_label, &(match?([_, 1, 0, _], &1) and hd(&1) == id(2)))
      assert [id(2), 2, 0, 1] in rows.operand_count
      assert [id(2), 3, 1] in rows.operand_list
      assert [id(2), 4, 0, "x", 1] in rows.operand_reg

      # A select's arms: values at even subs, their labels at odd ones.
      assert [id(3), 1, 0, id(4)] in rows.operand_label
      assert [id(3), 2, 0, ":a"] in rows.operand_atom
      assert [id(3), 2, 1, id(0)] in rows.operand_label
      assert [id(3), 2, 3, id(4)] in rows.operand_label
      assert [id(3), 2, 4] in rows.operand_list
    end

    test "gives a bs_match command its name at 16 times its place, its fields after it" do
      rows =
        Edb.rows(
          function([
            {:label, 2},
            {:bs_match, {:f, 0}, {:x, 1},
             {:commands,
              [{:ensure_at_least, 8, 1}, {:integer, {:x, 0}, 2, {:literal, []}, 8, 1, {:x, 2}}]}}
          ])
        )

      assert [id(1), 2, 0, "ensure_at_least"] in rows.operand_name
      assert [id(1), 2, 1, 8] in rows.operand_count
      assert [id(1), 2, 16, "integer"] in rows.operand_name
      assert [id(1), 2, 17, "x", 0] in rows.operand_reg
      assert [id(1), 2, 22, "x", 2] in rows.operand_reg
      assert [id(1), 2, 2] in rows.operand_list
    end

    test "writes a line marker as its source line, and nothing for one with none" do
      rows =
        Edb.rows(
          function([{:line, 1}, {:label, 2}, {:line, 0}, {:debug_line, {:atom, :entry}, 2, 0, 1}],
            lines: %{1 => 40, 2 => 42}
          )
        )

      assert rows.line_marker == [[id(0), 40], [id(3), 42]]
      refute Enum.any?(rows.operand_count, &(hd(&1) in [id(0), id(2), id(3)]))
    end

    test "leaves out every relation not asked for, and refuses a name it does not write" do
      function = function([{:label, 2}, {:move, {:literal, {:a, :b}}, {:x, 0}}])

      assert Edb.rows(function, only: [:instr, :operand_reg]) |> Map.keys() |> Enum.sort() ==
               [:instr, :operand_reg]

      assert_raise ArgumentError, ~r/no primitive relation/, fn ->
        Edb.rows(function, only: [:instruction])
      end
    end

    test "writes a module's functions one after another" do
      {:ok, [path]} = Disassemble.resolve_paths([Argus.Tsv])
      {:ok, data} = Disassemble.disassemble_path(path)
      transcript = Transcript.new(data)
      rows = Edb.rows(transcript)

      assert length(rows.function) == length(transcript.functions)
      assert length(rows.function_start) == length(transcript.functions)

      assert length(rows.instr) ==
               transcript.functions |> Enum.map(&length(&1.instructions)) |> Enum.sum()

      assert Enum.sort(Map.keys(rows)) == Enum.sort(Edb.relations())
    end
  end

  describe "encode/1" do
    test "writes rows as the lines an engine reads" do
      rows = Edb.rows(function([{:label, 2}, {:move, {:x, 1}, {:x, 0}}]), only: [:operand_reg])

      assert Edb.encode(rows) == %{
               operand_reg: "#{id(1)}\t0\t0\tx\t1\n#{id(1)}\t1\t0\tx\t0\n"
             }
    end
  end

  describe "write/2" do
    @tag :tmp_dir
    test "writes every relation's file, the modules' rows in the order given", %{tmp_dir: dir} do
      beams =
        for module <- [Argus.Tsv, :timer] do
          {:ok, [path]} = Disassemble.resolve_paths([module])
          path
        end

      out = Path.join(dir, "facts")
      assert Edb.write(beams, out) == :ok

      assert Enum.sort(File.ls!(out)) == Enum.sort(Enum.map(Edb.relations(), &"#{&1}.facts"))

      expected =
        for beam <- beams do
          {:ok, data} = Disassemble.disassemble_path(beam)
          data |> Transcript.new() |> Edb.rows() |> Edb.encode()
        end

      for relation <- Edb.relations() do
        assert File.read!(Path.join(out, "#{relation}.facts")) ==
                 Enum.map_join(expected, &Map.fetch!(&1, relation)),
               inspect(relation)
      end

      assert File.read!(Path.join(out, "function.facts")) =~
               ":timer:sleep/1\t:timer\tsleep\t1\t1\n"
    end

    @tag :tmp_dir
    test "is an error for a beam that cannot be read", %{tmp_dir: dir} do
      assert {:error, _reason} =
               Edb.write([Path.join(dir, "missing.beam")], Path.join(dir, "out"))
    end
  end

  describe "the relations" do
    test "are the ones Argus.Rules.Edb declares, in its order and with its columns" do
      program = Herbrand.Link.link!(Argus.Test.Twin.Flow)

      declared =
        for %Herbrand.IR.Relation{name: name, mode: :mutable, fields: fields} <-
              program.statements,
            do: {String.to_atom(name), length(fields)}

      assert Keyword.keys(declared) == Edb.relations()

      {:ok, [path]} = Disassemble.resolve_paths([:proc_lib])
      {:ok, data} = Disassemble.disassemble_path(path)

      for {relation, rows} <- Edb.rows(Transcript.new(data)), row <- rows do
        assert length(row) == declared[relation], inspect({relation, row})
      end
    end

    test "hold every operand of the release's own modules: none is of an unknown shape" do
      # A sample of OTP's and Elixir's modules, which between them use
      # nearly every instruction: an operand the transcript does not
      # know would be written to `operand_other`.
      for module <- [
            :lists,
            :maps,
            :gen_server,
            :proc_lib,
            :binary,
            :io_lib_format,
            Enum,
            String,
            GenServer,
            Kernel,
            Regex,
            :unicode_util
          ] do
        {:ok, [path]} = Disassemble.resolve_paths([module])
        {:ok, data} = Disassemble.disassemble_path(path)

        assert Edb.rows(Transcript.new(data), only: [:operand_other]) == %{operand_other: []},
               inspect(module)
      end
    end
  end
end
