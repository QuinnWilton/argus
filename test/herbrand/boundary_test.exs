defmodule Herbrand.BoundaryTest do
  @moduledoc """
  Herbrand is built inside argus and leaves it as a package of its own, so
  nothing under `Herbrand` may know of `Argus`: not a call, not a struct,
  not a module's name held as data.
  """

  use ExUnit.Case, async: true

  # Herbrand's modules, its Mix compiler among them. The tests' own
  # support (`Herbrand.Test.*`) is not Herbrand: it holds Herbrand to
  # argus's rules and to argus's FlowLog toolchain.
  defp herbrand_modules do
    for module <- Application.spec(:argus_beam, :modules),
        name = Atom.to_string(module),
        String.starts_with?(name, "Elixir.Herbrand") or
          name == "Elixir.Mix.Tasks.Compile.Herbrand",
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
          Mix.Tasks.Compile.Herbrand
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
end
