defmodule Herbrand.BoundaryTest do
  @moduledoc """
  Herbrand is built inside argus and leaves it as a package of its own, so
  nothing under `Herbrand` may know of `Argus`: not a call, not a struct,
  not a module's name held as data.

  Its tests leave with it. Those that need neither FlowLog nor argus's
  rules are one tree, `test/herbrand`, with the support they need under
  `test/herbrand/support`; nothing in that tree names `Argus` or a
  support module that is argus's (`test/support`). The tests that hold
  Herbrand to an engine or to argus's rules are beside this one.
  """

  use ExUnit.Case, async: true

  # Herbrand's modules, its Mix compiler among them. The tests' own
  # support (`Herbrand.Test.*`) is not Herbrand: it holds Herbrand to
  # argus's rules and to argus's FlowLog toolchain.
  defp herbrand_modules do
    for module <- Application.spec(:argus_beam, :modules),
        name = Atom.to_string(module),
        name == "Elixir.Herbrand" or String.starts_with?(name, "Elixir.Herbrand.") or
          name in ["Elixir.Mix.Tasks.Compile.Herbrand", "Elixir.Mix.Tasks.Herbrand.Nominal"],
        not String.starts_with?(name, "Elixir.Herbrand.Test."),
        do: module
  end

  # Every atom a compiled module holds: those its code names (calls,
  # structs, aliases) and those inside its literals.
  defp atoms(module), do: code_atoms(module) ++ literal_atoms(module)

  defp code_atoms(module) do
    {:ok, {^module, [atoms: atoms]}} = :beam_lib.chunks(:code.which(module), [:atoms])
    Enum.map(atoms, fn {_index, atom} -> atom end)
  end

  defp literal_atoms(module) do
    {:ok, {^module, [literals: literals]}} = :beam_lib.chunks(:code.which(module), [:literals])
    term_atoms(literals, [])
  end

  defp term_atoms(term, acc) when is_atom(term), do: [term | acc]
  defp term_atoms(term, acc) when is_list(term), do: improper_atoms(term, acc)
  defp term_atoms(term, acc) when is_tuple(term), do: term_atoms(Tuple.to_list(term), acc)
  defp term_atoms(term, acc) when is_map(term), do: term_atoms(Map.to_list(term), acc)
  defp term_atoms(_term, acc), do: acc

  defp improper_atoms([head | tail], acc), do: improper_atoms(tail, term_atoms(head, acc))
  defp improper_atoms([], acc), do: acc
  defp improper_atoms(tail, acc), do: term_atoms(tail, acc)

  test "the modules under Herbrand are found" do
    modules = herbrand_modules()

    for module <- [
          Herbrand,
          Herbrand.FlowLog,
          Herbrand.IR,
          Herbrand.Dl.Parser,
          Herbrand.Dl.Printer,
          Herbrand.FlowLog.Emit,
          Herbrand.Program,
          Herbrand.Rules,
          Herbrand.Link,
          Herbrand.Link.Origins,
          Herbrand.Check,
          Herbrand.Check.Normal,
          Herbrand.Check.Types,
          Herbrand.Check.Safety,
          Herbrand.Check.Stratify,
          Herbrand.Diagnostic,
          Herbrand.Pass.Instantiate,
          Herbrand.Reference,
          Herbrand.Reference.Plan,
          Herbrand.Reference.Value,
          Mix.Tasks.Compile.Herbrand,
          Mix.Tasks.Herbrand.Nominal
        ],
        do: assert(module in modules)
  end

  test "no Herbrand module names an Argus module" do
    offenders =
      for module <- herbrand_modules(),
          atom <- atoms(module),
          name = Atom.to_string(atom),
          name == "Elixir.Argus" or String.starts_with?(name, "Elixir.Argus."),
          uniq: true,
          do: {module, atom}

    assert offenders == []
  end

  test "the check sees a name in a module's code and in its literals" do
    assert Herbrand.IR.Program in code_atoms(Herbrand.Dl.Parser)
    assert :uint16 in literal_atoms(Herbrand.IR)
    assert Argus.RawFile in atoms(Argus.Dl.Program)
  end

  # A query of the graph is versioned by the code it reaches
  # (`Roux.Code`). Were Herbrand reachable from one, an edit to Herbrand
  # would re-key it, its move to a package of its own would re-key every
  # one, and the protocols its diagnostics render through would set a VM
  # that consolidated them apart from one that did not. The rules are
  # compiled by Herbrand and solved without it; the one function that
  # runs a Herbrand program (`Argus.FlowLog.solve/3`) names its module
  # at run time.
  test "no query of the graph has Herbrand in the code it is versioned by" do
    graph =
      for module <- Application.spec(:argus_beam, :modules),
          String.starts_with?(Atom.to_string(module), "Elixir.Argus.Graph"),
          do: module

    assert Argus.Graph.Solve in graph

    assert {:ok, closure} =
             Roux.Code.closure([Argus.FlowLog | graph],
               exclude: &Argus.Graph.Reads.schema_module?/1
             )

    assert Argus.FlowLog in Enum.map(closure, &elem(&1, 0))

    reached = for {module, _location} <- closure, module in herbrand_modules(), do: module
    assert reached == []

    # The module the function names is there, though nothing calls it
    # by name.
    assert Code.ensure_loaded?(Argus.FlowLog.Hosted)
    assert function_exported?(Argus.FlowLog.Hosted, :solve, 3)
  end

  describe "the tests that leave with Herbrand" do
    @tree Path.expand("../../herbrand", __DIR__)

    defp travelling, do: Path.wildcard(Path.join(@tree, "**/*.{ex,exs}"))

    # The support modules a file names, and those the tree defines.
    defp support_named(text) do
      ~r/Herbrand\.Test\.([A-Z][A-Za-z]*)/ |> Regex.scan(text) |> Enum.map(&List.last/1)
    end

    defp support_defined do
      for file <- Path.wildcard(Path.join(@tree, "support/*.ex")),
          [_, name] <-
            Regex.scan(~r/^defmodule Herbrand\.Test\.([A-Za-z]+) do$/m, File.read!(file)),
          do: name
    end

    test "are found, tests and support" do
      files = Enum.map(travelling(), &Path.relative_to(&1, @tree))

      for file <- ~w[rules_test.exs reference_test.exs flowlog_test.exs dl/parser_test.exs
                     pass/range_test.exs values_property_test.exs support/answers.ex
                     support/generate.ex],
          do: assert(file in files)

      assert "Answers" in support_defined()
      refute "Engines" in support_defined()
    end

    test "name no Argus module" do
      offenders =
        for file <- travelling(),
            File.read!(file) =~ ~r/\bArgus\b/,
            do: Path.relative_to(file, @tree)

      assert offenders == []
    end

    test "name no support module but their own" do
      defined = support_defined()

      offenders =
        for file <- travelling(),
            name <- file |> File.read!() |> support_named() |> Enum.uniq(),
            name not in defined,
            do: {Path.relative_to(file, @tree), name}

      assert offenders == []
    end

    test "are not tagged for an engine" do
      offenders =
        for file <- travelling(),
            File.read!(file) =~ ~r/@(tag|describetag|moduletag) :(flowlog|parity)\b/,
            do: Path.relative_to(file, @tree)

      assert offenders == []
    end
  end
end
