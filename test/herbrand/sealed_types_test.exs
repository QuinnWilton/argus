defmodule Herbrand.SealedTypesTest do
  @moduledoc """
  Sealed subtypes (`type name :: subtype(symbol), made_by: [spelled]`): a
  value of one is an input's, stated by a fact, or made by a rule of a
  relation the type names. The checker refuses every other way a rule
  could make one (`H180`: a cast or a constant elsewhere, a computed
  value; `H028`:
  a value of the parent type), through a term, a record, an equality and
  an inline relation alike, and the type is a plain subtype to
  everything after the checker.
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

    type name :: subtype(symbol), made_by: [spelled, read_name, stated]
    type local :: subtype(name)
    type target :: named(name: name) | unknown()
    type place :: record(name: name, line: number)
    type spot :: record(text: symbol, line: number)
    type names :: list(name)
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

    # A maker that states names as constants, by a fact and by a rule.
    relation stated(name: name)
    fact stated("stated")
    rule stated("written"), do: known(_)

    # Either way round: the name a target holds, or the target of a name.
    relation target_name(target: target, name: symbol), inline: true
    rule target_name(t, n), do: t = {:named, n}

    relation target(target: target)
    relation name(name: name)
    relation local(name: local)
    relation place(place: place)
    relation spot(spot: spot)
    rule spot({text, 1}), do: raw(text)
    relation names(names: names)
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

  defp errors(program), do: program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)
  # The faults of the rules themselves: a program whose one rule is at
  # fault has no output anything derives, which is said too (`H023`).
  defp codes(source),
    do: (source |> program() |> errors() |> Enum.map(& &1.code) |> Enum.uniq()) -- ["H023"]

  describe "a value of a sealed type" do
    test "is a column's or its makers', in every place" do
      assert codes("""
             rule name(n), do: known(n)
             rule name(n), do: stated(n)
             rule name(n), do: read_name(_, n)
             rule name(n), do: target({:named, n})
             rule name(n), do: place({n, _})
             rule target({:named, n}), do: known(n)
             rule target({:named, n}), do: stated(n)
             rule target(t), do: raw(text) and spelled(text, t)
             rule target(t), do: known(n) and (t = {:named, n})
             rule place({n, 1}), do: known(n)
             rule local(as(n, local)), do: known(n) and raw(n)
             rule stated(n), do: known(n) and (n = "held")
             fact stated("more")
             """) == []
    end

    test "is compared with a constant by any rule: a test makes nothing" do
      assert codes("""
             rule name(n), do: known(n) and n != "dynamic"
             rule name(n), do: known(n) and (n = "main")
             rule text("found"), do: known("main")
             rule text("none"), do: raw(_) and not known("main")
             rule text(t), do: target(tt) and (tt = {:named, "main"}) and raw(t)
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

  describe "a constant written where a sealed type is held" do
    test "is refused in a rule outside the relations that make it, in a head, a term and a record" do
      for source <- [
            ~s|rule name("written"), do: known(_)|,
            ~s|rule target({:named, "written"}), do: known(_)|,
            ~s|rule place({"written", 1}), do: known(_)|,
            ~s|rule name(n), do: raw(_) and (n = "written")|,
            ~s|rule target(t), do: raw(_) and (t = {:named, "written"})|,
            ~s|rule local("written"), do: known(_)|,
            ~s|rule serial(7), do: raw(_)|,
            # A maker's fact gives no other relation's rule the word.
            ~s|fact stated("more")\nrule name("more"), do: known(_)|
          ] do
        assert codes(source) == ["H180"], source
      end
    end

    test "is stated by a fact of any relation: a fact derives nothing" do
      for source <- [
            ~s|fact name("stated")|,
            ~s|fact target({:named, "stated"})|,
            ~s|fact names(["one", "two"])|,
            ~s|fact local("stated")|,
            ~s|fact serial(7)|,
            ~s|facts name: [{"one"}, {"two"}]|
          ] do
        assert codes(source) == [], source
      end
    end

    test "says where the type's constants are stated" do
      assert [
               %Diagnostic{
                 code: "H180",
                 message: message,
                 label: label,
                 notes: [note],
                 help: help
               }
             ] =
               errors(program(~s|rule name("written"), do: known(_)|))

      assert message ==
               "a constant is written where `name.name` holds `name`, and `name` is sealed"

      assert label == "`name` is no maker of `name`"
      assert note =~ "made by a rule of `spelled`, `read_name` or `stated`"

      assert help =~ "state the constant in a fact and read it from that column"
      assert help =~ "in a rule of `spelled`, `read_name` or `stated`"

      assert [%Diagnostic{code: "H180", notes: [note], help: help} | _] =
               errors(program("rule serial(7), do: raw(_)"))

      assert note =~ "no relation's rules make one"
      assert help =~ "state the constant in a fact and read it from that column"
      assert help =~ "name the relation whose rules write it in the type's `made_by:`"
    end

    test "written by an inline maker's rule is that rule's, whichever rule reads it" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.Wild#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type name :: subtype(symbol), made_by: [wild]
          relation raw(text: symbol), mode: :mutable
          input raw
          relation wild(name: name), inline: true
          rule wild(n), do: n = "*"
          relation name(name: name)
          rule name(n), do: raw(_) and wild(n)
          output name
        end
        """)

      assert errors(Link.link!(module)) == []
    end
  end

  describe "a cast to a sealed type" do
    test "is refused outside the relations that make it" do
      assert [%Diagnostic{code: "H180", message: message, notes: [note], help: help}] =
               errors(program("rule name(as(text, name)), do: raw(text)"))

      assert message == "`as` makes a `name` of a value, and `name` is sealed"

      assert note ==
               "a `name` is read from a column of the type, which an input or a fact fills, " <>
                 "or made by a rule of `spelled`, `read_name` or `stated`, where alone a cast " <>
                 "or a constant gives one"

      assert help ==
               "read the value from a column of `name`, or through `spelled`, `read_name` or `stated`"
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

    test "to a type that holds a sealed type is a cast to it of what stands there" do
      for source <- [
            # A record written in the cast: its component is made a name.
            "rule place(as({text, 1}, place)), do: raw(text)",
            ~s|rule place(as({"written", 1}, place)), do: raw(_)|,
            # A record of another type of the same fields, read whole.
            "rule place(as(s, place)), do: spot(s)",
            "rule place(p), do: spot(s) and (p = as(s, place))",
            # A list of the type, written in the cast and read whole.
            "rule names(as([text], names)), do: raw(text)",
            "rule names(as([n, text], names)), do: known(n) and raw(text)"
          ] do
        assert codes(source) == ["H180"], source
      end

      # The leak the cast would open: a name nobody made, read back out.
      assert codes("""
             rule place(as({text, 1}, place)), do: raw(text)
             rule name(n), do: place({n, _})
             """) == ["H180"]
    end

    test "to a type that holds a sealed type is no cast to it where the values are of it already" do
      assert codes("""
             rule place(as({n, 1}, place)), do: known(n)
             rule place(as(p, place)), do: place(p)
             rule names(as([n], names)), do: known(n)
             rule names(as([n | rest], names)), do: known(n) and names(rest)
             rule spot(as({text, 2}, spot)), do: raw(text)
             """) == []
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

      assert note =~ "no relation's rules make one"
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

      assert Enum.any?(notes, &(&1 =~ "made by a rule of `spelled`, `read_name` or `stated`"))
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

      assert note =~ "made by a rule of `spelled`, `read_name` or `stated`"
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

      assert %IR.TypeDecl{
               kind: :subtype,
               type: :symbol,
               made_by: ["spelled", "read_name", "stated"]
             } =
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

      # The cast, the constant that is no member, and that constant
      # again as one no relation makes.
      assert module |> Link.link!() |> errors() |> Enum.map(& &1.code) |> Enum.sort() ==
               ["H150", "H180", "H180"]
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

  describe "in a component" do
    defp component(body) do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.Scoped#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          relation raw(text: symbol), mode: :mutable
          input raw
          type id :: subtype(number)
          component C do
            #{body}
          end
          instance w = C
          instance v = C
        end
        """)

      Link.link!(module)
    end

    test "a cast names the component's own type, whatever the top level declares" do
      program =
        component("""
        type id :: subtype(symbol)
        relation r(x: id)
        rule r(as(s, id)), do: raw(s)
        output r
        """)

      assert errors(program) == []

      assert Reference.solve(Herbrand.Test.Answers.check!(program), %{"raw" => [["a"]]}) ==
               {:ok, %{"w.r" => [["a"]], "v.r" => [["a"]]}}

      # Lowered with its components instantiated, the cast still names
      # the instance's type.
      lowered = Pass.lower(Herbrand.Test.Answers.check!(program), []).program
      assert errors(lowered) == []
    end

    test "a sealed type's makers are the component's relations, in each instance" do
      program =
        component("""
        type id :: subtype(symbol), made_by: [mk]
        relation mk(x: id)
        rule mk(as(s, id)), do: raw(s)
        relation r(x: id)
        rule r(x), do: mk(x)
        output r
        """)

      assert errors(program) == []

      assert Reference.solve(Herbrand.Test.Answers.check!(program), %{"raw" => [["a"]]}) ==
               {:ok, %{"w.r" => [["a"]], "v.r" => [["a"]]}}

      # A rule of the component that is no maker is refused, once for
      # the rule and with the instances it is made in.
      refused =
        component("""
        type id :: subtype(symbol), made_by: [mk]
        relation mk(x: id)
        relation r(x: id)
        rule r(as(s, id)), do: raw(s)
        output r
        """)

      assert refused |> errors() |> Enum.map(& &1.code) |> Enum.uniq() == ["H180"]
    end
  end

  describe "a maker that is no relation" do
    test "is said where a rule is refused for it, with the nearest name" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.Misspelt#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          relation raw(text: symbol), mode: :mutable
          input raw
          type id :: subtype(symbol), made_by: [spelld]
          relation spelled(x: id)
          rule spelled(as(x, id)), do: raw(x)
          output spelled
        end
        """)

      assert [%Diagnostic{code: "H180", notes: notes}] = errors(Link.link!(module))

      assert Enum.any?(notes, fn note ->
               note =~ "`made_by:` of `id` names `spelld`" and
                 note =~ "no relation of the program" and note =~ "did you mean `spelled`?"
             end)
    end

    test "is no fault of a program that only reads the type" do
      # A type declared for several programs names a maker only some of
      # them hold: one without it makes no value of the type, and reads
      # the inputs' and nothing else.
      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.Reads#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type id :: subtype(symbol), made_by: [made_elsewhere]
          relation known(x: id), mode: :mutable
          input known
          relation out(x: id)
          rule out(x), do: known(x)
          output out
        end
        """)

      assert errors(Link.link!(module)) == []
    end
  end

  describe "after the checker" do
    test "lowered for FlowLog the program is the one its text spells: no type names a maker" do
      program = program("rule target(t), do: raw(text) and spelled(text, t)")
      assert :sealed in Pass.used(program)

      lowered = Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog).program
      assert :sealed not in Pass.used(lowered)
      refute Enum.any?(lowered.statements, &match?(%IR.TypeDecl{made_by: [_ | _]}, &1))

      text = lowered |> Emit.emit() |> IO.iodata_to_binary()
      assert text =~ ".type name <: symbol"
      assert Herbrand.Dl.Parser.parse_string!(text).program == lowered

      # The reference engine holds sealed types, and is given the program as written.
      assert Pass.lower(Herbrand.Test.Answers.check!(program), :reference).program == program
    end

    test "rows are as they were: a cast converts nothing, and an input's rows are not held" do
      program =
        program("""
        rule target(t), do: raw(text) and spelled(text, t)
        rule target({:named, n}), do: known(n)
        """)

      rows = %{"known" => [["a"], ["dynamic"]], "raw" => [["b"], ["dynamic"]], "numbered" => []}

      assert {:ok, %{"target" => target}} =
               Reference.solve(Herbrand.Test.Answers.check!(program), rows)

      assert Enum.sort(target) ==
               Enum.sort([[{:named, "a"}], [{:named, "b"}], [{:named, "dynamic"}], [{:unknown}]])
    end
  end
end
