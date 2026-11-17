defmodule Herbrand.CodesTest do
  @moduledoc """
  Every diagnostic code Herbrand can give has a test, and every way
  rule modules fail to link has a code.

  Both lists are read off the library, not kept here: the kinds of
  `Herbrand.Link.Error` from its type, and the codes from the library's
  own source. A code or a kind added to the library with no case here
  or elsewhere fails this module.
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
      not_rules: {fn -> link_error(Enum) end, "H006"},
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
         end, "H006"},
      unknown_relation: {fn -> link_error("rule pair(a, b), do: pear(a, b)") end, "H001"},
      unknown_field: {fn -> link_error("rule pair(a, b), do: wide(a: a, bb: b)") end, "H002"},
      arity: {fn -> link_error("fact pair(1)") end, "H003"},
      positional_too_wide:
        {fn -> link_error("rule pair(a, b), do: wide(a, b, _, _)") end, "H004"},
      incomplete: {fn -> link_error("rule wide(a: a, b: b), do: pair(a, b)") end, "H005"},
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
         end, "H007"},
      unresolved: {fn -> link_error("instance walk = Nowhere") end, "H007"},
      stale: {fn -> link_error(stale()) end, "H009"}
    }
  end

  describe "a link error" do
    test "of every kind has a case here" do
      assert Enum.sort(Map.keys(link_cases())) == Enum.sort(link_kinds())
    end

    test "of each kind is a diagnostic with its code, and help that is text or none" do
      for {kind, {make, code}} <- link_cases() do
        error = make.()
        assert error.kind == kind

        assert %Diagnostic{severity: :error, code: ^code, message: message, help: help} =
                 Check.link_error(error)

        assert is_binary(message) and message != "", inspect(kind)
        assert help == nil or is_binary(help), inspect(kind)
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

  describe "a diagnostic code" do
    # The library's source, beside the entry module's.
    defp sources(pattern) do
      root = Herbrand.module_info(:compile)[:source] |> List.to_string() |> Path.dirname()
      Path.wildcard(Path.join(root, pattern))
    end

    defp codes(files, pattern) do
      for file <- files, [code] <- Regex.scan(pattern, File.read!(file)), uniq: true, do: code
    end

    test "that the library gives is one some test names" do
      # A code is given as a string of its own. The conformance suite's
      # cases are tests, of what a program is rejected for.
      cases = sources("herbrand/conformance.ex") ++ sources("herbrand/conformance/**/*.ex")
      library = (sources("herbrand/**/*.ex") ++ sources("mix/tasks/*herbrand*.ex")) -- cases
      given = codes(library, ~r/"H\d{3}"/) |> Enum.map(&String.trim(&1, "\""))

      tests = Path.wildcard(Path.join(__DIR__, "**/*.{ex,exs}")) -- [__ENV__.file]

      named =
        codes(tests ++ cases, ~r/H\d{3}/) ++ for({_kind, {_make, code}} <- link_cases(), do: code)

      assert length(given) > 50
      assert Enum.sort(given -- named) == []
    end
  end
end
