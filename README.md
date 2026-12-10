# Argus

[![CI](https://github.com/QuinnWilton/argus/actions/workflows/ci.yml/badge.svg)](https://github.com/QuinnWilton/argus/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/argus_beam.svg)](https://hex.pm/packages/argus_beam)
[![Docs](https://img.shields.io/badge/docs-hexdocs-blue.svg)](https://hexdocs.pm/argus_beam)

Argus finds OTP and concurrency bugs in Elixir, Erlang and Gleam programs:

- supervisor children that depend on each other but restart independently;
- GenServers that deadlock calling each other;
- races on a registered name or an ETS key.

It analyzes compiled `.beam` files and reports findings at the source lines
involved.

![Argus reports a restart dependency between two children of a one_for_one supervisor](https://raw.githubusercontent.com/QuinnWilton/argus/main/images/coupling.png)

## Install and run

Argus runs its analyses on [FlowLog](https://github.com/flowlog-rs/flowlog)
engines: incremental Datalog that keeps its results up to date as your code changes,
so a recompile re-derives only what an edit reached. The Mix integration requires
Elixir 1.19 or later; prebuilt escripts require Erlang/OTP 28.

On macOS and Linux (arm64 or x86_64), a release ships its engines prebuilt: the
first run downloads them once (tens of megabytes, checked against the SHA-256 the
package names) and needs no Rust, for argus's own analyses and for rule modules of your own,
which run in the generic engine the download carries. Elsewhere, argus builds its
toolchain with [Rust](https://rustup.rs) 1.88 or later, once: a few minutes. Every
program then runs at once in the generic engine, and `mix argus.flowlog build`
compiles engines for argus's own, which solve a large project up to twice as fast.
`ARGUS_FLOWLOG_PREBUILT=0` turns the download off, so argus builds everything itself.
On Linux the prebuilt engines are linked static, so they run on any distribution:
glibc or musl (Alpine), old or new, and NixOS. Where argus builds its own, it needs
Rust and a C compiler (on NixOS, `nix-shell -p cargo rustc gcc`). A download or a
build that fails is tried again an hour later (or at once by `mix argus.flowlog
build`), not at every compile.

`ARGUS_OFFLINE=1` (or `--offline` on `mix argus`, `mix argus.flowlog`, the escript
and `rebar3 argus`) makes no network call: argus uses prebuilt engines only once
they are downloaded, Cargo builds from the crates `~/.cargo` already holds, and
`priors: :live` answers from the cache alone.

Build or fetch the engines ahead of time, in CI for instance, with
`mix argus.flowlog build`, and see what is installed with `mix argus.flowlog status`.
`ARGUS_FLOWLOG_ENGINE=generic` runs every program in the generic engine, and
`compiled` builds an engine for every program, rule modules of your own included.
They live in `~/.cache/argus/flowlog` (`ARGUS_FLOWLOG_DIR` names another directory,
`ARGUS_CARGO` another `cargo`).

What a run computes (each module's facts, each solve, a rule module of your own as
it is written for the engine) is kept in a blob store, `~/.cache/argus/store`, shared
by every project. `ARGUS_CACHE_DIR` names another, and so does `store:` in a
project's `argus:` configuration (a directory, relative to the project) or on a
call (`Argus.run_analyses(modules, store: dir)`); a run that names its store reads
and writes no other, which is how a CI job or a package's tests keep to themselves.
`ARGUS_NO_CACHE=1` keeps nothing. The toolchain directory above is apart from the
store on purpose: it is a build cache (the engines, and argus's own rules as files),
keyed by the text of each program and holding nothing of the code analyzed.

Both are under one directory, `~/.cache/argus` (`$XDG_CACHE_HOME/argus`), which
`ARGUS_HOME` moves whole, and a run's scratch files are there too (`scratch/`).

The store grows. Everything is kept by content, so each version of each module
adds its facts, and a few large projects analyzed with their dependencies reach
gigabytes and more than a million files; a toolchain built from source is some
hundreds of megabytes more, most of it Cargo's build directory. No run removes
anything: `mix argus.gc` (`argus gc` outside Mix) does, and says what went and
from where. It collects the store a project's runs use (what no project's last
run names any more, and kept solves unused for a week), the toolchains no run has
used for a month and what runs that were killed left behind, and never touches a
path outside those directories. Run it
from whatever cleans the machine up, a weekly job or a CI cache step; on a large
store it takes minutes. A run over a store not collected for a month says so, once a day.
`Argus.Env` lists every variable argus reads.

### Mix

Add Argus to your dependencies:

```elixir
def deps do
  [
    {:argus_beam, "~> 0.28", only: [:dev, :test], runtime: false}
  ]
end
```

`only:` and `runtime: false` keep Argus out of production builds and releases.

Argus needs `telemetry` 1.x, as its query engine (roux) does. A project that an
older dependency holds to `telemetry` 0.4 either updates it (`mix deps.update
telemetry` and the dependency that pins it) or runs the escript (below), which
carries its own dependencies and shares none with the project.

Then fetch dependencies and run an analysis. `mix argus` compiles the project first.

```sh
mix deps.get
mix argus                 # configured analyses, or the default set
mix argus coupling ets    # selected analyses
mix argus --all           # all bug-finding analyses
mix argus --list          # available analyses and sets
mix argus --format json   # findings as JSON
mix argus --fail-above 0  # fail CI on any finding
mix argus --fail-on error # fail CI on an error-severity finding
mix argus --timings       # what each analysis took, after the report
```

To report findings on every compile, append the `:argus` compiler. Editors can
show the findings as compiler diagnostics.

```elixir
def project do
  [
    compilers: Mix.compilers() ++ if(Mix.env() in [:dev, :test], do: [:argus], else: []),
    argus: [analyses: [:default, :ets], severity: [mailbox: :error]]
  ]
end
```

List `:argus` only in the environments that have the dependency: in any other,
such as a `MIX_ENV=prod` release build, Mix stops with "The task compile.argus
could not be found".

By default, error findings fail the compiler run (`fail_on: :warning` in `argus:`
makes warnings fail it too), and so does an analysis that failed to run.
`mix argus` reports and exits 0 unless it is told what fails it: `--fail-above`,
`--fail-on`, or a `fail_on:` written in the configuration.

A machine that has no engine does not fail your build: where there is no prebuilt
engine and no Rust, or the build or the download failed, the compiler says so in
one warning and `mix compile`, `mix test` and `iex -S mix` go on without argus's
findings. `engine: :require` in `argus:` makes that an error, for a CI job that
must not pass unanalyzed. `mix argus` was asked for the findings and has none to
give, so there it is an error (exit status 3), with the reason.

### rebar3

Add this to `rebar.config`, then run `rebar3 argus`. The plugin compiles the
project and downloads the specified Argus escript.

```erlang
{plugins, [rebar3_argus]}.
{argus_plugin, [{version, "0.28.0"}]}.
{argus, [{analyses, [default, ets]}]}.           % optional
{provider_hooks, [{post, [{compile, argus}]}]}.  % optional: run after compilation
```

### Gleam, erlang.mk, or a directory of BEAM files

Install the escript with Mix:

```sh
mix escript.install hex argus_beam
```

Or download a prebuilt escript and its SHA-256 checksum from
[GitHub releases](https://github.com/QuinnWilton/argus/releases). Put `argus` on
your `PATH`.

Build your project, then run:

```sh
argus                                 # current project
argus path/to/project --all
argus --project beams --ebin path/to/ebin
```

The escript reads existing BEAM files and warns about sources newer than their
compiled files. Configuration goes in `argus.config` as Erlang terms. Gleam
findings point to the generated Erlang source.

## Choose analyses

The analyses marked ✓ run by default.

| Analysis | Finds | Default |
|---|---|:---:|
| `startup` | blocking work, deadlocks and races during initialization | ✓ |
| `shutdown` | skipped cleanup, teardown that disrupts a peer, and programs a killed task leaves running | ✓ |
| `coupling` | processes that depend on each other but restart independently | ✓ |
| `structure` | invalid child specs, conflicting registrations and supervision mistakes | ✓ |
| `mailbox` | unhandled messages, missing replies and repeated resource acquisitions | ✓ |
| `failure` | swallowed errors, unchecked results and dropped resources | ✓ |
| `races` | check-then-act races on registered names, ETS keys or Mnesia records | ✓ |
| `blocking` | call cycles, nested waits, bottlenecks and unsafe distributed calls | |
| `state_machine` | unreachable `gen_statem` states and terminal states that never stop | |
| `ets` | table ownership, lifecycle and access-pattern problems | |
| `effects` | effects inside a transaction that a rollback cannot undo | |
| `unsafe_input` | atom exhaustion, unsafe deserialization and code execution | |
| `exposure` | inspect-visible secrets and TLS connections without peer verification | |
| `options` | keyword options a call writes and the function never reads | |
| `performance` | lists appended to or read by position in loops, and receive loops that grow the stack | |

Use analysis names or these sets in `analyses:`:

- `:default`: the analyses marked ✓, and the design review's exports only
  their own module calls and constant arguments
  ([below](#review-a-projects-design));
- `:all`: every analysis in the table;
- `:security`: `unsafe_input` and `exposure`;
- `:effects`: `effects`;
- `:otp`: `:all` except `:security` and `:effects`.

The separate `coverage` analysis reports missing analysis information. Request it
explicitly; `--all` excludes it.

`severity:` overrides the level for an analysis or set. To keep a finding you have
looked at out of the report without hiding the rest of its module, name its
analysis and where it is:

```elixir
argus: [ignore: [findings: [{:shutdown, MyApp.Writer}, {:races, {MyApp.Reading, :retry, 2}}]]]
```

Each finding's help names the entry that leaves it out, and an entry that
leaves nothing out is a warning.

See the
[configuration reference](https://hexdocs.pm/argus_beam/Argus.Config.html) for
severity, ignore rules and compiler settings.

## Review a project's design

`mix argus.design PATH` reviews a compiled project's design rather than
looking for defects. It reports exports nothing uses, exports only their own
module or only tests use, parameters every call fixes, servers that keep no
state, and stale doc references, and a baseline holds the findings a
project has decided about. The compiler's default analyses report its two
kinds that were found to state nothing untrue: exports only their own
module calls and constant arguments. See
[reviewing a project's design](docs/guides/design-review.md).

## Interpret findings

Argus analyzes your project's code by default. Add `--include-deps` to analyze
dependencies too. Dynamic calls and runtime configuration can leave gaps or
produce findings that do not apply to a particular deployment.

Use the [bug-class catalog](docs/bug-classes.md) to understand each finding's
evidence and limits. Start with the [contributor guide](CONTRIBUTING.md) to capture
a finding, inspect its rules and facts, or run a small extension. The
[analysis model](docs/design/analysis-model.md) and
[rule guide](docs/design/rule-style.md) explain the implementation contracts,
[package analyses](docs/design/package-analyses.md) explains how a package ships
analyses of its own, and the [glossary](docs/glossary.md) defines the terms they use.

## License

MIT
