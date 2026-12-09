defmodule Herbrand.CodesTest do
  @moduledoc """
  Every diagnostic Herbrand can give is in the table of codes
  (`Herbrand.Diagnostic.Codes`) and has a test, and every way rule
  modules fail to link has a code.

  The lists are read off the library, not kept here: the kinds of
  `Herbrand.Link.Error` from its type, the codes from the table, and
  the faults given from the library's own source. A fault or a kind
  added to the library with no entry in the table, or an entry with no
  case here or elsewhere, fails this module.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Link

  # The atoms of `t:Herbrand.Link.Error.kind/0`.
  defp link_kinds do
    {:ok, types} = Code.Typespec.fetch_types(Link.Error)

    [{:type, _, :union, members}] =
      for {:type, {:kind, definition, []}} <- types, do: definition

    for {:atom, _, kind} <- members, do: kind
  end

  defp compiled(body) do
    name = "Herbrand.CodesTest.Rules#{System.unique_integer([:positive])}"

    [{module, _} | _] =
      Code.compile_string(
        """
        defmodule #{name} do
          use Herbrand.Rules
          relation wide(a: symbol, b: symbol, c: symbol, d: symbol)
          relation pair(a: symbol, b: symbol)
          #{body}
        end
        """,
        "codes_rules.ex"
      )

    module
  end

  defp link_error(body) when is_binary(body), do: link_error(compiled(body))

  defp link_error(module) when is_atom(module) do
    assert {:error, %Link.Error{} = error} = Link.link(module)
    error
  end

  # A module that stands for one compiled against another build.
  defp stale do
    name = "Herbrand.CodesTest.Stale#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        def __herbrand__(:shape), do: "the structs of another build"
        def __herbrand__(:file), do: "lib/stale.ex"
      end
      """)

    module
  end

  # One way to each kind of link error, and the code it is reported under.
  defp link_cases do
    %{
      not_rules: {fn -> link_error(Enum) end, "H0106"},
      circular_include:
        {fn ->
           one = "Herbrand.CodesTest.One#{System.unique_integer([:positive])}"
           other = "Herbrand.CodesTest.Other#{System.unique_integer([:positive])}"

           Code.compile_string("""
           defmodule #{one} do
             use Herbrand.Rules
             include #{other}
           end

           defmodule #{other} do
             use Herbrand.Rules
             include #{one}
           end
           """)

           link_error(Module.concat([one]))
         end, "H0107"},
      private_relation:
        {fn ->
           keeper = "Herbrand.CodesTest.Keeper#{System.unique_integer([:positive])}"
           reader = "Herbrand.CodesTest.Reader#{System.unique_integer([:positive])}"

           Code.compile_string("""
           defmodule #{keeper} do
             use Herbrand.Rules
             relation kept(x: symbol), private: true
           end

           defmodule #{reader} do
             use Herbrand.Rules
             include #{keeper}
             relation read(x: symbol)
             rule read(x), do: kept(x)
           end
           """)

           link_error(Module.concat([reader]))
         end, "H0110"},
      unknown_relation: {fn -> link_error("rule pair(a, b), do: pear(a, b)") end, "H0101"},
      unknown_field: {fn -> link_error("rule pair(a, b), do: wide(a: a, bb: b)") end, "H0102"},
      arity: {fn -> link_error("fact pair(1)") end, "H0103"},
      positional_too_wide:
        {fn -> link_error("rule pair(a, b), do: wide(a, b, _, _)") end, "H0104"},
      incomplete: {fn -> link_error("rule wide(a: a, b: b), do: pair(a, b)") end, "H0105"},
      ambiguous_relation:
        {fn ->
           link_error("""
           component Inner do
             relation got(a: symbol)
             rule got(a: x), do: src(a: x)
           end

           component One do
             relation src(a: symbol, b: symbol)
             instance i = Inner
           end

           component Two do
             relation src(a: symbol)
             instance i = Inner
           end

           instance one = One
           instance two = Two
           """)
         end, "H0109"},
      unresolved: {fn -> link_error("instance walk = Nowhere") end, "H0201"},
      stale: {fn -> link_error(stale()) end, "H0108"}
    }
  end

  describe "a link error" do
    test "of every kind has a case here" do
      assert Enum.sort(Map.keys(link_cases())) == Enum.sort(link_kinds())
    end

    test "of each kind is a diagnostic with its code, and says what to write instead" do
      for {kind, {make, code}} <- link_cases() do
        error = make.()
        assert error.kind == kind

        assert %Diagnostic{severity: :error, code: ^code, message: message, help: help} =
                 Check.link_error(error)

        assert is_binary(message) and message != "", inspect(kind)
        assert is_binary(help) and help != "", inspect(kind)
      end
    end

    test "is what a program module's check reports, whatever its kind" do
      for {kind, {make, code}} <- link_cases(), kind != :not_rules do
        entry = make.().module
        name = "Herbrand.CodesTest.Program#{System.unique_integer([:positive])}"

        [{program, _}] =
          Code.compile_string("""
          defmodule #{name} do
            use Herbrand.Program, entry: #{inspect(entry)}
          end
          """)

        assert [%Diagnostic{code: ^code}] = Herbrand.Program.check(program), inspect(kind)
      end
    end
  end

  describe "the table of codes" do
    alias Herbrand.Diagnostic.Codes

    # The library's source, beside the entry module's.
    defp sources(pattern) do
      root = Herbrand.module_info(:compile)[:source] |> List.to_string() |> Path.dirname()
      Path.wildcard(Path.join(root, pattern))
    end

    defp library do
      cases = sources("herbrand/conformance.ex") ++ sources("herbrand/conformance/**/*.ex")
      table = sources("herbrand/diagnostic/codes.ex")

      {(sources("herbrand/**/*.ex") ++ sources("mix/tasks/*herbrand*.ex")) -- (cases ++ table),
       cases}
    end

    test "holds each code and each name once, in the order of the codes" do
      codes = Enum.map(Codes.all(), & &1.code)
      assert codes == Enum.sort(codes)
      assert codes == Enum.uniq(codes)
      assert Enum.all?(codes, &(&1 =~ ~r/^H\d{4}$/))

      names = Enum.map(Codes.all(), & &1.name)
      assert names == Enum.uniq(names)

      for entry <- Codes.all() do
        assert Codes.fetch!(entry.code) == entry
        assert Codes.fetch!(entry.name) == entry
        assert Codes.name(entry.code) == entry.name
        assert entry.severity in [:error, :warning]

        for text <- [entry.title, entry.explanation, entry.fix] do
          assert is_binary(text) and text != "", inspect(entry.name)
        end

        assert Codes.explain(entry.code) =~ entry.fix
      end

      assert Codes.name("MY001") == nil
      assert_raise ArgumentError, fn -> Codes.fetch!(:no_such_diagnostic) end

      # What is neither a name nor a code is refused as one that is none.
      for other <- [101, {:h, 101}, ~c"H0101"] do
        assert_raise ArgumentError, ~r/by its name .* or its code/, fn -> Codes.explain(other) end
        assert_raise ArgumentError, fn -> Herbrand.explain(other) end
      end
    end

    # A text that lists the language's functions lists the ones the
    # checker knows (`Herbrand.Vocabulary`), so the two cannot drift.
    test "what the function diagnostics say is what the vocabulary holds" do
      functions =
        Map.keys(Herbrand.Vocabulary.functions()) ++
          Map.keys(Herbrand.Vocabulary.own_type_functions())

      unknown = Codes.fetch!(:unknown_function).explanation
      for function <- functions, do: assert(unknown =~ "`#{function}`", function)

      # Every function that takes any number of values is said to.
      arity = Codes.fetch!(:function_arity).explanation

      variadic =
        for {name, {:variadic, _types, _result}} <- Herbrand.Vocabulary.functions(), do: name

      assert variadic != []
      for function <- variadic ++ ~w(min max), do: assert(arity =~ "`#{function}`", function)
    end

    test "a constant too wide for any column is not told an int64 column holds it" do
      past = Integer.pow(2, 70)

      diagnostics = fn value ->
        Herbrand.Check.diagnostics(
          Herbrand.Dl.Parser.parse_string!("""
          .decl n(x: number)
          .decl out(x: number)
          .input n
          .output out
          out(x) :- n(x), x = #{value}.
          """).program
        )
      end

      assert [%{help: none}] = for(%{code: "H0403"} = d <- diagnostics.(past), do: d)
      assert none =~ "no integer type holds it"
      refute none =~ "int64"

      assert [%{help: help}] =
               for(%{code: "H0403"} = d <- diagnostics.(Integer.pow(2, 40)), do: d)

      assert help =~ "int64"
    end

    test "is the only place the library spells a code" do
      {library, _cases} = library()

      for file <- library, text = File.read!(file) do
        # A code in backticks is prose that names one; a string is a code given.
        assert Regex.scan(~r/"H\d{3,4}"/, text) == [], file
      end
    end

    test "holds every code the library's documentation and comments cite" do
      # The language's documentation (`Herbrand.Rules`) and the passes
      # cite the diagnostics that back what they say by code, as prose
      # the compiler never reads: a code renumbered or merged in the
      # table would leave them citing one that is not there.
      held = MapSet.new(Codes.all(), & &1.code)

      for file <- sources("herbrand/**/*.ex") ++ sources("mix/tasks/*herbrand*.ex"),
          [code] <- Regex.scan(~r/\bH\d{3,4}\b/, File.read!(file)),
          uniq: true do
        assert code in held, "#{Path.basename(file)} cites #{code}, which is no diagnostic"
      end
    end

    test "names every diagnostic the library gives, and holds none it does not" do
      {library, _cases} = library()
      text = Enum.map_join(library, "\n", &File.read!/1)

      # A fault is given by its name: as a fault's `code:`, as the name a
      # function answers for one, or to `Codes` itself.
      given =
        Regex.scan(~r/(?<![\w:]):([a-z_]+)/, text)
        |> Enum.map(fn [_, name] -> String.to_atom(name) end)
        |> Enum.uniq()

      named = MapSet.new(Codes.all(), & &1.name)
      kinds = MapSet.new(link_kinds())

      # Every entry of the table is given somewhere: by name, or as the
      # kind of a link error or of a fault of structure, which is its name.
      for entry <- Codes.all() do
        assert entry.name in given or entry.name in kinds or
                 text =~ "kind: #{inspect(entry.name)}",
               "nothing gives #{inspect(entry.name)}"
      end

      # And every fault a `code:` names is in the table.
      for [_, name] <- Regex.scan(~r/\bcode: :([a-z_]+)/, text) do
        assert String.to_atom(name) in named, "#{name} is given and is not in the table"
      end
    end

    test "shows every diagnostic by a program, or says why not and has a test of it elsewhere" do
      {_library, cases} = library()
      tests = Path.wildcard(Path.join(__DIR__, "**/*.{ex,exs}")) -- [__ENV__.file]

      named =
        for(
          file <- tests ++ cases,
          [code] <- Regex.scan(~r/H\d{4}/, File.read!(file)),
          uniq: true,
          do: code
        ) ++ for({_kind, {_make, code}} <- link_cases(), do: code)

      unshown = Codes.Examples.unshown()

      for entry <- Codes.all() do
        case entry.example do
          nil ->
            assert is_binary(unshown[entry.name]), "#{entry.name} has no example and no reason"
            assert entry.code in named, "#{entry.name} (#{entry.code}) is shown by no test"

          _example ->
            refute is_map_key(unshown, entry.name),
                   "#{entry.name} has an example and a reason for none"
        end
      end

      assert Map.keys(unshown) -- Enum.map(Codes.all(), & &1.name) == []
      assert Map.keys(Codes.Examples.all()) -- Enum.map(Codes.all(), & &1.name) == []
    end
  end

  describe "the example of" do
    alias Herbrand.Diagnostic.Codes

    # What the check says of a rule module's body: every diagnostic of
    # the program an engine is to host whole.
    defp said(body) do
      name = "Herbrand.CodesTest.Example#{System.unique_integer([:positive])}"
      source = "defmodule #{name} do\n  use Herbrand.Rules\n#{body}\nend\n"

      # An example may warn as it compiles (a variable used once): the check says it too.
      {[{module, _} | _], _warnings} =
        Code.with_diagnostics(fn -> Code.compile_string(source, "example.ex") end)

      found =
        case Link.trace(module) do
          {:ok, linked} -> Check.diagnostics(linked, interface: true, complete: true)
          {:error, error} -> [Check.link_error(error)]
        end

      # A message that names the module names it `Example` in the table.
      Enum.map(found, &%{&1 | message: String.replace(&1.message, inspect(module), "Example")})
    end

    for %{example: example} = entry <- Herbrand.Diagnostic.Codes.all(), example != nil do
      test "#{entry.code} #{entry.name} is given its code and its message, and is put right" do
        %{code: code, name: name, example: example} = Codes.fetch!(unquote(entry.name))

        found = said(Codes.example(name, :wrong))
        assert %Diagnostic{} = given = Enum.find(found, &(&1.code == code)), inspect(found)
        assert given.message == example.says
        assert is_binary(given.help) and given.help != ""
        assert given.severity == :warning or given.severity == Codes.fetch!(name).severity

        if right = Codes.example(name, :right) do
          put_right = said(right)

          refute Enum.any?(put_right, &(&1.code == code or Diagnostic.error?(&1))),
                 inspect(put_right)
        end
      end
    end
  end
end
