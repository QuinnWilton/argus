defmodule Herbrand.TiersTest do
  @moduledoc """
  The public surface, held: which modules under `Herbrand` are
  documented, and which of those say they are not promised. A module
  added without a decision about its tier fails here, as does one whose
  documentation is taken away or given back.
  """

  use ExUnit.Case, async: true

  # What a rule author and a host call (`Herbrand`, "What is promised").
  @stable [
    Herbrand,
    Herbrand.Check,
    Herbrand.Check.Error,
    Herbrand.Diagnostic,
    Herbrand.Diagnostic.Codes,
    Herbrand.Elaborated,
    Herbrand.Diagnostic.Label,
    Herbrand.Diagnostic.Span,
    Herbrand.FlowLog,
    Herbrand.FlowLog.Prepared,
    Herbrand.Link,
    Herbrand.Link.Error,
    Herbrand.Link.Linked,
    Herbrand.Link.Origins,
    Herbrand.Lint,
    Herbrand.Program,
    Herbrand.Program.Error,
    Herbrand.Program.Manifest,
    Herbrand.Reference,
    Herbrand.Reference.Error,
    Herbrand.Rules,
    Mix.Tasks.Compile.Herbrand
  ]

  # Documented, and each says it is not promised.
  @unpromised [
    Herbrand.Conformance,
    Herbrand.Conformance.Case,
    Herbrand.Dl.Parsed,
    Herbrand.Dl.Parser,
    Herbrand.Dl.Printed,
    Herbrand.Dl.Printer,
    Herbrand.FlowLog.Emit,
    Herbrand.IR,
    Herbrand.Lowered,
    Herbrand.Nominal,
    Herbrand.Pass,
    Herbrand.Souffle,
    Herbrand.Values,
    Herbrand.Values.Boundary,
    Herbrand.Values.Schema,
    Herbrand.Values.Type,
    Herbrand.Vocabulary,
    Mix.Tasks.Herbrand.Nominal
  ]

  # Exceptions the documented modules raise: documented with them.
  @errors [Herbrand.Dl.ParseError, Herbrand.Dl.Printer.Error, Herbrand.Pass.Error]

  # Every module compiled beside `Herbrand`, whatever application they
  # are in: a host that carries Herbrand's sources has them in its own.
  defp modules do
    dir = Herbrand |> :code.which() |> Path.dirname()

    for pattern <- [
          "Elixir.Herbrand.beam",
          "Elixir.Herbrand.*.beam",
          "Elixir.Mix.Tasks.*Herbrand*.beam"
        ],
        beam <- Path.wildcard(Path.join(dir, pattern)),
        module = beam |> Path.basename(".beam") |> String.to_atom(),
        not test_support?(module),
        do: module
  end

  # A test's own modules are compiled beside the library's in a test
  # build, and are no part of the surface.
  defp test_support?(module) do
    source = module.module_info(:compile)[:source] |> List.to_string()
    source =~ ~r{/test/(.*/)?support/}
  end

  defp moduledoc(module) do
    {:docs_v1, _annotation, _language, _format, doc, _meta, _docs} = Code.fetch_docs(module)
    doc
  end

  defp ir?(module), do: String.starts_with?(inspect(module), "Herbrand.IR.")

  test "the documented modules are the stable ones, the unpromised ones, and the IR's structs" do
    documented = for module <- modules(), is_map(moduledoc(module)), not ir?(module), do: module

    assert Enum.sort(documented) == Enum.sort(@stable ++ @unpromised ++ @errors)
  end

  test "every other module is internal: it has no documentation" do
    for module <- modules(), not is_map(moduledoc(module)) do
      assert moduledoc(module) == :hidden,
             "#{inspect(module)} has neither documentation nor `@moduledoc false`"
    end
  end

  test "a module that is not promised says so" do
    for module <- @unpromised do
      %{"en" => text} = moduledoc(module)
      assert text =~ "Documented, not promised", inspect(module)
    end

    for module <- @stable do
      %{"en" => text} = moduledoc(module)
      refute text =~ "Documented, not promised:", inspect(module)
    end
  end

  test "the pass author's helpers are not part of the documented surface" do
    {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(Herbrand.Pass)

    shown =
      for {{:function, name, arity}, _line, _signature, doc, _meta} <- docs, doc != :hidden do
        {name, arity}
      end

    assert Enum.sort(shown) == [
             features: 1,
             flat_name: 1,
             lower: 2,
             passes: 0
           ]
  end
end
