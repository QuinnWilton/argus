defmodule Herbrand.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/QuinnWilton/herbrand"

  def project do
    [
      app: :herbrand,
      version: @version,
      # The floor is the host's: argus resolves on 1.19.
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      elixirc_paths: elixirc_paths(Mix.env()),
      dialyzer: [
        plt_add_apps: [:ex_unit, :mix],
        plt_local_path: "priv/plts/project.plt",
        plt_core_path: "priv/plts/core.plt"
      ],

      # Hex
      description:
        "Typed Datalog written as Elixir modules: a checker, a reference engine, " <>
          "and the lowering that runs the same programs on FlowLog.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      homepage_url: @source_url,
      name: "Herbrand"
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto]
    ]
  end

  # The tests' support (generators, fixtures' readers, the tables some
  # tests share) is under the tests' own tree.
  defp elixirc_paths(:test), do: ["lib", "test/herbrand/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Diagnostics rendered as source frames.
      {:pentiment, "~> 0.2"},

      # Dev/Test
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.35", only: :dev, runtime: false},
      {:stream_data, "~> 1.0", only: [:dev, :test]}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib docs/herbrand mix.exs README.md LICENSE CHANGELOG.md .formatter.exs)
    ]
  end

  defp docs do
    [
      main: "Herbrand",
      source_ref: "v#{@version}",
      source_url: @source_url,
      extras: [
        "README.md",
        "docs/herbrand/reference.md",
        "docs/herbrand/semantics.md",
        "docs/herbrand/porting-from-souffle.md",
        "CHANGELOG.md"
      ],
      groups_for_modules: [
        Stable: [
          Herbrand,
          Herbrand.Rules,
          Herbrand.Program,
          Herbrand.Program.Manifest,
          Herbrand.Program.Error,
          Herbrand.Link,
          Herbrand.Link.Linked,
          Herbrand.Link.Origins,
          Herbrand.Link.Error,
          Herbrand.Check,
          Herbrand.Check.Error,
          Herbrand.Diagnostic,
          Herbrand.Diagnostic.Span,
          Herbrand.Diagnostic.Label,
          Herbrand.Reference,
          Herbrand.Reference.Error,
          Herbrand.FlowLog,
          Herbrand.FlowLog.Prepared,
          Herbrand.Lint
        ],
        "Documented, not promised": [
          Herbrand.IR,
          ~r/^Herbrand\.IR\./,
          Herbrand.Pass,
          Herbrand.Pass.Error,
          Herbrand.Values,
          Herbrand.Values.Boundary,
          Herbrand.Values.Schema,
          Herbrand.Values.Type,
          Herbrand.Vocabulary,
          Herbrand.FlowLog.Emit,
          Herbrand.Dl.Parser,
          Herbrand.Dl.Parsed,
          Herbrand.Dl.ParseError,
          Herbrand.Dl.Printer,
          Herbrand.Dl.Printed,
          Herbrand.Dl.Printer.Error,
          Herbrand.Conformance,
          Herbrand.Conformance.Case,
          Herbrand.Nominal
        ]
      ],
      # The internal modules are named in the documented ones' text, and
      # have no page to link to.
      skip_code_autolink_to: &internal?/1
    ]
  end

  # Whether a reference in a document's code is to what has no page: a
  # module with `@moduledoc false` or a function or type of one, asked as
  # the documents are written, when the modules are compiled; or a module
  # of argus, the host the documents name, which is no dependency.
  defp internal?(reference) do
    module =
      reference
      |> String.replace(~r/^[ct]:/, "")
      |> String.split(~r{[./][a-z_][A-Za-z0-9_?!]*/\d+$})
      |> hd()

    String.starts_with?(module, "Argus.") or
      (module =~ ~r/^[A-Z][A-Za-z0-9.]*$/ and
         match?({:docs_v1, _, _, _, :hidden, _, _}, Code.fetch_docs(Module.concat([module]))))
  end
end
