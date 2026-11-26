defmodule Herbrand.LinkPrivateTest do
  @moduledoc """
  A private relation (`relation name(...), private: true`) is its
  module's: rule modules link exactly where no statement of one module
  names a private relation of another, a module may declare a relation
  under a name another keeps private, and a program that links is the
  program the same modules make with each private relation renamed
  apart by hand. Held on generated modules, each statement naming
  relations of its own module and of others in every way a statement
  names one, and then by example for what the generated modules do not
  write.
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
  # (some private, and some under a name another module declares too),
  # the modules each includes among those after it, and its statements,
  # each by the names it mentions. The first module is the entry and
  # includes every other.
  defp modules do
    StreamData.bind(StreamData.integer(2..4), fn count ->
      relations =
        for at <- 0..(count - 1) do
          # A name of the module's own, or one of two any module may
          # declare.
          name =
            StreamData.frequency([
              {3, StreamData.map(StreamData.integer(0..2), &"r#{at}_#{&1}")},
              {2, StreamData.member_of(["c0", "c1"])}
            ])

          StreamData.map(
            StreamData.list_of({name, StreamData.boolean()}, min_length: 1, max_length: 3),
            fn declared ->
              for {name, private?} <- Enum.uniq_by(declared, &elem(&1, 0)),
                  do: %{name: name, module: at, private?: private?}
            end
          )
        end

      StreamData.bind(StreamData.fixed_list(relations), fn relations ->
        all = relations |> List.flatten() |> Enum.map(& &1.name) |> Enum.uniq()

        statements =
          for at <- 0..(count - 1) do
            own = Enum.map(Enum.at(relations, at), & &1.name)
            StreamData.list_of(statement(all, own), max_length: 4)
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

  # A statement by the names it mentions: mostly its own module's, so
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
      StreamData.map(named, &{:member_rule, &1}),
      # A component that declares a member of the name: the name is the
      # member's there, whatever the module keeps under it.
      StreamData.map(StreamData.member_of(own), &{:shadow, &1})
    ])
  end

  # The names a statement mentions as relations of the program. A
  # component's own member is none.
  defp names({:rule, head, read, _negated?}), do: [head, read]
  defp names({:count, head, counted}), do: [head, counted]
  defp names({:shadow, _member}), do: []
  defp names({_kind, name}), do: [name]

  # What a name means to a statement of the module at `at`: the
  # module's own relation of the name, else the one another module
  # declares for all to read, else one another module keeps to itself
  # (which is no relation it can name), else nothing.
  defp meant(modules, at, name) do
    declared = fn made -> Enum.find(made.relations, &(&1.name == name)) end
    others = for {made, other} <- Enum.with_index(modules), other != at, do: declared.(made)

    cond do
      own = declared.(Enum.at(modules, at)) -> {:own, own}
      open = Enum.find(others, &(&1 && not &1.private?)) -> {:open, open}
      Enum.any?(others, & &1) -> :kept
      true -> :none
    end
  end

  # The names two modules both declare for all to read: one program
  # holds one relation of such a name.
  defp twice(modules) do
    open =
      for made <- modules, relation <- made.relations, not relation.private?, do: relation.name

    Enum.uniq(open -- Enum.uniq(open))
  end

  # The private relations a module's statements name that another
  # module declares, each with the module that names it.
  defp foreign(modules) do
    for {made, at} <- Enum.with_index(modules),
        statement <- made.statements,
        name <- names(statement),
        meant(modules, at, name) == :kept,
        uniq: true,
        do: {at, name}
  end

  # A program's modules compiled, the entry first. `how` is `:private`
  # for the program as it says, and `:apart` for its twin: nothing
  # private, and each relation a module keeps to itself declared under a
  # name no other module has, as an author without `private:` would
  # write it.
  defp compile(modules, how) do
    tag = System.unique_integer([:positive])
    module = fn at -> "Herbrand.LinkPrivateTest.Made#{tag}.M#{at}" end

    source =
      modules
      |> Enum.with_index()
      |> Enum.map_join("\n", fn {%{relations: relations, includes: includes} = made, at} ->
        declared =
          Enum.map(relations, fn relation ->
            option = if how == :private and relation.private?, do: ", private: true", else: ""
            "relation #{spelled(modules, at, relation.name, how)}(x: symbol)#{option}"
          end)

        written =
          made.statements
          |> Enum.with_index()
          |> Enum.map(fn {statement, n} ->
            written(statement, "#{at}_#{n}", &spelled(modules, at, &1, how))
          end)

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

  # A name as a statement of the module at `at` writes it: as it is, and
  # in the twin a relation the module keeps to itself under its name
  # apart.
  defp spelled(_modules, _at, name, :private), do: name

  defp spelled(modules, at, name, :apart) do
    case meant(modules, at, name) do
      {:own, %{private?: true}} -> apart(at, name)
      _other -> name
    end
  end

  defp apart(at, name), do: "kept#{at}_#{name}"

  defp purge(module) do
    :code.purge(module)
    :code.delete(module)
  end

  defp written({:rule, head, read, false}, _n, name),
    do: "rule #{name.(head)}(x), do: #{name.(read)}(x)"

  defp written({:rule, head, read, true}, n, name),
    do: "rule #{name.(head)}(x), do: base#{module_of(n)}(x) and not #{name.(read)}(x)"

  defp written({:count, head, counted}, n, name) do
    "rule #{name.(head)}(x), do: base#{module_of(n)}(x) and count(#{name.(counted)}(x)) > 0"
  end

  defp written({:fact, relation}, _n, name), do: ~s[fact #{name.(relation)}("a")]

  defp written({:output, relation}, n, name),
    do: ~s[output #{name.(relation)}, file: "o#{n}.csv"]

  defp written({:limit, relation}, _n, name), do: "limit #{name.(relation)}, 10"

  defp written({:binding, relation}, n, name) do
    """
    component Walk#{n} do
        relation edge(x: symbol)
        relation seen(x: symbol)
        rule seen(x), do: edge(x)
      end

      instance walk#{n} = Walk#{n}, edge: #{name.(relation)}
    """
  end

  defp written({:member_rule, relation}, n, name) do
    """
    component Read#{n} do
        relation got(x: symbol)
        rule got(x), do: #{name.(relation)}(x)
      end

      instance read#{n} = Read#{n}
    """
  end

  # The member is written as it is in the twin too: it is the
  # component's, and no relation of the module.
  defp written({:shadow, member}, n, _name) do
    """
    component Own#{n} do
        relation #{member}(x: symbol)
        relation held(x: symbol)
        rule held(x), do: #{member}(x)
      end

      instance own#{n} = Own#{n}
    """
  end

  # A statement's own module, from its tag.
  defp module_of(n), do: n |> String.split("_") |> hd()

  # A program is not linked twice over one directive, which this
  # property does not ask about: an output or a limit of a relation
  # stands once. Two modules may each write one of a name they each
  # keep, which are two relations: a directive is told by its module
  # where the name is the module's own and private.
  defp once(modules) do
    {modules, _seen} =
      modules
      |> Enum.with_index()
      |> Enum.map_reduce(MapSet.new(), fn {made, at}, seen ->
        {statements, seen} =
          Enum.flat_map_reduce(made.statements, seen, fn
            {kind, name} = statement, seen when kind in [:output, :limit] ->
              whose =
                case meant(modules, at, name) do
                  {:own, %{private?: true}} -> {at, name}
                  _other -> name
                end

              if MapSet.member?(seen, {kind, whose}),
                do: {[], seen},
                else: {[statement], MapSet.put(seen, {kind, whose})}

            statement, seen ->
              {[statement], seen}
          end)

        {%{made | statements: statements}, seen}
      end)

    modules
  end

  # The twin's program under the names the linker gives: each relation
  # a module keeps to itself named with its module, and marked private.
  defp named_with_modules(%IR.Program{statements: statements} = program, modules, made) do
    names =
      for {%{relations: relations}, at} <- Enum.with_index(modules),
          %{private?: true, name: name} <- relations,
          into: %{},
          do: {apart(at, name), Link.private_name(Enum.at(made, at), name)}

    rename = &Map.get(names, &1, &1)

    renamed =
      Enum.map(statements, fn
        %IR.Relation{name: name} = relation ->
          %{relation | name: rename.(name), private: is_map_key(names, name)}

        %IR.Init{bindings: bindings} = init ->
          %{init | bindings: for({member, relation} <- bindings, do: {member, rename.(relation)})}

        %IR.Component{body: body} = component ->
          body =
            Enum.map(body, fn
              %struct{} = member when struct in [IR.Rule, IR.Fact] ->
                Herbrand.Program.rename(member, rename)

              member ->
                member
            end)

          %{component | body: body}

        %struct{} = statement when struct in [IR.Rule, IR.Fact, IR.Output, IR.Limit, IR.Input] ->
          Herbrand.Program.rename(statement, rename)

        statement ->
          statement
      end)

    %{program | statements: renamed}
  end

  property "modules link exactly where no name is declared for all twice and none names " <>
             "another's private relation, to the program they make with each private " <>
             "relation renamed apart" do
    check all(modules <- modules(), max_runs: Property.runs(60)) do
      modules = once(modules)
      [entry | _] = made = compile(modules, :private)
      shown = inspect(modules, limit: :infinity)

      case {Link.link(entry), twice(modules), foreign(modules)} do
        {{:ok, program}, twice, foreign} ->
          assert {twice, foreign} == {[], []}, shown

          # Privacy is the renaming an author would do by hand: the twin
          # declares each such relation under a name of its own.
          [twin | _] = twins = compile(modules, :apart)
          assert {:ok, plain} = Link.link(twin), shown
          assert program == named_with_modules(plain, modules, twins) |> at(twins, made), shown

          # No private relation has a name another relation could have.
          for %IR.Relation{private: true, name: name} <- program.statements do
            assert String.contains?(name, "."), shown
          end

          # A name of the program is read back as its module wrote it: a
          # private relation's with the module that keeps it, and every
          # other name, an instance's relations among them, as it is.
          linked = Link.trace!(entry)
          checked = Herbrand.Elaborated.unchecked(linked)

          for {%{relations: relations}, at} <- Enum.with_index(modules),
              %{name: written, private?: private?} <- relations,
              module = Enum.at(made, at),
              from <- [linked, checked] do
            if private? do
              name = Link.private_name(module, written)
              assert Link.private_relation(from, name) == {module, written}, shown
              assert Link.written_name(from, name) == written, shown
            else
              assert Link.private_relation(from, written) == nil, shown
              assert Link.written_name(from, written) == written, shown
            end
          end

          for %IR.Relation{name: name, private: private?} <-
                checked.program.statements ++
                  program.statements,
              from <- [linked, checked] do
            case Link.private_relation(from, name) do
              {module, written} ->
                assert Link.private_name(module, written) == name, shown

              nil ->
                refute private?, shown
                assert Link.written_name(from, name) == name, shown
            end
          end

        {{:error, %Link.Error{kind: :unresolved, cause: :duplicate_relation} = error}, twice, _} ->
          # Two modules declare the name for all to read: no private
          # relation is ever what is declared twice.
          assert error.relation in twice, shown <> "\n" <> error.message

        {{:error, %Link.Error{kind: :private_relation} = error}, [], foreign} ->
          # The error names a module and a relation that are really so.
          at = Enum.find_index(made, &(&1 == error.module))
          assert {at, error.relation} in foreign, shown <> "\n" <> error.message
          assert error.line != nil and error.file == "made.ex", shown
          assert Check.link_error(error).code == "H0110"

        {{:error, error}, _twice, _foreign} ->
          flunk("#{Exception.message(error)}\n#{shown}")
      end
    end
  end

  # The twin's program with the twin's modules' names read as the
  # program's: a private relation is named with its module.
  defp at(%IR.Program{statements: statements} = program, twins, made) do
    names =
      for {twin, module} <- Enum.zip(twins, made),
          into: %{},
          do: {Link.private_name(twin, ""), Link.private_name(module, "")}

    rename = fn name ->
      Enum.find_value(names, name, fn {from, to} ->
        if String.starts_with?(name, from), do: to <> String.replace_prefix(name, from, "")
      end)
    end

    renamed =
      Enum.map(statements, fn
        %IR.Relation{name: name} = relation ->
          %{relation | name: rename.(name)}

        %IR.Init{bindings: bindings} = init ->
          %{init | bindings: for({member, relation} <- bindings, do: {member, rename.(relation)})}

        %IR.Component{body: body} = component ->
          body =
            Enum.map(body, fn
              %struct{} = member when struct in [IR.Rule, IR.Fact] ->
                Herbrand.Program.rename(member, rename)

              member ->
                member
            end)

          %{component | body: body}

        %struct{} = statement when struct in [IR.Rule, IR.Fact, IR.Output, IR.Limit, IR.Input] ->
          Herbrand.Program.rename(statement, rename)

        statement ->
          statement
      end)

    %{program | statements: renamed}
  end

  test "the generated programs link and do not, and name a private relation in every way" do
    made = modules() |> Property.draw(300) |> Enum.map(&once/1)

    {linking, refused} = Enum.split_with(made, &(twice(&1) == [] and foreign(&1) == []))

    assert length(linking) > 40
    assert Enum.count(refused, &(foreign(&1) != [] and twice(&1) == [])) > 40
    assert Enum.count(refused, &(twice(&1) != [])) > 20

    # A program that links holds a private relation its own module names.
    assert Enum.count(linking, fn modules ->
             modules
             |> Enum.with_index()
             |> Enum.any?(fn {made, at} ->
               Enum.any?(made.statements, fn statement ->
                 Enum.any?(
                   names(statement),
                   &match?({:own, %{private?: true}}, meant(modules, at, &1))
                 )
               end)
             end)
           end) > 30

    # One that links holds two relations of one name, of which a module
    # keeps one to itself: the collision privacy is there to prevent.
    assert Enum.count(linking, fn modules ->
             names = for made <- modules, relation <- made.relations, do: relation.name
             names != Enum.uniq(names)
           end) > 10

    # And a component that declares a member under a private relation's name.
    assert Enum.count(linking, fn modules ->
             modules
             |> Enum.with_index()
             |> Enum.any?(fn {made, at} ->
               Enum.any?(made.statements, fn
                 {:shadow, name} -> match?({:own, %{private?: true}}, meant(modules, at, name))
                 _other -> false
               end)
             end)
           end) > 10

    # Each kind of statement is what names another module's private
    # relation in some program.
    kinds =
      for modules <- refused,
          {made, at} <- Enum.with_index(modules),
          statement <- made.statements,
          Enum.any?(names(statement), &(meant(modules, at, &1) == :kept)),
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

    test "stands in the linked program, under its module's name" do
      [module] =
        compiled("""
        defmodule Herbrand.LinkPrivateTest.Printed do
          use Herbrand.Rules
          relation kept(x: symbol), private: true
        end
        """)

      named = Link.private_name(module, "kept")
      assert named == "herbrand_link_private_test_printed.kept"
      assert [%IR.Relation{name: ^named, private: true}] = Link.link!(module).statements
    end
  end
end
