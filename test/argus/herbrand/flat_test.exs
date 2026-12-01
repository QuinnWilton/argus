defmodule Herbrand.Program.FlatTest do
  @moduledoc """
  `Herbrand.Program.flat/1`, which is how every program is read after
  the checker: a program with its instances written out is a flat
  program, and FlowLog, which instantiates a component itself, plans it
  as it plans the original. `Herbrand.Pass.Names` then leaves the
  names FlowLog's text can declare.

  FlowLog names an instance's relation `walk·reach`, which no
  declaration can spell, and fingerprints every collection by its
  names, so the two plans are never equal as values. They are held to
  one shape (`Herbrand.Test.Plan.shape/2`): equal once each relation is
  read under one name and nothing depends on the order of a list.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Pass.Names
  alias Herbrand.Program
  alias Herbrand.Test.Generate
  alias Herbrand.Test.Plan

  @program """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl limit(n: number)
  limit(9).
  .comp Walk {
    .type Step = (x: symbol, d: number)
    .decl seed(x: symbol)
    .decl at(x: symbol, d: min<number>)
    .decl last(s: Step)
    at(x, 0) :- seed(x).
    at(y, d + 1) :- at(x, d), edge(x, y), limit(n), d < n.
    last((x, d)) :- at(x, d).
  }
  .comp Bounded : Walk {
    .decl limit(n: number)
    limit(1).
  }
  .comp Both {
    .init near = Bounded
    .init far = Walk
    .decl gap(x: symbol)
    gap(x) :- far.at(x, _), !near.at(x, _).
    .output gap
  }
  .init w = Both
  w.near.seed("a") :- edge("a", _).
  w.far.seed("a") :- edge("a", _).
  .limitsize w.far.at(n=50)
  .decl out(x: symbol)
  .output out
  out(x) :- w.gap(x).
  """

  defp parse(text), do: Parser.parse_string!(text).program

  defp names(%IR.Program{statements: statements}, struct),
    do:
      for(
        %^struct{} = statement <- statements,
        do: Map.get(statement, :name) || statement.relation
      )

  defp flat(program), do: program |> Program.flat() |> elem(0)

  describe "flat/1" do
    test "a program with no component is returned as it is" do
      program =
        parse("""
        .decl edge(x: symbol, y: symbol) mutable
        .input edge
        .decl out(x: symbol)
        .output out
        out(x) :- edge(x, _).
        """)

      assert Program.flat(program) == {program, [0, 1, 2, 3, 4]}
    end

    test "every instance's relations and types are declared under its name" do
      flat = flat(parse(@program))

      assert Enum.all?(flat.statements, &(not is_struct(&1, IR.Component)))
      assert Enum.all?(flat.statements, &(not is_struct(&1, IR.Init)))

      assert names(flat, IR.Relation) == [
               "edge",
               "limit",
               "out",
               "w.near.seed",
               "w.near.at",
               "w.near.last",
               "w.near.limit",
               "w.far.seed",
               "w.far.at",
               "w.far.last",
               "w.gap"
             ]

      assert names(flat, IR.TypeDecl) == ["w.near.Step", "w.far.Step"]

      assert %IR.Relation{fields: [%IR.Field{type: {:named, "w.far.Step"}}]} =
               Enum.find(flat.statements, &match?(%IR.Relation{name: "w.far.last"}, &1))
    end

    test "a name is the instance's own before it is a global" do
      flat = flat(parse(@program))

      reads =
        for %IR.Rule{heads: [%IR.Atom{relation: head}], body: body} <- flat.statements,
            {:positive, "w." <> _ = read} <- IR.body_references(body),
            String.ends_with?(head, ".at"),
            String.ends_with?(read, "limit") or read == "limit",
            do: {head, read}

      # The inherited rule reads the child's `limit` in `near`, and the
      # global one in `far`, which declares none.
      assert reads == [{"w.near.at", "w.near.limit"}]

      assert Enum.any?(flat.statements, fn
               %IR.Rule{heads: [%IR.Atom{relation: "w.far.at"}], body: body} ->
                 {:positive, "limit"} in IR.body_references(body)

               _other ->
                 false
             end)

      assert %IR.Fact{relation: "w.near.limit"} =
               Enum.find(flat.statements, &match?(%IR.Fact{relation: "w.near.limit"}, &1))
    end

    test "the flat program has the original's manifest" do
      program = parse(@program)
      assert Program.manifest!(flat(program)) == Program.manifest!(program)
    end

    test "instantiating a flat program changes nothing" do
      flat = flat(parse(@program))
      assert flat(flat) == flat
    end

    test "what an instance declares and derives came from its `instance` line" do
      program = parse(@program)
      {flat, sources} = Program.flat(program)
      assert length(sources) == length(flat.statements)

      for {statement, source} <- Enum.zip(flat.statements, sources) do
        written = Enum.at(program.statements, source)
        refute is_struct(written, IR.Component)

        case statement do
          %IR.Relation{name: "w." <> _} -> assert %IR.Init{name: "w"} = written
          %IR.Rule{heads: [%IR.Atom{relation: "w.gap"}]} -> assert %IR.Init{name: "w"} = written
          %IR.Output{relation: "w.gap"} -> assert %IR.Init{name: "w"} = written
          _other -> :ok
        end
      end
    end

    test "components that do not hold together are the error `Herbrand.Program` gives" do
      program =
        parse("""
        .decl edge(x: symbol) mutable
        .input edge
        .init i = Missing
        """)

      assert_raise Program.Error, ~r/no component is named `Missing`/, fn ->
        Program.flat(program)
      end
    end
  end

  describe "the names FlowLog's text can declare" do
    test "have no dot, and an input's and an output's files stay" do
      program = parse(@program)
      {named, sources} = Names.lower(flat(program))
      assert sources == Enum.to_list(0..(length(named.statements) - 1))

      assert "w__near__at" in names(named, IR.Relation)
      assert Enum.all?(names(named, IR.Relation), &(not String.contains?(&1, ".")))
      assert Names.written(flat(program))["w__near__at"] == "w.near.at"

      assert %IR.Output{params: [{"filename", "w.gap.csv"}]} =
               Enum.find(named.statements, &match?(%IR.Output{relation: "w__gap"}, &1))

      assert %IR.Limit{rows: 50} =
               Enum.find(named.statements, &match?(%IR.Limit{relation: "w__far__at"}, &1))

      # What it reads and writes is the original's, file for file.
      files = fn manifest ->
        for io <- manifest.inputs ++ manifest.outputs, do: {io.file, io.columns}
      end

      assert files.(Program.manifest!(named)) == files.(Program.manifest!(program))

      assert Parser.parse_string!(Emit.emit(named)).program == named
    end

    test "two relations that come to one name are refused" do
      program =
        parse("""
        .decl edge(x: symbol) mutable
        .input edge
        .decl i__r(x: symbol)
        .comp C {
          .decl r(x: symbol)
          r(x) :- edge(x).
        }
        .init i = C
        .decl out(x: symbol)
        .output out
        out(x) :- i.r(x), i__r(x).
        """)

      # The checker says so of the program as written.
      assert "H1115" in for(
               d <- Herbrand.Check.diagnostics(program, interface: false),
               do: d.code
             )

      assert_raise Herbrand.Pass.Error, ~r/relation `i__r` is declared twice/, fn ->
        Names.lower(flat(program))
      end
    end
  end

  describe "against FlowLog" do
    @describetag :flowlog
    @describetag :tmp_dir

    setup do
      {:ok, toolchain} = Argus.FlowLog.toolchain()
      %{tool: Argus.FlowLog.Toolchain.tool(toolchain)}
    end

    defp shape(tool, dir, name, text, rename) do
      path = Path.join(dir, name <> ".dl")
      File.write!(path, text)
      tool |> Plan.plan(path, Path.join(dir, name <> ".plan")) |> Plan.shape(rename)
    end

    # The shape of a program's plan, and of the plan of the program with
    # its instances written out.
    defp shapes(tool, dir, name, %IR.Program{} = program) do
      flat = flat(program)
      {named, _sources} = Names.lower(flat)
      # FlowLog names an instance's relation with a middle dot.
      written =
        Map.new(Names.written(flat), fn {name, dotted} ->
          {name, String.replace(dotted, ".", "·")}
        end)

      {shape(tool, dir, name, Emit.emit(program), & &1),
       shape(tool, dir, name <> ".flat", Emit.emit(named), &Map.get(written, &1, &1))}
    end

    test "a flat program's plan has the original's shape", %{tool: tool, tmp_dir: dir} do
      {original, flat} = shapes(tool, dir, "walk", parse(@program))
      assert original == flat
    end

    test "a shape moves when a rule does, and not when statements are reordered or a " <>
           "relation is renamed throughout",
         %{tool: tool, tmp_dir: dir} do
      program = fn rule ->
        """
        .decl edge(x: symbol, y: symbol) mutable
        .input edge
        .decl hop(x: symbol, y: symbol)
        .decl out(x: symbol, y: symbol)
        .output out
        #{rule}
        out(x, z) :- hop(x, y), edge(y, z).
        """
      end

      one = shape(tool, dir, "one", program.("hop(x, y) :- edge(x, y)."), & &1)

      reordered =
        shape(
          tool,
          dir,
          "reordered",
          """
          .decl out(x: symbol, y: symbol)
          out(x, z) :- hop(x, y), edge(y, z).
          .decl hop(x: symbol, y: symbol)
          hop(x, y) :- edge(x, y).
          .output out
          .decl edge(x: symbol, y: symbol) mutable
          .input edge
          """,
          & &1
        )

      renamed =
        shape(
          tool,
          dir,
          "renamed",
          String.replace(program.("hop(x, y) :- edge(x, y)."), "hop", "step"),
          &String.replace(&1, "step", "hop")
        )

      other = shape(tool, dir, "other", program.("hop(x, y) :- edge(y, x)."), & &1)

      constant =
        shape(tool, dir, "constant", program.(~s|hop(x, y) :- edge(x, y), x != "a".|), & &1)

      assert one == reordered
      assert one == renamed
      assert one != other
      assert one != constant
      assert other != constant
    end

    property "a generated program's plan keeps its shape", %{tool: tool, tmp_dir: dir} do
      check all(%{program: program} <- Generate.program(), max_runs: Argus.Test.Runs.runs(25)) do
        name = Integer.to_string(System.unique_integer([:positive]))
        {original, flat} = shapes(tool, dir, name, program)
        assert original == flat, Emit.emit(program)
      end
    end
  end
end
