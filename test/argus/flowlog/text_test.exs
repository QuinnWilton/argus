defmodule Argus.FlowLog.TextTest do
  @moduledoc """
  A Datalog program as a solve reads it (`Argus.FlowLog.Text`), and what
  it reads (`Argus.FlowLog.input_relations/2`).
  """
  use ExUnit.Case, async: true

  alias Argus.FlowLog.Text

  # `uncommented/1`'s are run beside its tests (`Argus.FlowLog.TextUncommentedTest`).
  doctest Argus.FlowLog.Text, only: [inputs: 1]

  @moduletag :tmp_dir

  # A program over `edge` that includes its output's rule from a second
  # file, as the shipped programs include their clientlib.
  defp program!(dir) do
    File.mkdir_p!(Path.join(dir, "lib"))

    File.write!(Path.join(dir, "lib/path.dl"), """
    path(x, y) :- edge(x, y).
    """)

    File.write!(Path.join(dir, "p.dl"), """
    .decl edge(x: symbol, y: symbol) mutable
    .input edge
    .decl path(x: symbol, y: symbol)
    .output path
    .include "lib/path.dl"
    """)

    facts = Path.join(dir, "facts")
    File.mkdir_p!(facts)
    File.write!(Path.join(facts, "edge.facts"), "a\tb\n")
    {Path.join(dir, "p.dl"), facts}
  end

  describe "input files" do
    @describetag :flowlog

    test "are the files the program reads, named by a filename it gives",
         %{tmp_dir: tmp} do
      rules = Path.join(tmp, "q.dl")

      File.write!(rules, """
      .decl a(x: symbol) mutable
      .input a
      .decl b(x: symbol) mutable
      .input b(filename="other.facts")
      .decl unused(x: symbol) mutable
      .input unused
      .decl out(x: symbol)
      .output out
      out(x) :- a(x), b(x).
      """)

      assert {:ok, %{inputs: inputs}} = Argus.FlowLog.manifest(rules)
      assert inputs |> Enum.map(& &1.file) |> Enum.sort() == ["a.facts", "other.facts"]
      assert {:ok, ["a", "b"]} = Argus.FlowLog.input_relations(rules)
    end
  end

  describe "program_digest/1" do
    test "is the program and its includes, wherever the tree is", %{tmp_dir: tmp} do
      {one, _} = program!(Path.join(tmp, "one"))
      {two, _} = program!(Path.join(tmp, "two"))

      assert Text.program_digest(one) == Text.program_digest(two)

      assert Text.program_files(one) == [
               {"p.dl", one},
               {"lib/path.dl", Path.join([tmp, "one", "lib", "path.dl"])}
             ]
    end

    # FlowLog reads `#` as a comment opener, so a solve never reads the
    # file a `#include` names, and nothing it never reads is digested.
    test "ignores a #include, as FlowLog does", %{tmp_dir: tmp} do
      rules = Path.join(tmp, "p.dl")

      File.write!(rules, """
      #include "missing.dl"
      .decl out(x: symbol)
      .output out
      """)

      assert Text.program_files(rules) == [{"p.dl", rules}]
      assert Text.comment_includes(rules) == [{rules, 1}]
      assert is_binary(Text.program_digest(rules))
    end
  end

  describe "inputs/1" do
    test "sets apart each input's declaration, wherever its lines stand, in the file's order" do
      content = """
      // A program.
      .type id <: symbol
      .decl edge(x: id, y: id) mutable
      .decl node(x: id) mutable
      .input node

      .decl path(x: id, y: id)
        // Why.
      path(x, y) :- edge(x, y), node(x).
      .input edge
      .output path
      """

      assert Text.inputs(content) ==
               {".type id <: symbol\n.decl path(x: id, y: id)\n" <>
                  "path(x, y) :- edge(x, y), node(x).\n.output path",
                [
                  {"edge", ".decl edge(x: id, y: id) mutable\n.input edge"},
                  {"node", ".decl node(x: id) mutable\n.input node"}
                ]}
    end

    test "leaves in the text a relation it does not read as a declared input" do
      for content <- [
            # Declared and not loaded: a derived relation.
            ".decl a(x: symbol)\na(\"1\").",
            # Loaded and not declared here.
            ".input a\nb(x) :- a(x).",
            # An input with parameters, or a declaration with an
            # attribute, is not the two lines the rules are written as.
            ".decl a(x: symbol) mutable\n.input a(IO=file)",
            ".decl a(x: symbol) brie\n.input a",
            ".decl a(x: symbol) mutable // why\n.input a"
          ] do
        assert Text.inputs(content) == {content, []}, inspect(content)
      end
    end

    test "loses no line a solve reads: the text and the declarations are the file's" do
      content = """
      .decl a(x: symbol) mutable
      .input a
      .decl b(x: symbol) mutable
      .decl c(x: symbol)
      .input b
      c(x) :- a(x), b(x).
      .output c
      """

      {text, blocks} = Text.inputs(content)
      apart = Enum.flat_map(blocks, fn {_relation, lines} -> String.split(lines, "\n") end)

      assert Enum.sort(String.split(text, "\n") ++ apart) ==
               Enum.sort(String.split(Text.uncommented(content), "\n"))

      assert Enum.map(blocks, &elem(&1, 0)) == ["a", "b"]
    end

    test "sets nothing apart in a file kept as given" do
      for content <- [
            ".decl a(x: symbol) mutable\n.input a\n// spliced \\\nb(x) :- a(x).\n",
            ".decl a(x: symbol) mutable\n.input a\n// trigraph ??/\nb(x) :- a(x).\n"
          ] do
        assert Text.inputs(content) == {content, []}
        assert Text.uncommented(content) == content
      end
    end

    test "reads a file of declarations alone as declarations/1 does" do
      content = "// A.\n\n.decl a(x: symbol) mutable\n.input a\n.decl b(y: number)\n.input b\n"

      assert {:ok, blocks} = Text.declarations(content)
      assert Text.inputs(content) == {"", blocks}
    end
  end

  describe "declared_digest/2" do
    # A program as argus ships one: one file, which declares more inputs
    # than its rules read.
    @program """
    // A program.
    .type id <: symbol
    .decl edge(x: id, y: id) mutable
    .input edge
    .decl unread(x: symbol) mutable
    .input unread
    .decl path(x: id, y: id)
    path(x, y) :- edge(x, y).
    .output path
    """

    defp digest!(dir, name, content, relations) do
      File.mkdir_p!(Path.join(dir, name))
      path = Path.join([dir, name, "p.dl"])
      File.write!(path, content)
      Text.declared_digest(path, relations)
    end

    defp edited(from, to) do
      assert @program =~ from
      String.replace(@program, from, to)
    end

    test "is not moved by the declaration of an input the program does not load",
         %{tmp_dir: tmp} do
      digest = digest!(tmp, "as_written", @program, ["edge"])

      unloaded = [
        retyped: edited(".decl unread(x: symbol) mutable", ".decl unread(y: number) mutable"),
        widened:
          edited(".decl unread(x: symbol) mutable", ".decl unread(x: symbol, y: id) mutable"),
        removed: edited(".decl unread(x: symbol) mutable\n.input unread\n", ""),
        moved:
          edited(".decl unread(x: symbol) mutable\n.input unread\n", "") <>
            ".decl unread(x: symbol) mutable\n.input unread\n",
        added: @program <> ".decl another(x: symbol) mutable\n.input another\n",
        reworded: edited("// A program.", "// Another.\n\n  // And more.")
      ]

      for {name, content} <- unloaded do
        assert digest!(tmp, "#{name}", content, ["edge"]) == digest, "#{name}"
      end

      # Each of those but the prose is another program to a solve that
      # loads every input, and to one that loads the changed one.
      for {name, content} <- unloaded, name not in [:reworded, :moved] do
        refute digest!(tmp, "#{name}", content, :all) ==
                 digest!(tmp, "as_written", @program, :all),
               "#{name}"
      end

      for name <- [:retyped, :widened, :removed] do
        refute digest!(tmp, "#{name}", unloaded[name], ["edge", "unread"]) ==
                 digest!(tmp, "as_written", @program, ["edge", "unread"]),
               "#{name}"
      end
    end

    test "is moved by the declaration of an input the program loads, and by any rule",
         %{tmp_dir: tmp} do
      digest = digest!(tmp, "as_written", @program, ["edge"])

      loaded = [
        input_retyped:
          edited(".decl edge(x: id, y: id) mutable", ".decl edge(x: id, y: symbol) mutable"),
        input_renamed:
          edited(".decl edge(x: id, y: id) mutable", ".decl edge(a: id, b: id) mutable"),
        rule: edited("path(x, y) :- edge(x, y).", "path(y, x) :- edge(x, y)."),
        rule_added: @program <> "path(x, x) :- edge(x, _).\n",
        derived_declaration: edited(".decl path(x: id, y: id)", ".decl path(x: id, y: symbol)"),
        type: edited(".type id <: symbol", ".type id <: number"),
        output: edited(".output path\n", ""),
        # A relation the program no longer loads is one a rule may read
        # still: without its `.input` it is a derived relation's
        # declaration, and text.
        input_dropped: edited(".input unread\n", "")
      ]

      for {name, content} <- loaded do
        refute digest!(tmp, "#{name}", content, ["edge"]) == digest, "#{name}"
      end
    end

    test "is the digest of the relations loaded: one more loaded is another", %{tmp_dir: tmp} do
      refute digest!(tmp, "p", @program, ["edge"]) ==
               digest!(tmp, "p", @program, ["edge", "unread"])

      assert digest!(tmp, "p", @program, ["edge", "unread"]) == digest!(tmp, "p", @program, :all)
      assert digest!(tmp, "p", @program, ["edge"]) == digest!(tmp, "q", @program, ["edge"])
    end
  end

  describe "a program behind a #include" do
    @describetag :flowlog

    test "fails to compile with a note naming the line", %{tmp_dir: tmp} do
      File.write!(Path.join(tmp, "out.dl"), """
      .decl out(x: symbol)
      .output out
      """)

      rules = Path.join(tmp, "p.dl")

      File.write!(rules, """
      .decl edge(x: symbol, y: symbol) mutable
      .input edge
      #include "out.dl"
      out(x) :- edge(x, _).
      """)

      assert {:error, {:flowlog_program, _, diagnostic}} = Argus.FlowLog.input_relations(rules)
      assert diagnostic =~ "FlowLog reads `#include` as a comment"
      assert diagnostic =~ "p.dl:3"
    end
  end

  describe "stamped/2" do
    test "computes again once a file it read has moved, if only in content",
         %{tmp_dir: tmp} do
      file = Path.join(tmp, "input")
      File.write!(file, "one")
      key = {__MODULE__, make_ref()}
      compute = fn -> {[file], File.read!(file)} end

      assert Text.stamped(key, compute) == "one"
      File.write!(file, "two")
      # Within the second the value is trusted without a stat.
      assert Text.stamped(key, compute) == "one"

      Process.sleep(1_100)
      assert Text.stamped(key, compute) == "two"
    end
  end
end
