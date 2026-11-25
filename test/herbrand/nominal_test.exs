defmodule Herbrand.NominalTest do
  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Link
  alias Herbrand.Nominal

  defmodule Facts do
    use Herbrand.Rules

    type func_id :: subtype(symbol)
    type instr_id :: subtype(symbol)

    input function(id: func_id, name: symbol)

    input instruction(id: instr_id, func: func_id, op: symbol)
  end

  # A stage: what it writes, another program reads under the file's name.
  defmodule Stage do
    use Herbrand.Rules

    include Herbrand.NominalTest.Facts

    relation calls(caller: symbol, site: symbol)
    rule calls(f, i), do: instruction(id: i, func: f, op: "call")
    output calls, file: "staged_calls.facts"
  end

  defmodule Reader do
    use Herbrand.Rules

    include Herbrand.NominalTest.Facts

    input staged_calls(caller: symbol, site: symbol)

    # One subtype reaches each column, the second through a recursion.
    relation caller(func: symbol)
    rule caller(f), do: staged_calls(caller: f)

    relation chain(from: symbol, to: symbol)
    rule chain(i, i), do: staged_calls(site: i)

    rule chain(i, k) do
      chain(i, j)
      chain(j, k)
    end

    # Either kind, told apart by a column beside it.
    relation anchor(kind: symbol, at: symbol)
    rule anchor("site", i), do: staged_calls(site: i)
    rule anchor("func", f), do: staged_calls(caller: f)

    # A function, or whatever an anchor is.
    relation anchored(at: symbol)
    rule anchored(a), do: anchor(at: a)
    rule anchored(f), do: function(id: f)

    # A function, or a string made of a name.
    relation shown(func: symbol)
    rule shown(f), do: function(id: f)

    rule shown(l) do
      function(name: n)
      l = n <> "/0"
    end

    # A function, or a name, which is given as a plain string.
    relation named(func: symbol)
    rule named(f), do: function(id: f)
    rule named(n), do: function(name: n)

    # A table of constants, joined against functions alone.
    relation entry(func: symbol)
    fact entry("main/0")

    relation entered(func: symbol)

    rule entered(f) do
      entry(f)
      function(id: f)
    end

    # An instruction, joined against a function's ID.
    relation first(site: symbol)
    rule first(i), do: instruction(id: i)

    relation odd(name: symbol)

    rule odd(n) do
      first(x)
      function(id: x, name: n)
    end

    # One component, made once over functions and once over instructions.
    component Reach do
      relation seed(from: symbol)
      relation reached(from: symbol)
      rule reached(x), do: seed(x)
    end

    instance funcs = Reach
    instance sites = Reach

    rule funcs.seed(f), do: function(id: f)
    rule sites.seed(i), do: instruction(id: i)

    # Vocabulary for programs outside: declared as it is to stay.
    relation exported(func: symbol), library: true
    rule exported(f), do: function(id: f)

    relation reexported(func: symbol)
    rule reexported(f), do: exported(f)
    rule reexported(f), do: staged_calls(caller: f)

    output caller
    output chain
    output anchored
    output shown
    output named
    output entered
    output odd
    output funcs.reached
    output sites.reached
  end

  setup_all do
    %{report: Nominal.infer([Link.trace!(Stage), Link.trace!(Reader)])}
  end

  defp names(entries), do: Enum.map(entries, & &1.column.name)
  defp line_of(text), do: __ENV__.file |> File.read!() |> line_of(text)

  defp line_of(source, text) do
    source |> String.split("\n") |> Enum.find_index(&(String.trim(&1) =~ text)) |> Kernel.+(1)
  end

  test "the fixture's programs are ones the checker accepts as declared" do
    for entry <- [Stage, Reader] do
      assert [] =
               entry
               |> Link.trace!()
               |> Check.diagnostics()
               |> Enum.filter(&(&1.severity == :error))
    end
  end

  test "a column one subtype reaches is typed, through a recursion too", %{report: report} do
    typed = for %{column: column, type: type, by: :flow} <- report.typed, do: {column.name, type}

    assert typed == [
             {"caller.func", "func_id"},
             {"calls.caller", "func_id"},
             {"calls.site", "instr_id"},
             {"chain.from", "instr_id"},
             {"chain.to", "instr_id"},
             {"entered.func", "func_id"}
           ]
  end

  test "what one program writes and another reads is one column, declared twice",
       %{report: report} do
    assert %{column: %{sites: sites}} = Enum.find(report.typed, &(&1.column.name == "calls.site"))

    assert sites == [
             {{"test/herbrand/nominal_test.exs", line_of("relation calls(caller")}, "site"},
             {{"test/herbrand/nominal_test.exs", line_of("input staged_calls(caller")}, "site"}
           ]
  end

  test "a table of constants takes the one subtype it is joined against", %{report: report} do
    assert [%{type: "func_id"}] =
             for(%{column: %{name: "entry.func"}, by: :join} = typed <- report.typed, do: typed)
  end

  test "a column two subtypes reach is reported with a rule for each, and left",
       %{report: report} do
    assert [anchor, seed] = report.mixed
    assert anchor.column.name == "anchor.at"
    refute anchor.generic

    assert anchor.arrivals == [
             %{
               type: "func_id",
               from: "calls.caller",
               at: {"test/herbrand/nominal_test.exs", line_of(~s|rule anchor("func", f)|)}
             },
             %{
               type: "instr_id",
               from: "calls.site",
               at: {"test/herbrand/nominal_test.exs", line_of(~s|rule anchor("site", i)|)}
             }
           ]

    # One subtype in each instance, and not the same in both.
    assert seed.column.name == "seed.from"
    assert seed.generic
    assert seed.instances == [{"funcs.seed", ["func_id"]}, {"sites.seed", ["instr_id"]}]
  end

  test "a column of one subtype joined against another is reported, and left",
       %{report: report} do
    assert [%{type: "instr_id", var: "x", with: with} = joined] = report.joined
    assert joined.column.name == "first.site"
    assert %{type: "func_id", from: "function.id"} = with
    assert with.at == {"test/herbrand/nominal_test.exs", line_of("rule odd(n) do")}
  end

  test "what would take a cast is left, with what stands in the way", %{report: report} do
    assert [%{column: %{name: "shown.func"}, from: nil}] = report.left.built

    assert [
             %{column: %{name: "named.func"}, from: "function.name"},
             %{column: %{name: "reexported.func"}, from: "exported.func"}
           ] = report.left.plain

    assert [%{column: %{name: "anchored.at"}, from: "anchor.at"}] = report.left.unvouched
    assert "reached.from" in Enum.map(report.left.none, & &1.name)
    assert "odd.name" in Enum.map(report.left.none, & &1.name)
  end

  test "every open column is accounted for once", %{report: report} do
    all =
      names(report.typed) ++
        names(report.mixed) ++
        names(report.joined) ++
        Enum.map(report.left.none, & &1.name) ++
        names(report.left.built) ++ names(report.left.plain) ++ names(report.left.unvouched)

    assert Enum.sort(all) == Enum.uniq(Enum.sort(all))
    assert "function.name" not in all
    assert "anchor.kind" in all

    # A library relation's columns are given, however clearly typed.
    assert "exported.func" not in all
  end

  describe "two relations declared at one line" do
    defmodule Demanded do
      use Herbrand.Rules

      include Herbrand.NominalTest.Facts

      # The relation of the keys is declared where `calls_at` is, and
      # its first column is `calls_at`'s second.
      relation calls_at(site: symbol, func: symbol), demand: [:func]
      rule calls_at(i, f), do: instruction(id: i, func: f, op: "call")
      rule calls_at_asked(f), do: function(id: f)

      relation out(site: symbol)
      output out
      rule out(i), do: calls_at(site: i)
    end

    test "a demanded relation's columns are not its keys' relation's" do
      report = Nominal.infer([Link.trace!(Demanded)])
      typed = for %{column: column, type: type} <- report.typed, do: {column.name, type}

      assert {"calls_at.site", "instr_id"} in typed
      assert {"calls_at.func", "func_id"} in typed
      assert {"calls_at_asked.func", "func_id"} in typed
      assert report.mixed == []
    end
  end

  describe "a sealed type" do
    defmodule Sealed do
      use Herbrand.Rules

      type module_name :: subtype(symbol), made_by: [named]

      input defined(module: module_name)
      input word(text: symbol)

      relation named(text: symbol, module: module_name), inline: true
      rule named(text, as(text, module_name)), do: word(text)

      # A module flows in, and a word no module is named by is written
      # in beside it: the column is no column of modules.
      relation target(of: symbol)
      rule target(m), do: defined(m)
      rule target("dynamic"), do: word(_)

      # Only modules.
      relation owner(of: symbol)
      rule owner(m), do: defined(m)

      relation out(of: symbol)
      output out
      rule out(m), do: target(m)
      rule out(m), do: owner(m)
    end

    test "is no type of a column a rule writes a string into" do
      assert [] =
               Sealed |> Link.trace!() |> Check.diagnostics() |> Enum.filter(&Check.errors?([&1]))

      report = Nominal.infer([Link.trace!(Sealed)])
      typed = for %{column: column, type: type} <- report.typed, do: {column.name, type}

      assert {"owner.of", "module_name"} in typed
      refute Enum.any?(typed, &match?({"target.of", _type}, &1))
    end
  end

  describe "of/2" do
    use ExUnitProperties

    # Every column a report is of, by its declarations.
    defp columns(report) do
      entries =
        report.typed ++
          report.mixed ++ report.joined ++ report.crossed ++ Enum.concat(Map.values(report.left))

      Enum.map(entries, fn
        %{column: column} -> column.sites
        %{sites: sites} -> sites
      end)
    end

    property "a report of some sites is the columns declared there, each as it was reported",
             %{report: report} do
      lines =
        for sites <- columns(report), {{_file, line}, _field} <- sites, uniq: true, do: line

      check all(own <- map(list_of(member_of(lines)), &MapSet.new/1)) do
        own? = fn {_file, line} -> MapSet.member?(own, line) end
        ours = Nominal.of(report, own?)
        theirs = Nominal.of(report, &(not own?.(&1)))

        # Every column kept has a declaration at an own site, and no
        # column that has one is dropped.
        kept = columns(ours)
        assert Enum.all?(kept, fn sites -> Enum.any?(sites, fn {site, _} -> own?.(site) end) end)

        dropped = columns(report) -- kept

        refute Enum.any?(dropped, fn sites ->
                 Enum.any?(sites, fn {site, _} -> own?.(site) end)
               end)

        # Between the sites asked for and the rest, every column is
        # reported, under the heading it had.
        for key <- [:typed, :mixed, :joined, :crossed] do
          assert Enum.sort(Enum.uniq(ours[key] ++ theirs[key])) == Enum.sort(report[key])
          assert ours[key] -- report[key] == []
        end

        for {why, entries} <- report.left do
          assert Enum.sort(Enum.uniq(ours.left[why] ++ theirs.left[why])) == Enum.sort(entries)
        end
      end
    end

    test "of every site it is the report, and of none it is empty", %{report: report} do
      assert Nominal.of(report, fn _site -> true end) == report
      assert columns(Nominal.of(report, fn _site -> false end)) == []
    end
  end

  describe "a program the inference cannot read" do
    test "one with no record of where it was written, or an input it does not declare, is refused" do
      linked = Link.trace!(Stage)

      assert_raise ArgumentError, ~r/keeps no record of where its statements were written/, fn ->
        Nominal.infer([Herbrand.Link.Linked.new(linked.program)])
      end

      undeclared = %{
        linked
        | program: %{
            linked.program
            | statements: linked.program.statements ++ [%Herbrand.IR.Input{relation: "nowhere"}]
          }
      }

      assert_raise ArgumentError, ~r/reads an input `nowhere` that it does not declare/, fn ->
        Nominal.infer([undeclared])
      end
    end
  end

  describe "a closed type" do
    defmodule Words do
      use Herbrand.Rules

      type restart :: one_of("permanent", "transient")

      input spec(name: symbol, restart: restart)

      # Every value that reaches each column is a `restart`.
      relation kept(restart: symbol)
      rule kept(r), do: spec(_, r)
      rule kept("permanent"), do: spec(_, _)

      # A rule writes a word the type does not list.
      relation written(restart: symbol)
      rule written(r), do: spec(_, r)
      rule written("temporary"), do: spec(_, _)

      # And so does a fact.
      relation stated(restart: symbol)
      rule stated(r), do: spec(_, r)
      fact stated("never")

      output kept
      output written
      output stated
    end

    test "types a column whose every written word it lists, and no other" do
      linked = Link.trace!(Words)
      report = Nominal.infer([linked])

      assert for(%{column: column, type: "restart"} <- report.typed, do: column.name) ==
               ["kept.restart"]

      # Typed as proposed, every rule is still one the checker accepts:
      # with either of the others typed too, one would be `H0505`.
      left = report.left |> Map.values() |> List.flatten() |> Enum.map(& &1.column.name)
      assert "written.restart" in left
      assert "stated.restart" in left
    end
  end

  describe "retype/2" do
    @source """
    defmodule Rules do
      use Herbrand.Rules

      # Who calls, and where.
      relation calls(caller: symbol, site: symbol) # both IDs

      @doc "A long one."
      relation wide(
                 caller: symbol,
                 # The depth is a number.
                 depth: min(number),
                 site: symbol
               ),
               library: true

      component Reach do
        relation seed(from: symbol)
      end
    end
    """

    test "replaces a field's type and nothing else" do
      edits = [{5, "site", "instr_id"}, {8, "caller", "func_id"}, {8, "site", "instr_id"}]

      assert Nominal.retype(@source, edits ++ [{17, "from", "func_id"}]) ==
               @source
               |> String.replace("site: symbol) # both", "site: instr_id) # both")
               |> String.replace("           caller: symbol,", "           caller: func_id,")
               |> String.replace("           site: symbol\n", "           site: instr_id\n")
               |> String.replace("seed(from: symbol)", "seed(from: func_id)")
    end

    test "an edit given twice is made once" do
      assert Nominal.retype(@source, [{5, "caller", "func_id"}, {5, "caller", "func_id"}]) =~
               "relation calls(caller: func_id, site: symbol) # both IDs"
    end

    test "refuses a line with no relation, a field it has not, and a type that is no name" do
      for edit <- [{4, "caller", "func_id"}, {5, "callee", "func_id"}, {8, "depth", "label"}] do
        assert_raise ArgumentError, fn -> Nominal.retype(@source, [edit]) end
      end
    end
  end
end
