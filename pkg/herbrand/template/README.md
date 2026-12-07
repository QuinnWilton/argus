# Herbrand

[![CI](https://github.com/QuinnWilton/herbrand/actions/workflows/ci.yml/badge.svg)](https://github.com/QuinnWilton/herbrand/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/herbrand.svg)](https://hex.pm/packages/herbrand)
[![Docs](https://img.shields.io/badge/docs-hexdocs-blue.svg)](https://hexdocs.pm/herbrand)

Typed Datalog written as Elixir modules: a checker, a reference engine, and
the lowering that runs the same programs on FlowLog.

Herbrand is pure Elixir. It starts no process and builds no engine. A program
is written, checked and solved with this package alone, and a host that owns a
[FlowLog](https://github.com/flowlog-rs/flowlog) engine runs the same program
incrementally. Herbrand was written for [argus](https://github.com/QuinnWilton/argus),
whose analyses are Herbrand programs.

## Installation

```elixir
def deps do
  [
    {:herbrand, "~> 0.1.0"}
  ]
end
```

Herbrand needs Elixir 1.19 or later.

argus (`argus_beam`) currently ships its own copy of the `Herbrand.*` modules.
A project depends on `herbrand` or on `argus_beam`, not both: with both, every
`Herbrand.*` module is defined twice. A project that has argus writes its
rules against the copy argus brings, and takes the statement macros into its
formatter with `import_deps: [:argus_beam]`.

## Writing rules

A rule module holds declarations and rules:

```elixir
defmodule MyApp.Rules.Reach do
  use Herbrand.Rules

  input edge(from: symbol, to: symbol)

  @doc "Every node `to` that `from` reaches."
  relation reaches(from: symbol, to: symbol)
  output reaches

  rule reaches(f, t), do: edge(f, t)

  rule reaches(f, t) do
    reaches(f, m)
    edge(m, t)
  end
end
```

Modules `include` one another, and a program is the modules reached from an
entry:

```elixir
defmodule MyApp.Reachability do
  use Herbrand.Program, entry: MyApp.Rules.Reach
end
```

The statement macros are written without parentheses. Take them into your
formatter from the package:

```elixir
# .formatter.exs
[import_deps: [:herbrand], inputs: ["{mix,.formatter}.exs", "{lib,test}/**/*.{ex,exs}"]]
```

## Checking

Add the `:herbrand` compiler after the compilers that build your modules:

```elixir
def project do
  [compilers: Mix.compilers() ++ [:herbrand], ...]
end
```

`mix compile` then links and checks every program the project defines. A
fault is a compiler diagnostic at the rule it is in, printed as a source
frame, with a code (`H0401`, `H0311`) and what to write instead. Every code is
in one table, `Herbrand.Diagnostic.Codes`, and `Herbrand.explain("H0401")`
says what one means with a program that shows it.

By hand, `Herbrand.check/2` answers the program elaborated or its
diagnostics, and `Herbrand.check!/2` raises with them:

```elixir
iex> {:ok, elaborated} = Herbrand.check(MyApp.Reachability)
iex> elaborated.entry
MyApp.Rules.Reach
```

## Running

On the reference engine, which is the semantics made to run:

```elixir
iex> Herbrand.solve(MyApp.Rules.Reach, %{edge: [["a", "b"], ["b", "c"]]})
{:ok, %{"reaches" => [["a", "b"], ["a", "c"], ["b", "c"]]}}
```

On FlowLog, Herbrand holds everything but the engine. `Herbrand.FlowLog`
lowers the program to what FlowLog has and writes its text and manifest
(`prepare/1`), writes the inputs' rows as the engine reads them (`inputs/2`),
and reads what the engine wrote back as the program's answer (`answer/2`), in
the shape the reference engine answers in. argus builds and keeps the engines,
and solves a program in one call (`Argus.FlowLog.solve/3`, a function of
argus's, in a project that depends on `argus_beam`).

## The language, and what a program means

[`docs/herbrand/reference.md`](docs/herbrand/reference.md) lists every
statement, type, built-in, option and diagnostic, with examples that a test
compiles and solves, as one does the modules and the calls shown here.
[`docs/herbrand/semantics.md`](docs/herbrand/semantics.md) says which rows
each relation holds, sentence by sentence. Every sentence an engine is held to
has cases in `Herbrand.Conformance`, which the reference engine runs here and
a host runs on its FlowLog.
[`docs/herbrand/porting-from-souffle.md`](docs/herbrand/porting-from-souffle.md)
is for rules that come from Soufflé.

## What is promised

Herbrand is 0.x. Its modules are in three tiers, which the `Herbrand` module's
documentation lists: stable; documented and not promised (the IR, the passes,
the `.dl` reader and printer, the conformance suite), each of which says so;
and internal, which have no documentation.

## License

MIT
