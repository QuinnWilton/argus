defmodule Herbrand.GateTest do
  @moduledoc """
  The gate for reading rule files through Herbrand: every program argus
  ships (`Argus.Dl.shipped/0`, the tree its rule modules are written
  as), read into IR and written back as one file, is the program FlowLog
  was given.

    * **Round trip.** The written text reads back as the same IR.
    * **Manifest.** The inputs, outputs, columns and limits computed from
      the IR are those FlowLog's front end reports.
    * **Plan.** FlowLog plans the written program exactly as it plans the
      original: the two plans are equal as values, so they are the same
      dataflow for every input.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Program

  import Herbrand.Test.Plan, only: [plan: 3, differing_keys: 2]

  defp root, do: Path.expand(Argus.Dl.shipped())

  @stages ~w[
    stage0 arguments points_to points_to_selective points_to_field_insensitive values values_unknown
  ]

  # The entry points: every analysis's program and the stages'. The tree
  # holds no other file: a program's file is the program whole.
  defp programs do
    root = root()
    analyses = Path.wildcard(Path.join(root, "analyses/*.dl"))
    stages = Enum.map(@stages, &Path.join(root, &1 <> ".dl"))
    for path <- analyses ++ stages, do: {Path.relative_to(path, root), path}
  end

  # `check` over every program at once; the names of those it fails,
  # each with what it returned.
  defp failures(check) do
    programs()
    |> Task.async_stream(fn {name, path} -> {name, check.(path)} end,
      timeout: 120_000,
      ordered: true
    )
    |> Enum.flat_map(fn
      {:ok, {_name, :ok}} -> []
      {:ok, {name, failure}} -> [{name, failure}]
    end)
  end

  defp emitted(path) do
    parsed = Parser.parse_file!(path)
    {parsed, Emit.emit(parsed.program, docs: parsed.docs)}
  end

  test "the entry points are found, and every rule file is part of one" do
    programs = programs()
    assert Enum.all?(programs, fn {_name, path} -> File.regular?(path) end)

    read =
      for {_name, path} <- programs,
          file <- Parser.parse_file!(path).files,
          into: MapSet.new(),
          do: file

    all = MapSet.new(Path.wildcard(Path.join(root(), "**/*.dl")))

    assert MapSet.difference(all, read) == MapSet.new()
  end

  # A program argus ships includes nothing, so the walk is held over the
  # same programs written as the tree of their modules' files, each
  # `include` an `.include` (`Herbrand.Test.Surface`).
  test "includes are walked as argus walks them" do
    walked =
      Herbrand.Test.Surface.programs()
      |> Task.async_stream(
        fn {name, path} ->
          mine = Parser.parse_file!(path).files
          theirs = for {_spelled, file} <- Argus.Dl.Program.program_files(path), do: file
          {name, mine, theirs}
        end,
        timeout: 120_000,
        ordered: true
      )
      |> Enum.map(fn {:ok, walked} -> walked end)

    assert [_ | _] = walked

    assert for(
             {name, mine, theirs} <- walked,
             mine != theirs,
             do: {name, mine -- theirs, theirs -- mine}
           ) ==
             []

    # The check has teeth: every program does include files to walk.
    assert for({name, [_alone], _theirs} <- walked, do: name) == []

    # And the shipped programs are walked as files that include nothing.
    assert failures(fn path ->
             mine = Parser.parse_file!(path).files
             theirs = for {_spelled, file} <- Argus.Dl.Program.program_files(path), do: file
             if mine == theirs and mine == [path], do: :ok, else: {mine, theirs}
           end) == []
  end

  test "a written program reads back as the IR it was written from" do
    assert failures(fn path ->
             {parsed, text} = emitted(path)
             again = Parser.parse_string!(text)

             cond do
               again.program != parsed.program -> :program_differs
               again.docs != parsed.docs -> :docs_differ
               true -> :ok
             end
           end) == []
  end

  test "a written program holds no include, and keeps argus's layout" do
    assert failures(fn path ->
             {_parsed, text} = emitted(path)
             lines = String.split(text, "\n")

             cond do
               Enum.any?(lines, &String.starts_with?(&1, ".include")) -> :includes
               # Inside a component every line is indented, and outside it none is
               # but a rule's body.
               not layout?(lines, :top) -> :layout
               true -> :ok
             end
           end) == []
  end

  defp layout?([], state), do: state == :top
  defp layout?([".comp " <> _ | rest], :top), do: layout?(rest, :component)
  defp layout?(["}" | rest], :component), do: layout?(rest, :top)
  defp layout?(["" | rest], state), do: layout?(rest, state)
  defp layout?(["  " <> _ | rest], state), do: layout?(rest, state)
  defp layout?([_ | rest], :top), do: layout?(rest, :top)
  defp layout?([_ | _], :component), do: false

  describe "against FlowLog" do
    @describetag :flowlog
    @describetag :tmp_dir

    setup do
      {:ok, toolchain} = Argus.FlowLog.toolchain()
      %{tool: Argus.FlowLog.Toolchain.tool(toolchain)}
    end

    test "the manifest computed from the IR is the one FlowLog reports" do
      assert failures(fn path ->
               {:ok, theirs} = Argus.FlowLog.manifest(path)
               mine = Program.manifest!(Parser.parse_file!(path).program)

               relations =
                 for %{name: name, columns: columns} <- theirs.relations do
                   %{
                     name: name,
                     columns:
                       for(column <- columns, do: %{name: column["name"], type: column["type"]})
                   }
                 end

               differing =
                 for {what, mine, theirs} <- [
                       {:inputs, mine.inputs, theirs.inputs},
                       {:outputs, mine.outputs, theirs.outputs},
                       {:limits, mine.limits, theirs.limitsize},
                       {:relations, mine.relations, relations}
                     ],
                     mine != theirs,
                     do: {what, mine -- theirs, theirs -- mine}

               if differing == [], do: :ok, else: differing
             end) == []
    end

    # FlowLog evaluates a rule's constants before it prunes, and drops a
    # rule one of them makes impossible: an output with no other rule has
    # nothing behind it then, and FlowLog writes no file for it. Each
    # body here is the one rule of the output `o`, over the input `m`.
    for {body, kept?} <- [
          {~s|1 = 2|, false},
          {~s|1 = 1|, true},
          {~s|1 > 2|, false},
          {~s|"a" = "b"|, false},
          {~s|"a" != "b"|, true},
          {~s|"b" < "a"|, true},
          {~s|1 + 1 = 3|, false},
          {~s|2 * 3 != 6|, false},
          {~s|1 band 2 = 3|, false},
          {~s|7 / 0 = 1|, true},
          {~s|1.5 = 2.5|, false},
          {~s|1.5 < 2.5|, true},
          {~s|y = 1, y = 2|, false},
          {~s|y = "a", y != "a"|, false},
          {~s|y = 1, z = y + 1, z = 3|, false},
          {~s|x = 1, x = 2|, true},
          {~s|y = x + 1, y < x|, true},
          {~s|(1 = 2 ; 2 = 3)|, false},
          {~s|(1 = 2 ; 2 = 2)|, true}
        ] do
      test "the manifest keeps what FlowLog keeps of a rule that tests `#{body}`", %{tmp_dir: dir} do
        text = """
        .decl n(x: number) mutable
        .input n
        .decl m(x: number) mutable
        .input m
        .decl o(x: number)
        .output o
        .decl kept(x: number)
        .output kept
        kept(x) :- n(x).
        o(x) :- m(x), #{unquote(body)}.
        """

        path = Path.join(dir, "program.dl")
        File.write!(path, text)
        {:ok, theirs} = Argus.FlowLog.manifest(path)
        mine = Program.manifest!(Parser.parse_string!(text).program)

        assert mine.inputs == theirs.inputs
        assert mine.outputs == theirs.outputs
        assert Enum.any?(mine.outputs, &(&1.name == "o")) == unquote(kept?)
        assert Enum.any?(mine.inputs, &(&1.name == "m")) == unquote(kept?)
      end
    end

    test "FlowLog plans a written program as it plans the original", %{tool: tool, tmp_dir: dir} do
      assert failures(fn path ->
               name = Path.basename(path, ".dl")
               {_parsed, text} = emitted(path)
               written = Path.join(dir, name <> ".dl")
               File.write!(written, text)

               original = plan(tool, path, Path.join(dir, name <> ".original.plan"))
               emitted = plan(tool, written, Path.join(dir, name <> ".emitted.plan"))

               if original == emitted,
                 do: :ok,
                 else: {:plans_differ, differing_keys(original, emitted)}
             end) == []
    end

    test "a plan moves when a rule does", %{tool: tool, tmp_dir: dir} do
      program = fn constant ->
        """
        .decl edge(f: symbol, t: symbol) mutable
        .input edge
        .decl out(t: symbol)
        .output out
        out(t) :- edge("#{constant}", t).
        """
      end

      plans =
        for {name, source} <- [
              one: program.("a"),
              same: "// Again.\n" <> program.("a"),
              other: program.("b")
            ] do
          path = Path.join(dir, "#{name}.dl")
          File.write!(path, source)
          plan(tool, path, Path.join(dir, "#{name}.plan"))
        end

      assert [one, same, other] = plans
      assert one == same
      assert one != other
    end
  end
end
