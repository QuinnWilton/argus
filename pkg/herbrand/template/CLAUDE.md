# herbrand

Typed Datalog written as Elixir modules: a checker, a reference engine, and
the lowering that runs the same programs on FlowLog.

## What it does

- `Herbrand.Rules` is the language: a rule module's statements become
  `Herbrand.IR`, which the module answers as data.
- `Herbrand.Link` joins rule modules into one whole program, and
  `Herbrand.Check` checks it. `Mix.Tasks.Compile.Herbrand` does both for every
  program a project defines (`Herbrand.Program`).
- `Herbrand.Reference` solves a program as `docs/herbrand/semantics.md` says.
  It is the oracle: written to be read, not to be fast.
- `Herbrand.Pass` lowers the features FlowLog does not have, and
  `Herbrand.FlowLog` is everything about running on FlowLog but the engine.
- `Herbrand.Conformance` is the cases an engine is held to.

Herbrand is pure: no process, no application environment, no file written,
no engine. The engine is a host's (argus).

## Where this code comes from

Herbrand is developed inside argus and exported from it. Until argus depends
on this package, a change is made in argus's tree and exported again; the
first commit here names the argus commit it was taken from. The tests that
hold Herbrand to a FlowLog engine and to argus's rules live in argus
(`test/argus/herbrand`), and must pass there before a release that touches
`Herbrand.Pass` or `Herbrand.FlowLog.Emit`.

## Tiers

`Herbrand`'s module documentation lists what is stable, what is documented
and not promised, and that every module with `@moduledoc false` is internal.
`test/herbrand/tiers_test.exs` holds the lists: a new module needs a decision.

## Development commands

```bash
mix test                      # run all tests
mix format                    # format code
mix format --check-formatted  # check formatting
mix credo --strict            # lint
mix dialyzer                  # static analysis
mix docs                      # build the documentation
```

`HERBRAND_PROPERTY_RUNS=2000 mix test` gives every property that many runs.

## Commit message style

```
[component] brief description

Optional longer explanation.
```

## Testing conventions

- Tests are under `test/herbrand`, mirroring `lib/herbrand`.
- Test support (generators of programs, fixtures' readers, tables tests
  share) is under `test/herbrand/support`.
- Properties use `stream_data`.
- A test here needs no engine but the reference.

## Changelog

Every user-visible change must have an entry in `CHANGELOG.md` under an
`## Unreleased` section at the top.
