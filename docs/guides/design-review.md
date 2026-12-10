# Reviewing a project's design

Argus's analyses look for defects: a race, a lost message, a process that
outlives its supervisor. The design review looks for something else: code
the project carries and no longer needs, parameters nothing varies, servers
that hold nothing, and docs that name what is gone. Its findings are leads for a
person, or an agent, deciding what to change, never defects. Each says what
it is evidence of and what to do about it.

The `:argus` compiler runs the kinds that were found to state nothing
untrue, an export only its own module calls, a parameter every call gives one
constant, a parameter only handed on and an option no call gives, as part of
its default analyses. The task reports every kind,
with what to check before acting on each:

```sh
mix argus.design .
```

```text
argus: reviewing /home/me/my_app (my_app)
  private_candidate: 7
  constant_argument: 3
  unread_parameter: 0
  unpassed_option: 1
  unread_config: 0
  unused_export: 2
  test_only_export: 1
  stateless_server: 0
  stale_doc_ref: 1
argus: wrote /home/me/my_app/_build/argus_design/report.md
```

## What it finds

| Finding | What it is | What to do |
|---|---|---|
| Unused export | An exported function nothing calls, captures, applies, spawns or routes to, and no source, test or configuration names | Delete it |
| Export only its own module calls | Exported, but called only from inside its module | Make it private |
| Export only tests use | Called by nothing in the program, named by tests | Delete it and its test, or move it to `test/support` |
| Constant argument | A parameter every call gives the same constant, over two calls or more | Let the function say the value; where it is a mode, ask whether the other mode is dead |
| Parameter nothing reads | A parameter a function only hands on, down a line of functions that end in one ignoring it (`_opts`) | Drop it along the line |
| Option no call gives | An option a function reads (`Keyword.get(opts, :retries, 3)`) that no call of it gives, where every call is the program's and writes its options out | Say the default in the function and drop the option |
| Configuration nothing reads | A key `config/` sets for the project's own application that no code reads, at run time or compile time | Check its spelling against its reader, or drop it |
| Server that keeps no state | A GenServer whose process holds nothing between messages | Make its calls plain functions, or say why its callers queue |
| Stale doc reference | A doc, guide or README naming a function nothing defines | Point it at what replaced the function |

What it judges depends on the project's kind. In an application (one that
starts an application and is no Hex package, or a rebar3 project some of
whose apps are none), every export is the project's to take back. A library's documented exports are for code the review cannot
see, so only its hidden ones are judged: `@doc false` in Elixir, edoc's
`@private` or `@hidden` or `-doc false` in Erlang (before `-module`, the
module's every function). The projects that depend on a library are read for
their calls of it (see [consumers](#consumers)). `kind:` says which a project
is where the review reads it wrong.

Code a generator wrote (a file whose head says it is generated, as gpb's and
Phoenix's generators write, or a parser beside the `.yrl`, `.xrl` or `.peg`
grammar it was generated from) is not judged: its exports and its parameters
are the generator's.

## Running it

`mix argus.design PATH` reviews the project at `PATH` as it was last
compiled: a Mix project (an umbrella too) or a rebar3 one. It runs from any
Mix project that has argus as a dependency, including argus's own checkout,
so a rebar3 project is reviewed from beside it:

```sh
mix compile                                        # or rebar3 compile
mix argus.design ../my_erlang_app --out /tmp/review
```

The project is read, never run: its beams for what calls what, its sources
for what they name, and its dependencies for the callbacks of the behaviours
it implements. The report and
the facts it was solved over go to `--out` (`PATH/_build/argus_design` by
default). A second run over the same beams reads the facts the first one
extracted.

`--env ENV` names the build to read: a Mix environment (`dev`), or a rebar3
profile (`default`, which `dev` stands for).

### What the sources add

A beam cannot say everything the code does. A call in a module attribute, a
macro's body or a `quote` runs at compile time; a test is compiled into no
beam of the program; a configuration file names a function as `{M, :f,
args}`; a release script calls `M.f` from shell text. The review reads the
sources for these:

- Elixir files are parsed (never compiled) and walked with the aliases and
  imports in scope, so `Accounts.get(id)` under `alias MyApp.Accounts` names
  `MyApp.Accounts.get`.
- Elixir arguments that name a function are read as naming it: a module
  and an atom side by side (`Task.Supervisor.start_child(sup, M, :f, args)`),
  an action handed to a plug's `call` (`Controller.call(conn, :show)`), a
  `:logger` handler (whose callbacks `:logger` calls), and `unquote(__MODULE__)`
  in a `quote`. A test that `use`s a case template calls the functions its
  `using` block imports. A function a dependency's `use` lets the module
  write over (`defoverridable`) is the dependency's to call.
- Erlang files (`.erl`, `.hrl`, `.app.src`, `.config`, `.escript`, and a
  cuttlefish `.schema`) are read as tokens, never preprocessed, so a macro or
  a missing include leaves the rest readable. `m:f(...)`, `fun m:f/a`,
  `?MODULE:f(...)`, an `m, f` side by side (`{m, f, ...}`,
  `apply(m, f, ...)`, `{Hook, m, f, Arity}`), a function `-import`ed and
  called unqualified, and a logger `formatter => {m, Config}` name a
  function; a call inside `-ifdef(TEST)`, the module's own included, is a
  test's. A function `@on_load` names is the loader's to call.
- An Erlang module's own atoms name its functions where something calls them
  by that name: a gen_statem's states (`{next_state, busy, Data}`), a cowboy
  handler's content functions, a local `fun f/2` handed on. A module started
  as a behaviour (`gen_server:start_link(..., ?MODULE, ...)`), handed to
  `sys:handle_system_msg`, or tagging a tuple with a behaviour (`{cowboy_rest,
  Req, State}`) has that behaviour's callbacks called, `-behaviour` or not.
- A call through a module held in a value (`Mod:f(...)`, `apply(Mod, f,
  args)`, `state.repo.get(...)`) names `f` of every module that exports it.
- `doctest Mod` runs the examples in its functions' docs: each is tested,
  and kept public.
- Templates and shell scripts under `rel/` are read for `Mod.fun`.
- The configuration (`config/*.exs`, an Erlang `config/*.config`) is read
  for the keys it sets of each application's environment, and each built
  `.app` for the keys its code reads at compile time (`compile_env`).
- The README and `docs/` or `guides/` are read for the functions they name:
  `` `MyApp.Repo.get/2` `` or `` `my_repo:get/2` ``, the name alone between the
  backticks. A changelog, a release's notes (`NEWS.md`) and a migration
  guide are not: they name what a release removed on purpose.

## The baseline

A project that adopts the review holds the findings it has decided about in
a baseline, and fails on any new one:

```sh
mix argus.design . --update-baseline   # write .argus/design.baseline
mix argus.design . --check             # fail on a finding it does not list
```

Each line of the baseline is one finding's key. Write why it is held after
` # ` on its line; `--update-baseline` keeps the reason while the finding
stays, and drops the lines of findings that are gone. `--check` lists the
gone ones too, for the next update. A line's reason is shown beside the
finding in the report's *Held in the baseline*.

```text
unused_export MyApp.Legacy.import/1  # called from the ops runbook
stateless_server MyApp.Mailer  # serialises the provider's rate limit
```

Helpers that tests also reach (a module's own helper that a test calls
directly) are observations, shown folded in the report and never held: the
baseline is for decisions.

### As a presubmit rule

With presubmit as a dependency, `Argus.Design.Presubmit` runs the check on
each commit that changes an `.ex` or `.erl` file:

```elixir
# .presubmit.exs
[Argus.Design.Presubmit]
```

`:design_ratchet` fails a commit that adds a finding the baseline does not
list. The rule compiles the project and reviews the build, so it reads the
working tree as compiled.

### In the compiler

`Argus.Design.Analysis` reports the findings as argus's own analyses are
reported, from the `:argus` compiler, `mix argus` and the `argus` command,
each kind under its own name. argus's `:default` set brings it, with the
kinds that were found to state nothing untrue of the projects the review was
checked against: an export only its own module calls (`private_candidate`)
a parameter every call gives one constant (`constant_argument`), a parameter
a function only hands on, which nothing reads (`unread_parameter`), and an
option a function reads that no call gives (`unpassed_option`). A project
that names no analyses runs them. The other kinds run where they are
named beside the set, since a caller the review cannot see makes them wrong
at times:

```elixir
[
  app: :my_app,
  argus: [analyses: [:default, :unused_export, :stale_doc_ref]]
]
```

A list without `:default` leaves the review out (`analyses: [:mailbox,
:races]`), and `ignore:` takes its kinds as it takes any analysis's.

Every finding is `:info`. The review reads the project's sources as well as
its beams: the build keeps what each file said under `_build/<env>/argus_design`,
so a compile parses only the files that changed. Where there is no project
the review can read (a Gleam project, one not compiled), it reports nothing.

## Configuration

The review's options go under `design:` in the project's argus
configuration (`Argus.Config`), in `project/0`, and the command line's flags
say otherwise for one run:

```elixir
[
  app: :my_app,
  argus: [
    design: [
      baseline: ".argus/design.baseline",
      consumers: ["../my_app_web"],
      kind: :application
    ]
  ]
]
```

A rebar3 project writes them under `{argus, [{design, [...]}]}` in its
`rebar.config`. A project reviewed from outside has its `mix.exs` read, not
run: the `argus:` keyword must be written out there, not computed.

| Option | Flag | Default | |
|---|---|---|---|
| `baseline` | `--baseline FILE` | `.argus/design.baseline` | The ratchet's file, from the project's root |
| `consumers` | `--consumers DIR,...` | the projects beside this one that depend on it | The roots of projects whose calls of this one are uses |
| `kind` | `--kind application\|library` | a package is a library | Whether every export is judged, or a library's hidden ones |

### Consumers

A library's export may be called only by the projects that use it. Without
`consumers`, the review reads the projects in the same directory as this one
whose `mix.exs` or `rebar.config` depends on one of its apps, by name or by
a `path: "../dir"`. Name them where they live elsewhere.

## What it cannot see

The review reads what the code says. It cannot see:

- a call made by a name built at run time (`apply(mod, String.to_atom(name),
  args)`) beyond the modules argus resolves the name to;
- a caller outside the project and its consumers: an operator's remote
  console, a script in another repository, a library calling back by a name
  it was configured with;
- a function named only as data handed to a helper that applies it
  (`fetch(Registry, stats)`), or a module built at run time (smerl's forms).

Where it says *delete* and something calls the function anyway, hold the
finding in the baseline and name the caller in the reason.
