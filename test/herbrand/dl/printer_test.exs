defmodule Herbrand.Dl.PrinterTest do
  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.Dl.Printer
  alias Herbrand.IR
  alias Herbrand.Link

  @declarations """
  .decl edge(from: symbol, to: symbol)
  .decl call(id: symbol, caller: symbol, callee: symbol, arity: number)
  .decl out(a: symbol, b: symbol)
  .decl one(a: symbol)
  .decl ready()
  """

  # The module `source` is written as, compiled; and the text of its
  # statements after `skip` lines of declarations.
  defp printed(source, opts \\ []) do
    module = Module.concat(__MODULE__, "M#{System.unique_integer([:positive])}")
    printed = Printer.print_string(source, [module: module] ++ opts)
    [{^module, _beam}] = Code.compile_string(printed.source)
    printed
  end

  # The rules of `rules` written over the shared declarations, without the
  # module's frame and the declarations.
  defp rules(rules) do
    printed = printed(@declarations <> rules)
    assert_faithful(printed, @declarations <> rules)

    printed.source
    |> String.split("\n")
    |> Enum.drop(8)
    |> Enum.drop(-2)
    |> Enum.map_join("\n", &String.replace_prefix(&1, "  ", ""))
    |> String.trim()
  end

  # The module holds the IR the printer says it will, links back to the
  # program it was written from, and is written the same from its own IR.
  defp assert_faithful(printed, source) do
    assert printed.module.__herbrand__(:ir) == printed.unit
    assert printed.module.__herbrand__(:docs) == printed.docs
    assert Link.link!(printed.module) == Parser.parse_string!(source).program

    parsed = Parser.parse_string!(source, includes: :keep)

    again =
      Printer.print(%{parsed | program: printed.unit, docs: printed.docs}, module: printed.module)

    assert again.source == printed.source
  end

  describe "declarations" do
    test "a file's frame: its header, relations with docs, modes and directives" do
      source = """
      // The call graph.
      //
      // Read by every analysis.

      // An edge.
      .decl edge(from: symbol, to: symbol) mutable
      .input edge
      // Depth "so far"; \\ and \#{x} are kept.
      // On two lines.
      .decl depth(func: symbol, depth: min<number>, permille: max<number>, big: int64)
      .decl ready()
      .output depth(filename="depth.facts")
      .output edge
      .limitsize depth(n=100)
      """

      printed = printed(source)

      assert printed.source == """
             defmodule #{inspect(printed.module)} do
               @moduledoc \"\"\"
               The call graph.

               Read by every analysis.
               \"\"\"

               use Herbrand.Rules

               @doc "An edge."
               input edge(from: symbol, to: symbol)

               @doc \"\"\"
               Depth "so far"; \\\\ and \\\#{x} are kept.
               On two lines.
               \"\"\"
               relation depth(func: symbol, depth: min(number), permille: max(number), big: int64)
               relation ready()
               output depth, file: "depth.facts"
               output edge
               limit depth, 100
             end
             """

      assert printed.docs == %{
               [0] => "An edge.",
               [2] => "Depth \"so far\"; \\ and \#{x} are kept.\nOn two lines."
             }

      assert_faithful(printed, source)
    end

    test "a header glued to the first relation is the module's, not the relation's" do
      printed = printed("// About the file.\n.decl a(x: symbol)\n")
      assert printed.source =~ ~s(@moduledoc "About the file."\n)
      assert printed.docs == %{}
    end

    test "named tuple types, used before they are declared and nested" do
      source = """
      .decl table(owner: symbol, table: EtsTable)
      .type EtsTable = (kind: symbol, ident: Ident)
      .type Ident = (name: symbol, arity: number)
      """

      printed = printed(source)

      assert printed.source =~ """
               relation table(owner: symbol, table: EtsTable)
               type EtsTable :: record(kind: symbol, ident: Ident)
               type Ident :: record(name: symbol, arity: number)
             """

      assert_faithful(printed, source)
    end
  end

  describe "atoms" do
    test "fields are named over three columns or with a wildcard, and wildcards left out" do
      assert rules("""
             out(a, b) :- edge(a, b), call(a, a, b, 1), call(_, a, _, 2), edge(a, _), edge(_, _), ready().
             """) == """
             rule out(a, b) do
               edge(a, b)
               call(id: a, caller: a, callee: b, arity: 1)
               call(caller: a, arity: 2)
               edge(from: a)
               edge()
               ready()
             end\
             """
    end

    test "a head wider than three columns names its fields" do
      assert rules(~S|call(a, b, cat(a, b), 0) :- edge(a, b).|) == """
             rule call(id: a, caller: b, callee: a <> b, arity: 0), do: edge(a, b)\
             """
    end

    test "several heads" do
      assert rules("out(a, b), one(a) :- edge(a, b).") == """
             rule [out(a, b), one(a)], do: edge(a, b)\
             """
    end

    test "a field Elixir reserves is a keyword all the same" do
      source = """
      .decl runs_after(before: symbol, after: symbol)
      .decl first(before: symbol)
      first(b) :- runs_after(b, _).
      first(b) :- runs_after(_, b).
      """

      printed = printed(source)
      assert printed.source =~ "relation runs_after(before: symbol, after: symbol)"
      assert printed.source =~ "rule first(b), do: runs_after(after: b)"
      assert_faithful(printed, source)
    end
  end

  describe "literals" do
    test "negation, string constraints and comparisons" do
      assert rules("""
             out(a, b) :- edge(a, b), !edge(b, a), !call(_, a, _, _), match("x.*", a),
               !contains("y", b), a != b, a < b, a <= b, a > b, a >= b.
             """) == """
             rule out(a, b) do
               edge(a, b)
               not edge(b, a)
               not call(caller: a)
               matches?(a, "x.*")
               not contains?(b, "y")
               a != b
               a < b
               a <= b
               a > b
               a >= b
             end\
             """
    end

    test "equality binds with `=` from a variable or a pattern, and tests with `==` otherwise" do
      assert rules("""
             out(a, b) :- edge(a, t), b = cat(a, "x"), (c, _) = (a, t), "k" = a, strlen(a) = 3, c = a.
             """) == """
             rule out(a, b) do
               edge(a, t)
               b = a <> "x"
               {c, _} = {a, t}
               "k" == a
               strlen(a) == 3
               c = a
             end\
             """
    end

    test "a subtype and a cast" do
      source = """
      .type func_id <: symbol
      .decl function(id: func_id)
      .decl named(name: symbol)
      function(as(n, func_id)) :- named(n), as((n), symbol) != "x".
      """

      printed = printed(source)

      assert printed.source =~ """
               type func_id :: subtype(symbol)
               relation function(id: func_id)
               relation named(name: symbol)
             """

      assert printed.source =~ """
               rule function(as(n, func_id)) do
                 named(n)
                 as(n, symbol) != "x"
               end
             """

      assert_faithful(printed, source)
    end

    test "both forms of count" do
      assert rules("""
             out(a, b) :- edge(a, b), n = count : call(_, a, _, _), count : edge(a, m) = 1, n > 0.
             """) == """
             rule out(a, b) do
               edge(a, b)
               n = count(call(caller: a))
               count(edge(a, m)) == 1
               n > 0
             end\
             """
    end

    test "a sum, a least and a greatest over a body, and a count over several literals" do
      assert rules("""
             out(a, b) :-
               edge(a, b),
               first = min m : { edge(a, m), m >= b },
               last = max m : edge(a, m),
               total = sum m : { edge(a, m), one(m) },
               n = count : { edge(a, m), m != b },
               first < last, total > n.
             """) == """
             rule out(a, b) do
               edge(a, b)
               first = min(m, over: edge(a, m) and m >= b)
               last = max(m, over: edge(a, m))
               total = sum(m, over: edge(a, m) and one(m))
               n = count(edge(a, m) and m != b)
               first < last
               total > n
             end\
             """
    end

    test "disjunctions: conjunctions inside, an equality inside, one nested, one in a group" do
      assert rules("""
             out(a, b) :-
               edge(a, b),
               (one(a) ; one(b), !ready() ; b = "k"),
               (one(a) ; (one(b) ; ready())),
               (one(a), (one(b) ; a != b) ; ready()).
             """) == """
             rule out(a, b) do
               edge(a, b)
               one(a) or (one(b) and not ready()) or (b = "k")
               one(a) or (one(b) or ready())
               (one(a) and (one(b) or a != b)) or ready()
             end\
             """
    end

    test "a disjunction opening with a lone disjunction has no spelling" do
      error =
        assert_raise Printer.Error, fn ->
          printed(@declarations <> "out(a, b) :- edge(a, b), ((one(a) ; one(b)) ; ready()).")
        end

      assert error.line == 6
      assert error.message =~ "first alternative is a lone disjunction"
    end
  end

  describe "what FlowLog's text does not spell" do
    test "a type's members, makers and limit, a union and a list are written" do
      # A file has no word for any of them: they are printed from the IR
      # a compiled module holds.
      parsed =
        Parser.parse_string!("""
        .type restart <: symbol
        .type name <: symbol
        .type where = symbol
        .type path = symbol
        .type plain <: symbol
        """)

      [restart, name, where, path, plain] = parsed.program.statements

      held = [
        %{restart | members: ["permanent", "temporary"]},
        %{name | made_by: ["spelled", "one.read"]},
        %{
          where
          | type: {:union, [{"at", [{"site", :symbol}]}, {"nowhere", []}]},
            bound: 1_000
        },
        %{path | type: {:list, {:named, "where"}, 4}},
        plain
      ]

      module = Module.concat(__MODULE__, "M#{System.unique_integer([:positive])}")
      printed = Printer.print(%{parsed | program: %IR.Program{statements: held}}, module: module)

      assert printed.source =~ ~s|type restart :: one_of("permanent", "temporary")\n|
      assert printed.source =~ "type name :: subtype(symbol), made_by: [spelled, one.read]\n"
      assert printed.source =~ "type where :: at(site: symbol) \| nowhere(), bound: 1000\n"
      assert printed.source =~ "type path :: list(where, max: 4)\n"
      assert printed.source =~ "type plain :: subtype(symbol)\n"
    end

    test "a type that lists members and is no subtype is refused by name" do
      parsed = Parser.parse_string!(".type where = symbol\n")
      [where] = parsed.program.statements
      held = %IR.Program{statements: [%{where | members: ["a"]}]}

      assert_raise Printer.Error, ~r/`where` lists members and is no subtype/, fn ->
        Printer.print(%{parsed | program: held}, module: __MODULE__.Refused)
      end
    end

    test "a preference, a rule's tier and a witness column are written, and read back" do
      source = """
      .decl call(func: symbol, site: symbol) mutable
      .input call
      .decl site(func: symbol, at: symbol)
      .decl first(func: symbol, len: min<number>, at: symbol)
      .decl all(at: symbol)
      site(f, s) :- call(f, s).
      site(f, "") :- call(f, _), call(_, f).
      all(s) :- site(_, s).
      all("") :- call(_, _).
      first(f, strlen(s), s) :- site(f, s).
      """

      marks = [
        prefer: %{"site" => ["func"], "all" => []},
        tiers: %{"site" => [0, 1], "all" => [0, 2]},
        witness: %{"first" => ["at"]}
      ]

      parsed = Parser.parse_string!(source, includes: :keep)
      marked = %{parsed | program: Herbrand.Conformance.mark(parsed.program, marks)}
      module = Module.concat(__MODULE__, "M#{System.unique_integer([:positive])}")
      printed = Printer.print(marked, module: module)

      assert printed.source =~ "relation site(func: symbol, at: symbol), prefer: [by: [:func]]\n"
      assert printed.source =~ "relation all(at: symbol), prefer: [by: []]\n"

      assert printed.source =~
               "relation first(func: symbol, len: min(number), at: witness(symbol))\n"

      assert printed.source =~ ~s|rule all(""), tier: 2, do: call(_, _)\n|

      assert printed.source =~ """
               rule site(f, ""), tier: 1 do
                 call(f, _)
                 call(_, f)
               end
             """

      [{^module, _beam}] = Code.compile_string(printed.source)
      assert module.__herbrand__(:ir) == printed.unit

      assert Link.link!(module) ==
               Herbrand.Conformance.mark(Parser.parse_string!(source).program, marks)
    end
  end

  describe "values" do
    test "arithmetic keeps its tree" do
      assert rules("""
             .decl n(x: number, y: number)
             n(a + b * 2 - 1, (a + b) * (a - (b - 1))) :- n(a, b), a - -1 > b.
             """) == """
             relation n(x: number, y: number)

             rule n(a + b * 2 - 1, (a + b) * (a - (b - 1))) do
               n(a, b)
               a - -1 > b
             end\
             """
    end

    test "a bit operation is a call of two values, by FlowLog's word for it" do
      source =
        @declarations <>
          """
          .decl bits(x: number, y: number)
          bits(a band 15 bor 1, (a bxor b) bshl 2) :- bits(a, b), a bshr 1 != b bshru 1.
          """

      printed = printed(source)

      assert printed.source =~ """
               rule bits(bor(band(a, 15), 1), bshl(bxor(a, b), 2)) do
                 bits(a, b)
                 bshr(a, 1) != bshru(b, 1)
               end
             """

      assert_faithful(printed, source)
    end

    test "concatenation nests to the right bare and to the left in parentheses" do
      assert rules("""
             out(cat("p", cat(a, b)), cat(cat(a, "-"), to_string(b))) :- edge(a, b).
             """) == """
             rule out("p" <> a <> b, (a <> "-") <> to_string(b)), do: edge(a, b)\
             """
    end

    test "tuples in heads and patterns, and strings with every escape" do
      source =
        ~S"""
        .type Pair = (a: symbol, b: symbol)
        .decl pairs(p: Pair, n: number)
        .decl flat(a: symbol, b: symbol)
        pairs((a, b), 1) :- flat(a, b).
        flat(a, b) :- pairs(p, _), (a, b) = p.
        flat(a, "q\"\\#{a}{ # % ; :- é") :- pairs(p, _), p = (a, _).
        """

      printed = printed(source)

      assert printed.source =~ ~S"""
               rule pairs({a, b}, 1), do: flat(a, b)

               rule flat(a, b) do
                 pairs(p: p)
                 {a, b} = p
               end

               rule flat(a, "q\"\\\#{a}{ # % ; :- é") do
                 pairs(p: p)
                 p = {a, _}
               end
             """

      assert_faithful(printed, source)
    end

    test "a variable Elixir reserves is renamed and reported" do
      printed =
        printed(@declarations <> "out(end, end_) :- edge(end, end_), one(nil), !one(nil).\n")

      assert printed.renamed == [{6, "end", "end__"}, {6, "nil", "nil_"}]

      assert printed.source =~
               "rule out(end__, end_) do\n    edge(end__, end_)\n    one(nil_)\n    not one(nil_)"
    end

    test "what the printer does not write is refused by name, and not laid on the language" do
      for {body, message} <- [
            {"n = 4 / 2",
             "the printer does not write this BinOp yet, which a rule module spells"},
            {"n = 1.5", "the printer does not write this Float yet, which a rule module spells"}
          ] do
        error =
          assert_raise Printer.Error, fn ->
            printed(@declarations <> "one(a) :- one(a), #{body}.")
          end

        assert error.message =~ message
        assert Exception.message(error) =~ "nofile:6: "
      end
    end
  end

  describe "facts" do
    test "a run of one relation is a table; one alone, an instance's and a wide one are facts" do
      source = """
      .decl kind(k: symbol, n: number)
      .decl wide(a: symbol, b: symbol, c: symbol, d: number)
      .comp Reach { .decl limit(n: number) }
      .init walk = Reach
      kind("a", 1).
      kind("b", -2).
      kind("c", 3).

      kind("d", 4).
      walk.limit(3).
      walk.limit(4).
      wide("a", "b", "c", 1).
      wide("a", "b", "c", 2).

      wide("a", "b", "c", 3).
      ready().
      """

      printed = printed(".decl ready()\n" <> source)

      assert printed.source =~ """
               instance walk = Reach
               facts kind: [{"a", 1}, {"b", -2}, {"c", 3}]

               fact kind("d", 4)
               fact walk.limit(3)
               fact walk.limit(4)
               facts wide: [{"a", "b", "c", 1}, {"a", "b", "c", 2}]

               fact wide(a: "a", b: "b", c: "c", d: 3)
               fact ready()
             end
             """

      assert_faithful(printed, ".decl ready()\n" <> source)
    end
  end

  describe "components" do
    test "inheritance, instances inside components, nested paths and a shadowed relation" do
      source = """
      .decl edge(from: symbol, to: symbol)
      .decl decides(func: symbol, site: symbol, kind: symbol, arity: number)
      .comp Backward {
        .decl seed(func: symbol, target: symbol)
        .decl reaches(func: symbol, target: symbol, depth: min<number>)
        .decl decides(func: symbol)
        reaches(f, t, 0) :- seed(f, t).
        decides(f) :- reaches(f, _, _).
      }
      .comp Walk : Backward {
        reaches(f, t, d + 1) :- edge(f, g), reaches(g, t, d).
      }
      .comp Runs {
        .init walk = Walk
        .decl started(func: symbol)
        walk.seed(f, f) :- started(f).
      }
      .init runs = Runs
      .decl out(func: symbol)
      out(f) :- runs.walk.reaches(f, _, 0), !runs.walk.decides(f), decides(f, _, _, _).
      runs.walk.seed("a", "b").
      runs.started("main").
      .limitsize runs.walk.reaches(n=10)
      .output runs.walk.reaches
      """

      printed = printed(source)

      assert printed.source =~ """
               component Backward do
                 relation seed(func: symbol, target: symbol)
                 relation reaches(func: symbol, target: symbol, depth: min(number))
                 relation decides(func: symbol)
                 rule reaches(f, t, 0), do: seed(f, t)
                 rule decides(f), do: reaches(func: f)
               end

               component Walk, extends: Backward do
                 rule reaches(f, t, d + 1) do
                   edge(f, g)
                   reaches(g, t, d)
                 end
               end

               component Runs do
                 instance walk = Walk
                 relation started(func: symbol)
                 rule walk.seed(f, f), do: started(f)
               end

               instance runs = Runs
               relation out(func: symbol)

               rule out(f) do
                 runs.walk.reaches(func: f, depth: 0)
                 not runs.walk.decides(f)
                 decides(func: f)
               end

               fact runs.walk.seed("a", "b")
               fact runs.started("main")
               limit runs.walk.reaches, 10
               output runs.walk.reaches
             end
             """

      assert_faithful(printed, source)
    end
  end

  describe "comments" do
    test "stay where they stood: sections, above rules, inside bodies, after tokens, at the end" do
      source = """
      // Header.

      // ── Section ──

      .decl a(x: symbol) // trailing a declaration
      .decl b(x: symbol)
      // Why this rule.
      a(x) :- // trailing the head
        b(x), // trailing a literal
        // Before a literal.
        !a(x),
        (b(x) ;
         // Inside a group.
         a(x)).
      b("k"). // first
      b("l").
      .comp C {
        // Above a relation.
        .decl c(x: symbol)
        // Closing it.
      }
      .init c = C
      // The end.
      """

      printed = printed(source)

      assert printed.source == """
             defmodule #{inspect(printed.module)} do
               @moduledoc "Header."

               use Herbrand.Rules

               # ── Section ──

               # trailing a declaration
               relation a(x: symbol)
               relation b(x: symbol)
               # Why this rule.
               rule a(x) do
                 # trailing the head
                 # trailing a literal
                 b(x)
                 # Before a literal.
                 not a(x)
                 # Inside a group.
                 b(x) or a(x)
               end

               facts b: [
                       # first
                       {"k"},
                       {"l"}
                     ]

               component C do
                 @doc "Above a relation."
                 relation c(x: symbol)
                 # Closing it.
               end

               instance c = C
               # The end.
             end
             """

      assert_faithful(printed, source)
    end
  end

  describe "a tree of files" do
    @describetag :tmp_dir

    test "modules are named by path, includes by module, and fragments resolve through programs",
         %{tmp_dir: dir} do
      File.mkdir_p!(Path.join(dir, "lib/deep_dir"))

      File.write!(Path.join(dir, "base.dl"), """
      .decl call(id: symbol, caller: symbol, callee: symbol, arity: number)
      """)

      # A fragment: it declares nothing of what it reads.
      File.write!(Path.join(dir, "lib/deep_dir/calls_rules.dl"), """
      .decl calls(f: symbol, g: symbol)
      calls(f, g) :- call(_, f, g, _).
      """)

      File.write!(Path.join(dir, "main.dl"), """
      .include "base.dl"
      .include "lib/deep_dir/calls_rules.dl"
      .output calls
      """)

      assert [base, fragment, main] = Printer.print_tree(dir, prefix: My.Rules)
      assert base.module == My.Rules.Base
      assert fragment.module == My.Rules.Lib.DeepDir.CallsRules
      assert main.module == My.Rules.Main
      assert fragment.source =~ "rule calls(f, g), do: call(caller: f, callee: g)"

      assert main.source =~ """
               include My.Rules.Base
               include My.Rules.Lib.DeepDir.CallsRules
               output calls
             """

      assert [
               %IR.Include{unit: My.Rules.Base},
               %IR.Include{unit: My.Rules.Lib.DeepDir.CallsRules},
               _
             ] =
               main.unit.statements
    end

    test "two programs that resolve one atom to different fields are refused", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "shared.dl"), ".decl out(x: symbol)\nout(x) :- src(x, _).\n")

      File.write!(Path.join(dir, "one.dl"), """
      .decl src(name: symbol, n: number)
      .include "shared.dl"
      """)

      File.write!(Path.join(dir, "two.dl"), """
      .decl src(id: symbol, kind: symbol)
      .include "shared.dl"
      """)

      error = assert_raise Printer.Error, fn -> Printer.print_tree(dir, prefix: My.Rules) end
      assert error.file == Path.join(dir, "shared.dl")
      assert error.line == 2
      assert error.message =~ "`src` is a relation of (name, n)"
      assert error.message =~ "and a relation of (id, kind)"
    end

    test "a fragment no program given includes is refused", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "main.dl"), ".decl src(a: symbol, b: symbol)\n")
      File.write!(Path.join(dir, "loose.dl"), ".decl out(x: symbol)\nout(x) :- src(x, _).\n")

      error =
        assert_raise Printer.Error, fn ->
          Printer.print_tree(dir, prefix: My.Rules, programs: ["main.dl"])
        end

      assert error.message =~ "`out` resolves to no declaration in any program given"
    end
  end

  test "the module name is the prefix and the path's parts" do
    assert Printer.module_name(MyApp.Rules, "clientlib/calls.dl") == MyApp.Rules.Clientlib.Calls

    assert Printer.module_name(MyApp.Rules, "analyses/shutdown/cleanup.dl") ==
             MyApp.Rules.Analyses.Shutdown.Cleanup

    assert Printer.module_name(MyApp.Rules, "base.dl") == MyApp.Rules.Base

    assert Printer.module_name(MyApp.Rules, "points_to_field_insensitive.dl") ==
             MyApp.Rules.PointsToFieldInsensitive
  end
end
