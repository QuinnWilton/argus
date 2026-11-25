defmodule Herbrand.LinkPrivateTest do
  @moduledoc """
  A private relation (`relation name(...), private: true`): rule modules
  link exactly where no statement of one module names a private
  relation of another, and a program that links is the program the
  same modules make with nothing private. Held on generated modules,
  each statement naming relations of its own module and of others in
  every way a statement names one, and then by example for what the
  generated modules do not write.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Property

  # ---------------------------------------------------------------------------
  # Generated modules
  # ---------------------------------------------------------------------------

  # A program of a few modules, as data: the relations each declares
  # (some private), the modules each includes among those after it, and
  # its statements, each by the relations it names. The first module is
  # the entry and includes every other.
  defp modules do
    StreamData.bind(StreamData.integer(2..4), fn count ->
      relations =
        for at <- 0..(count - 1) do
          StreamData.map(
            StreamData.list_of(StreamData.boolean(), min_length: 1, max_length: 3),
            fn privates ->
              for {private?, n} <- Enum.with_index(privates),
                  do: %{name: "r#{at}_#{n}", module: at, private?: private?}
            end
          )
        end

      StreamData.bind(StreamData.fixed_list(relations), fn relations ->
        all = List.flatten(relations)

        statements =
          for at <- 0..(count - 1) do
            StreamData.list_of(statement(all, Enum.at(relations, at)), max_length: 4)
          end

        includes =
          for at <- 0..(count - 1) do
            later = Enum.to_list((at + 1)..(count - 1)//1)

            if at == 0 or later == [],
              do: StreamData.constant(later),
              else: StreamData.map(StreamData.list_of(StreamData.member_of(later)), &Enum.uniq/1)
          end

        StreamData.map(
          {StreamData.fixed_list(statements), StreamData.fixed_list(includes)},
          fn {statements, includes} ->
            for at <- 0..(count - 1) do
              %{
                relations: Enum.at(relations, at),
                includes: Enum.at(includes, at),
                statements: Enum.at(statements, at)
              }
            end
          end
        )
      end)
    end)
  end

  # A statement by the relations it names: mostly its own module's, so
  # that a program of several statements often links.
  defp statement(all, own) do
    named = StreamData.frequency([{4, StreamData.member_of(own)}, {1, StreamData.member_of(all)}])

    StreamData.one_of([
      StreamData.map({named, named, StreamData.boolean()}, fn {head, read, negated?} ->
        {:rule, head, read, negated?}
      end),
      StreamData.map({named, named}, fn {head, counted} -> {:count, head, counted} end),
      StreamData.map(named, &{:fact, &1}),
      StreamData.map(named, &{:output, &1}),
      StreamData.map(named, &{:limit, &1}),
      StreamData.map(named, &{:binding, &1}),
      StreamData.map(named, &{:member_rule, &1})
    ])
  end

  # The relations a statement names.
  defp names({:rule, head, read, _negated?}), do: [head, read]
  defp names({:count, head, counted}), do: [head, counted]
  defp names({_kind, relation}), do: [relation]

  # A program's modules compiled, the entry first: with `private?`, as
  # the program says; without, with nothing private.
  defp compile(modules, private?) do
    tag = System.unique_integer([:positive])
    module = fn at -> "Herbrand.LinkPrivateTest.Made#{tag}.M#{at}" end

    source =
      modules
      |> Enum.with_index()
      |> Enum.map_join("\n", fn {%{relations: relations, includes: includes} = made, at} ->
        declared =
          Enum.map(relations, fn relation ->
            option = if private? and relation.private?, do: ", private: true", else: ""
            "relation #{relation.name}(x: symbol)#{option}"
          end)

        written =
          made.statements
          |> Enum.with_index()
          |> Enum.map(fn {statement, n} -> written(statement, "#{at}_#{n}") end)

        """
        defmodule #{module.(at)} do
          use Herbrand.Rules
          #{Enum.map_join(includes, "\n  ", &"include #{module.(&1)}")}
          input base#{at}(x: symbol)
          #{Enum.join(declared ++ written, "\n  ")}
        end
        """
      end)

    compiled = Code.compile_string(source, "made.ex")
    on_exit(fn -> for {made, _binary} <- compiled, do: purge(made) end)
    for at <- 0..(length(modules) - 1), do: Module.concat([module.(at)])
  end

  defp purge(module) do
    :code.purge(module)
    :code.delete(module)
  end

  defp written({:rule, head, read, false}, _n), do: "rule #{head.name}(x), do: #{read.name}(x)"

  defp written({:rule, head, read, true}, n),
    do: "rule #{head.name}(x), do: base#{module_of(n)}(x) and not #{read.name}(x)"

  defp written({:count, head, counted}, n) do
    "rule #{head.name}(x), do: base#{module_of(n)}(x) and count(#{counted.name}(x)) > 0"
  end

  defp written({:fact, relation}, _n), do: ~s[fact #{relation.name}("a")]
  defp written({:output, relation}, n), do: ~s[output #{relation.name}, file: "o#{n}.csv"]
  defp written({:limit, relation}, _n), do: "limit #{relation.name}, 10"

  defp written({:binding, relation}, n) do
    """
    component Walk#{n} do
        relation edge(x: symbol)
        relation seen(x: symbol)
        rule seen(x), do: edge(x)
      end

      instance walk#{n} = Walk#{n}, edge: #{relation.name}
    """
  end

  defp written({:member_rule, relation}, n) do
    """
    component Read#{n} do
        relation got(x: symbol)
        rule got(x), do: #{relation.name}(x)
      end

      instance read#{n} = Read#{n}
    """
  end

  # A statement's own module, from its tag.
  defp module_of(n), do: n |> String.split("_") |> hd()

  # A linked program with no relation private.
  defp open(%IR.Program{statements: statements} = program) do
    opened =
      Enum.map(statements, fn
        %IR.Relation{} = relation -> %{relation | private: false}
        statement -> statement
      end)

    %{program | statements: opened}
  end

  # A program is not linked twice over one directive, which this
  # property does not ask about: an output or a limit of a relation
  # stands once.
  defp once(modules) do
    {modules, _seen} =
      Enum.map_reduce(modules, MapSet.new(), fn made, seen ->
        {statements, seen} =
          Enum.flat_map_reduce(made.statements, seen, fn
            {kind, relation} = statement, seen when kind in [:output, :limit] ->
              if MapSet.member?(seen, {kind, relation.name}),
                do: {[], seen},
                else: {[statement], MapSet.put(seen, {kind, relation.name})}

            statement, seen ->
              {[statement], seen}
          end)

        {%{made | statements: statements}, seen}
      end)

    modules
  end

  # The private relations a module's statements name that another
  # module declares, each with the module that names it.
  defp foreign(modules) do
    for {made, at} <- Enum.with_index(modules),
        statement <- made.statements,
        relation <- names(statement),
        relation.private? and relation.module != at,
        uniq: true,
        do: {at, relation.name}
  end

  property "modules link exactly where none names another's private relation, and link " <>
             "to the program they make with nothing private" do
    check all(modules <- modules(), max_runs: Property.runs(60)) do
      modules = once(modules)
      [entry | _] = made = compile(modules, true)
      [twin | _] = compile(modules, false)
      shown = inspect(modules, limit: :infinity)

      assert {:ok, plain} = Link.link(twin), shown

      case {Link.link(entry), foreign(modules)} do
        {{:ok, program}, foreign} ->
          assert foreign == [], shown
          assert open(program) == plain, shown

          # The linked program still says which relations are private.
          assert for(%IR.Relation{private: true, name: name} <- program.statements, do: name) ==
                   for(
                     %IR.Relation{name: name} <- plain.statements,
                     private?(modules, name),
                     do: name
                   ),
                 shown

        {{:error, %Link.Error{kind: :private_relation} = error}, foreign} ->
          # The error names a module and a relation that are really so.
          at = Enum.find_index(made, &(&1 == error.module))
          assert {at, error.relation} in foreign, shown <> "\n" <> error.message
          assert error.line != nil and error.file == "made.ex", shown
          assert Check.link_error(error).code == "H0110"

        {{:error, error}, _foreign} ->
          flunk("#{Exception.message(error)}\n#{shown}")
      end
    end
  end

  defp private?(modules, name) do
    Enum.any?(modules, fn made ->
      Enum.any?(made.relations, &(&1.name == name and &1.private?))
    end)
  end

  test "the generated programs link and do not, and name a private relation in every way" do
    made = modules() |> Property.draw(300) |> Enum.map(&once/1)
    {linking, refused} = Enum.split_with(made, &(foreign(&1) == []))

    assert length(linking) > 60
    assert length(refused) > 60

    # A program that links holds a private relation its own module names.
    assert Enum.count(linking, fn modules ->
             Enum.any?(modules, fn made ->
               Enum.any?(made.statements, fn statement ->
                 Enum.any?(names(statement), & &1.private?)
               end)
             end)
           end) > 40

    # Each kind of statement is what names another module's private
    # relation in some program.
    kinds =
      for modules <- refused,
          {made, at} <- Enum.with_index(modules),
          statement <- made.statements,
          Enum.any?(names(statement), &(&1.private? and &1.module != at)),
          uniq: true,
          do: elem(statement, 0)

    assert Enum.sort(kinds) == [:binding, :count, :fact, :limit, :member_rule, :output, :rule]
  end

  # ---------------------------------------------------------------------------
  # Examples
  # ---------------------------------------------------------------------------

  defp compiled(source, file \\ "lib/private.ex") do
    compiled = Code.compile_string(source, file)
    on_exit(fn -> for {made, _binary} <- compiled, do: purge(made) end)
    Enum.map(compiled, &elem(&1, 0))
  end

  defp refused(source) do
    error = assert_raise CompileError, fn -> Code.compile_string(source, "lib/private.ex") end
    error.description
  end

  describe "a reader in another module" do
    test "is refused at its statement, with the module that keeps the relation" do
      [_keeper, reader] =
        compiled("""
        defmodule Herbrand.LinkPrivateTest.Keeper do
          use Herbrand.Rules

          input edge(from: symbol, to: symbol)
          relation hop(from: symbol, to: symbol), private: true
          rule hop(a, c), do: edge(a, b) and edge(b, c)

          relation far(from: symbol, to: symbol)
          rule far(a, c), do: hop(a, b) and hop(b, c)
        end

        defmodule Herbrand.LinkPrivateTest.Reader do
          use Herbrand.Rules
          include Herbrand.LinkPrivateTest.Keeper

          relation out(from: symbol)
          output out
          rule out(a), do: far(a, _)

          rule out(a) do
            far(a, b)
            hop(b, _)
          end
        end
        """)

      assert {:error, %Link.Error{kind: :private_relation} = error} = Link.link(reader)
      assert {error.module, error.relation} == {reader, "hop"}
      assert {error.file, error.line} == {"lib/private.ex", 20}

      assert error.message =~
               "`hop` is private to Herbrand.LinkPrivateTest.Keeper (lib/private.ex:5), and " <>
                 "Herbrand.LinkPrivateTest.Reader names it"

      diagnostic = Check.link_error(error)
      assert diagnostic.code == "H0110"
      assert diagnostic.span.token == "hop"
      assert diagnostic.help =~ "drop `private: true`"
    end

    test "is none where a component of its own declares a relation of the name" do
      [_keeper, reader] =
        compiled("""
        defmodule Herbrand.LinkPrivateTest.Shadowed do
          use Herbrand.Rules

          input edge(from: symbol, to: symbol)
          relation hop(from: symbol, to: symbol), private: true
          rule hop(a, c), do: edge(a, b) and edge(b, c)
        end

        defmodule Herbrand.LinkPrivateTest.Shadows do
          use Herbrand.Rules
          include Herbrand.LinkPrivateTest.Shadowed

          component Own do
            relation hop(from: symbol, to: symbol)
            rule hop(a, b), do: edge(a, b)
          end

          instance own = Own
        end
        """)

      assert {:ok, %IR.Program{}} = Link.link(reader)
    end
  end

  describe "a demanded relation that is private" do
    test "keeps the relation of its keys private too" do
      [keeper, asker] =
        compiled("""
        defmodule Herbrand.LinkPrivateTest.Demanded do
          use Herbrand.Rules

          input edge(from: symbol, to: symbol)
          relation reach(from: symbol, to: symbol), demand: [:from], private: true
          rule reach_asked(a), do: edge(a, _)
          rule reach(a, b), do: edge(a, b)
        end

        defmodule Herbrand.LinkPrivateTest.Asks do
          use Herbrand.Rules
          include Herbrand.LinkPrivateTest.Demanded

          rule reach_asked("a"), do: edge(_, "a")
        end
        """)

      assert {:ok, %IR.Program{}} = Link.link(keeper)

      assert {:error, %Link.Error{kind: :private_relation, relation: "reach_asked"}} =
               Link.link(asker)
    end
  end

  describe "the declaration" do
    test "is refused beside `library: true` and beside `shared: true`" do
      for word <- ~w[library shared] do
        assert refused("""
               defmodule Herbrand.LinkPrivateTest.Both do
                 use Herbrand.Rules
                 relation kept(x: symbol), private: true, #{word}: true
               end
               """) =~ "`kept` is declared `private: true` and `#{word}: true`"
      end
    end

    test "is refused in a component and in a library module" do
      assert refused("""
             defmodule Herbrand.LinkPrivateTest.Inside do
               use Herbrand.Rules

               component Walk do
                 relation kept(x: symbol), private: true
               end
             end
             """) =~ "only a top-level relation is private"

      assert refused("""
             defmodule Herbrand.LinkPrivateTest.Offered do
               use Herbrand.Rules, library: true
               relation kept(x: symbol), private: true
             end
             """) =~ "`kept` is declared `private: true` in a library module"
    end

    test "stands in the linked program" do
      [module] =
        compiled("""
        defmodule Herbrand.LinkPrivateTest.Printed do
          use Herbrand.Rules
          relation kept(x: symbol), private: true
        end
        """)

      assert [%IR.Relation{name: "kept", private: true}] = Link.link!(module).statements
    end
  end
end
