defmodule Herbrand.SealedTypesTest do
  @moduledoc """
  Sealed subtypes (`type name :: subtype(symbol), made_by: [spelled]`): a
  value of one is a column's, a constant, or made by a rule of a relation
  the type names. The checker refuses every other way a rule could make
  one (`H180`: a cast elsewhere, a computed value; `H028`: a value of the
  parent type), through a term, an equality and an inline relation alike,
  and the type is a plain subtype to everything after the checker.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Reference

  defmodule Base do
    @moduledoc false
    use Herbrand.Rules

    type name :: subtype(symbol), made_by: [spelled, read_name]
    type local :: subtype(name)
    type target :: named(name: name) | unknown()
    type place :: record(name: name, line: number)
    type serial :: subtype(number), made_by: []

    relation known(name: name), mode: :mutable
    input known
    relation raw(text: symbol), mode: :mutable
    input raw
    relation numbered(text: symbol, n: number), mode: :mutable
    input numbered

    # A string that came as text is a name, or the word that says none.
    relation spelled(text: symbol, target: target), inline: true

    rule spelled(text, t) do
      text != "dynamic"
      t = {:named, as(text, name)}
    end

    rule spelled(text, t) do
      text = "dynamic"
      t = {:unknown}
    end

    # A maker that is a relation of its own.
    relation read_name(text: symbol, name: name)
    rule read_name(text, as(text, name)), do: raw(text) and text != "dynamic"

    # Either way round: the name a target holds, or the target of a name.
    relation target_name(target: target, name: symbol), inline: true
    rule target_name(t, n), do: t = {:named, n}

    relation target(target: target)
    relation name(name: name)
    relation local(name: local)
    relation place(place: place)
    relation serial(n: serial)
    relation text(text: symbol)

    output target
    output name
    output local
    output serial
    output text
  end

  # The base's statements and the rules a source spells, as a program.
  defp program(source) do
    name = Module.concat(__MODULE__, "Case#{System.unique_integer([:positive])}")

    [{module, _binary}] =
      Code.compile_string("""
      defmodule #{inspect(name)} do
        use Herbrand.Rules
        include Herbrand.SealedTypesTest.Base
        #{source}
      end
      """)

    Link.link!(module)
  end

  defp errors(program), do: program |> Check.check() |> Enum.filter(&Diagnostic.error?/1)
  # The faults of the rules themselves: a program whose one rule is at
  # fault has no output anything derives, which is said too (`H023`).
  defp codes(source),
    do: (source |> program() |> errors() |> Enum.map(& &1.code) |> Enum.uniq()) -- ["H023"]

  describe "a value of a sealed type" do
    test "is a column's, a constant, or its makers', in every place" do
      assert codes("""
             rule name(n), do: known(n)
             rule name("written"), do: known(_)
             rule name(n), do: read_name(_, n)
             rule name(n), do: target({:named, n})
             rule name(n), do: place({n, _})
             rule target({:named, n}), do: known(n)
             rule target({:named, "written"}), do: known(_)
             rule target(t), do: raw(text) and spelled(text, t)
             rule target(t), do: known(n) and (t = {:named, n})
             rule place({n, 1}), do: known(n)
             rule local(as(n, local)), do: known(n) and raw(n)
             fact name("stated")
             """) == []
    end

    test "joins a column of its parent, and is then of the type" do
      assert codes("rule name(n), do: known(n) and raw(n)") == []
      assert codes("rule name(n), do: raw(n) and target({:named, n})") == []
    end

    test "flows on as its parent's" do
      assert codes("rule text(n), do: known(n)") == []
      assert codes("rule text(n), do: target(t) and target_name(t, n)") == []
    end
  end

  describe "a cast to a sealed type" do
    test "is refused outside the relations that make it" do
      assert [%Diagnostic{code: "H180", message: message, notes: [note], help: help}] =
               errors(program("rule name(as(text, name)), do: raw(text)"))

      assert message == "`as` makes a `name` of a value, and `name` is sealed"

      assert note ==
               "a `name` is read from a column of the type, written as a constant, or made by " <>
                 "a rule of `spelled` or `read_name`"

      assert help == "read the value from a column of `name`, or through `spelled` or `read_name`"
    end

    test "is refused wherever a rule writes it" do
      for source <- [
            "rule target({:named, as(text, name)}), do: raw(text)",
            "rule target(t), do: raw(text) and (t = {:named, as(text, name)})",
            "rule place({as(text, name), 1}), do: raw(text)",
            "rule text(text), do: raw(text) and (n = as(text, name)) and known(n)",
            "rule text(text), do: raw(text) and as(text, name) != \"x\"",
            "rule text(text), do: raw(text) and 0 < count(known(n) and (n = as(text, name)))",
            "rule name(as(text <> \"x\", name)), do: raw(text)"
          ] do
        assert codes(source) == ["H180"], source
      end
    end

    test "to a subtype of a sealed type is a cast to the sealed type" do
      assert codes("rule local(as(text, local)), do: raw(text)") == ["H180"]
    end

    test "is the makers' to write, the relation's own rules and no reader's" do
      # The inline maker's cast is its rule's, whichever rule reads it.
      assert codes("rule target(t), do: raw(text) and spelled(text, t)") == []

      # A rule of a maker that is no inline relation.
      assert codes("rule read_name(text, as(text, name)), do: numbered(text, _)") == []

      # A rule with a maker's head and another's: a cast in the maker's
      # head is the maker's, and one in the body is not the maker's alone.
      assert codes("rule [read_name(text, as(text, name)), text(text)], do: numbered(text, _)") ==
               []

      assert codes("""
             rule [read_name(text, n), text(text)] do
               numbered(text, _)
               n = as(text, name)
             end
             """) == ["H180"]
    end

    test "of a type that names no maker is refused everywhere" do
      assert [%Diagnostic{code: "H180", notes: [note], help: help}] =
               errors(program("rule serial(as(n, serial)), do: numbered(_, n)"))

      assert note =~ "no relation makes one"
      assert help == "read the value from a column of `serial`"
    end
  end

  describe "a value of the parent type" do
    test "is refused in a head, a term, an equality and through an inline relation" do
      for source <- [
            "rule name(text), do: raw(text)",
            "rule target({:named, text}), do: raw(text)",
            "rule target(t), do: raw(text) and (t = {:named, text})",
            "rule place({text, 1}), do: raw(text)",
            "rule name(n), do: raw(text) and (n = text)",
            # Read the other way round, an inline relation of a match builds.
            "rule target(t), do: raw(text) and target_name(t, text)"
          ] do
        assert codes(source) == ["H028"], source
      end
    end
  end

  describe "a value of the parent type, as it is reported" do
    test "is sent to the type's makers, and never to a cast" do
      assert [%Diagnostic{code: "H028", notes: notes, help: help} | _] =
               errors(program("rule name(text), do: raw(text)"))

      assert Enum.any?(notes, &(&1 =~ "made by a rule of `spelled` or `read_name`"))
      assert help =~ "read `text` from a column that is `name`"
      assert help =~ "`as(text, name)` is refused, since `name` is sealed"
    end

    test "is offered the cast where the type is not sealed" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule Herbrand.SealedTypesTest.Open do
          use Herbrand.Rules
          type name :: subtype(symbol)
          relation raw(text: symbol), mode: :mutable
          input raw
          relation name(name: name)
          output name
          rule name(text), do: raw(text)
        end
        """)

      assert [%Diagnostic{code: "H028", help: help}] = errors(Link.link!(module))
      assert help =~ "or write `as(text, name)` if it is one"
    end
  end

  describe "a computed value" do
    test "is refused where the type is held" do
      for source <- [
            "rule name(text <> \"x\"), do: raw(text)",
            "rule target({:named, text <> \"x\"}), do: raw(text)",
            "rule target(t), do: raw(text) and (t = {:named, text <> \"x\"})",
            "rule name(n), do: raw(text) and (n = text <> \"x\")",
            "rule place({to_string(n), 1}), do: numbered(_, n)",
            "rule serial(n + 1), do: numbered(_, n)",
            "rule serial(n), do: raw(_) and (n = count(raw(t)))"
          ] do
        assert codes(source) == ["H180"], source
      end
    end

    test "says what gives the type its values" do
      assert [%Diagnostic{code: "H180", message: message, notes: [note]}] =
               errors(program("rule name(text <> \"x\"), do: raw(text)"))

      assert message ==
               "a computed value is derived where `name.name` holds `name`, and `name` is sealed"

      assert note =~ "made by a rule of `spelled` or `read_name`"
    end

    test "fills a column of a subtype that is not sealed, as before" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.Open#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type id :: subtype(symbol)
          relation raw(text: symbol), mode: :mutable
          input raw
          relation made(id: id)
          rule made(text <> "x"), do: raw(text)
          rule made(as(text, id)), do: raw(text)
          output made
        end
        """)

      assert errors(Link.link!(module)) == []
    end
  end

  describe "the declaration" do
    test "is a subtype that names its makers" do
      decls = for %IR.TypeDecl{} = decl <- Base.__herbrand__(:ir).statements, do: decl

      assert %IR.TypeDecl{kind: :subtype, type: :symbol, made_by: ["spelled", "read_name"]} =
               Enum.find(decls, &(&1.name == "name"))

      assert %IR.TypeDecl{made_by: []} = Enum.find(decls, &(&1.name == "serial"))
      assert %IR.TypeDecl{made_by: nil} = Enum.find(decls, &(&1.name == "local"))
    end

    test "may be a closed type too" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.Both#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type restart :: one_of("permanent", "transient"), made_by: []
          relation raw(text: symbol), mode: :mutable
          input raw
          relation made(restart: restart)
          rule made(as(text, restart)), do: raw(text)
          rule made("permanet"), do: raw(_)
          output made
        end
        """)

      assert module |> Link.link!() |> errors() |> Enum.map(& &1.code) |> Enum.sort() ==
               ["H150", "H180"]
    end

    test "says how it is written when it is not" do
      for {source, message} <- [
            {"type t :: subtype(symbol), made_by: spelled", "lists the relations"},
            {"type t :: subtype(symbol), made_by: [1]", "names relations"},
            {"type t :: record(a: symbol), made_by: [spelled]", "seals a subtype"},
            {"type t :: a(x: symbol) | b(), made_by: []", "seals a subtype"},
            {"type t :: subtype(symbol), by: [spelled]", "a type's options are"}
          ] do
        assert_raise CompileError, ~r/#{Regex.escape(message)}/, fn ->
          Code.compile_string("""
          defmodule #{inspect(__MODULE__)}.Bad#{System.unique_integer([:positive])} do
            use Herbrand.Rules
            #{source}
          end
          """)
        end
      end
    end
  end

  describe "after the checker" do
    test "lowered for FlowLog the program is the one its text spells: no type names a maker" do
      program = program("rule target(t), do: raw(text) and spelled(text, t)")
      assert :sealed in Pass.used(program)

      lowered = Pass.lower(program, :flowlog)
      assert :sealed not in Pass.used(lowered)
      refute Enum.any?(lowered.statements, &match?(%IR.TypeDecl{made_by: [_ | _]}, &1))

      text = lowered |> Emit.emit() |> IO.iodata_to_binary()
      assert text =~ ".type name <: symbol"
      assert Herbrand.Dl.Parser.parse_string!(text).program == lowered

      # The reference engine holds sealed types, and is given the program as written.
      assert Pass.lower(program, :reference) == program
    end

    test "rows are as they were: a cast converts nothing, and an input's rows are not held" do
      program =
        program("""
        rule target(t), do: raw(text) and spelled(text, t)
        rule target({:named, n}), do: known(n)
        """)

      rows = %{"known" => [["a"], ["dynamic"]], "raw" => [["b"], ["dynamic"]], "numbered" => []}

      assert {:ok, %{"target" => target}} = Reference.solve(program, rows)

      assert Enum.sort(target) ==
               Enum.sort([[{:named, "a"}], [{:named, "b"}], [{:named, "dynamic"}], [{:unknown}]])
    end
  end
end
