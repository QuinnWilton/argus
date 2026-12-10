defmodule Argus.Design.Rules do
  @moduledoc """
  Design findings over a whole program: code nothing uses, parameters
  nothing varies, servers that hold nothing, and docs that name what is
  gone.

  Solved over a project's facts with inputs `Argus.Design` writes
  beside them: what the sources name (`source_ref`), the callbacks of
  the behaviours the program implements, the functions it takes as
  values, and its routes.

    * `unused_export`: an exported function nothing calls, captures,
      applies, routes to or names in any source, tests included;
    * `private_candidate`: an exported function only its own module
      calls;
    * `test_only_export`: an exported function only tests name;
    * `constant_argument`: a parameter every call site gives one constant;
    * `unread_parameter`: a parameter a function only hands on, and
      nothing down the line reads;
    * `unpassed_option`: an option a function reads that no call gives;
    * `unread_config`: a key the configuration sets that no code reads;
    * `stateless_server`: a GenServer whose process holds nothing;
    * `stale_doc_ref`: a function a doc names that nothing defines.

  A library's documented function is its API: only an application's
  exports, and a library's `@doc false` ones, are judged.
  """

  use Herbrand.Rules

  include Argus.Rules.Base
  include Argus.Rules.Layer2

  @doc "A callback of a behaviour (or a protocol's function), read from the loaded module."
  input design_callback(behaviour: module_name, name: symbol, arity: number)

  @doc "A function name and arity something outside the code calls in any module (`child_spec/1`)."
  input design_entry(name: symbol, arity: number)

  @doc "A function something outside the code calls by name: a router's action, a config's MFA."
  input entry_mfa(mod: module_name, name: symbol, arity: number)

  @doc """
  A function something outside the code calls by name at whatever
  arity: a route's action (a controller that overrides `action/2` hands
  its actions more arguments), a factory ExMachina builds by name.
  """
  input entry_name(mod: module_name, name: symbol)

  @doc "A remote function the beams take as a value: an external fun or an `{M, :f, args}` literal."
  input taken_mfa(mod: module_name, name: symbol, arity: number)

  @doc """
  A function a source names as `Mod.fun` (or calls through an import),
  from another module: `lib` for the project's code, configuration and
  release scripts, `test` for its tests. A call in a module attribute, a
  macro or a `quote` runs at compile time and leaves no call in a beam.
  """
  input source_ref(mod: module_name, name: symbol, scope: symbol)

  @doc """
  An exported function a call through a module held in a value may
  reach: the sources call a function of its name on a module they do
  not spell (`state.repo.list_local(path)`, `impl().put(key)`).
  """
  input dynamic_ref(mod: module_name, name: symbol, scope: symbol)

  @doc """
  A function a library calls by name in any module that defines a
  marker function: Ecto calls a schema's `changeset/2` (`cast_assoc`,
  `cast_embed`), so a module with `__schema__/1` has it called.
  """
  input convention_entry(marker: symbol, name: symbol, arity: number)

  @doc "A module compiled from the project's tests (`test/support`): test code, not judged."
  input test_module(mod: module_name)

  @doc "A function a `~H` template in its own module calls."
  input template_call(mod: module_name, name: symbol)

  @doc """
  A function a module's docs, or a guide's text, name that no module
  defines (`Argus.Design.Sources`): `where` is the module or the file.
  """
  input stale_doc(where: symbol, names: symbol, exists: symbol)

  @doc "The project's kind: `application` (it starts one) or `library`."
  input project_kind(kind: symbol)

  @doc "A program module and the source file it is compiled from, relative to the repository."
  input module_file(mod: module_name, file: symbol)

  @doc """
  A key a configuration file sets: the application and the key as
  `arg_term` spells atoms, the file from the project's root, its line.
  """
  input config_set(app: symbol, key: symbol, file: symbol, line: number)

  @doc "An application the project builds, spelled as an atom."
  input project_app(app: symbol)

  @doc "A key the project's code reads of an application's environment at compile time (`compile_env`)."
  input compile_env_read(app: symbol, key: symbol)

  @doc "A source file whose head says it is generated."
  input generated_file(file: symbol)

  @doc "A function a test runs the doc examples of (`doctest Mod`): it must stay public."
  input doctested(mod: module_name, name: symbol, arity: number)

  @doc """
  A function a macro lets the module that `use`s it write over
  (`defoverridable`), by the macro's module: its module calls it.
  """
  input written_over(by: symbol, name: symbol, arity: number)

  @doc """
  An export its Erlang source keeps out of the docs (edoc's `@private`
  or `@hidden`, `-doc false`; before `-module`, the module's every
  one): an Erlang library's `@doc false`.
  """
  input source_hidden(mod: module_name, name: symbol, arity: number)

  # ---------------------------------------------------------------------------
  # The program, its calls and its entries
  # ---------------------------------------------------------------------------

  relation program_module(mod: module_name)
  rule program_module(m), do: function_def(mod: m)

  relation in_module(func: func_id, mod: module_name)
  rule in_module(f, m), do: function_def(func: f, mod: m)

  relation application()
  rule application(), do: project_kind("application")

  @doc """
  The project was read: it has a kind. A run over beams with no project
  the review can read (`Argus.Design.Analysis`: a Gleam project, one not
  compiled) reports nothing, since what the sources name is unknown.
  """
  relation reviewed()
  rule reviewed(), do: project_kind(_)

  @doc "A call site and the function it calls."
  relation site_of(id: instr_id, caller: func_id, callee: func_id)

  rule site_of(i, c, {:mfa, m, n, a}) do
    remote_call(id: i, caller: c, mod: m, func: n, arity: a)
  end

  rule site_of(i, c, t), do: local_call(id: i, caller: c, target: t)

  @doc "A function a library or the compiler wrote, and no one wrote out: not judged."
  relation generated(func: func_id)
  rule generated(f), do: macro_written(f)

  rule generated(f) do
    macro_generated(f, by)
    by != "Kernel"
  end

  @doc """
  A lower arity Elixir writes for a default argument: its one call is a
  tail call to the same name in its module at a higher arity. A default
  computed by a call (`q \\\\ in_progress()`) makes the head one of more
  calls, which an Erlang function that does its work and then calls a
  higher arity is too: neither is read as a default.
  """
  relation default_stub(stub: func_id, full: func_id)

  rule default_stub({:mfa, m, n, a}, {:mfa, m, n, b}) do
    site_of(i, {:mfa, m, n, a}, {:mfa, m, n, b})
    tail_call(i)
    b > a
    calls_made({:mfa, m, n, a}, 1)
  end

  @doc """
  The call sites a function holds: an Erlang function of a clause per
  case (`listeners(with_tls) -> listeners(select, true, false)`) calls
  its higher arity from several, and is no default.
  """
  relation calls_made(func: func_id, n: number)

  rule calls_made(f, n) do
    site_of(caller: f)
    n = count(site_of(i, f, g))
  end

  @doc "A function taken as a value or applied: its call sites are not all there is."
  relation taken(func: func_id)
  rule taken(f), do: fun_ref(callee: f)
  rule taken(f), do: fun_handed(callee: f)
  rule taken(f), do: resolved_apply(target: f)
  rule taken({:mfa, m, n, a}), do: taken_mfa(m, n, a) and function_def(func: {:mfa, m, n, a})

  # `spawn_link(?MODULE, loop, [])`: the process runs it.
  rule taken({:mfa, m, n, a}) do
    spawn_call(mod: {:mod, m}, func: n, arity: a)
    function_def(func: {:mfa, m, n, a})
  end

  @doc "A function another module calls."
  relation called_remotely(func: func_id)

  rule called_remotely({:mfa, m, n, a}) do
    remote_call(caller: c, mod: m, func: n, arity: a)
    function_def(func: {:mfa, m, n, a})
    in_module(c, other)
    other != m
  end

  @doc "A function its own module calls, from anything but its own default stubs."
  relation called_locally(func: func_id)

  rule called_locally(f) do
    site_of(caller: c, callee: f)
    c != f
    in_module(c, m)
    in_module(f, m)
    not default_stub(c, f)
  end

  rule called_locally(full), do: default_stub(stub, full) and called_locally(stub)

  # `&boot/0` in its own module, handed on (a child spec's `{Task, &boot/0}`).
  rule called_locally(f) do
    closure_def(parent_func: c, closure_func: f)
    c != f
    in_module(c, m)
    in_module(f, m)
  end

  @doc "A function something outside the code calls: a callback, a route's action, a known entry."
  relation entry(func: func_id)

  rule entry(f) do
    function_def(func: f, mod: m, name: n, arity: a)
    implements_behaviour(m, b)
    design_callback(b, n, a)
  end

  rule entry(f), do: function_def(func: f, name: n, arity: a) and design_entry(n, a)
  rule entry({:mfa, m, n, a}), do: entry_mfa(m, n, a) and function_def(func: {:mfa, m, n, a})
  rule entry(f), do: entry_name(m, n) and function_def(func: f, mod: m, name: n)

  # `use MyAppWeb, :html` applies the module's own function of that name
  # at compile time: a module that defines `__using__` is called by name.
  rule entry(f) do
    function_def(func: f, mod: m, arity: 0, exported: 1)
    function_def(mod: m, name: "MACRO-__using__")
  end

  rule entry(f) do
    function_def(func: f, mod: m, name: n, arity: a)
    convention_entry(marker, n, a)
    function_def(mod: m, name: marker)
  end

  rule entry(f), do: overrides(f)

  # Written over a default a `use` made overridable: the macro's module
  # calls it by name (Waffle's `storage_dir/2`).
  rule entry(f) do
    function_def(func: f, mod: m, name: n, arity: a)
    in_module(g, m)
    macro_generated(g, by)
    written_over(by, n, a)
  end

  @doc """
  A function written out where a `use` would have injected one of the
  same name: the macro's author calls it (Waffle's `storage_dir/2`, a
  policy module's default actions). Seen where the macro injected the
  function in another module that does not override it.
  """
  relation overrides(func: func_id)

  rule overrides(f) do
    function_def(func: f, mod: m, name: n, arity: a)
    not generated(f)
    macro_generated(g, by)
    in_module(g, m)
    injected(by, n, a)
  end

  relation injected(by: symbol, name: symbol, arity: number)

  rule injected(by, n, a) do
    macro_generated(f, by)
    by != "Kernel"
    function_def(func: f, name: n, arity: a)
  end

  @doc "A function used as its full arity is: through a default stub, as itself."
  relation used(func: func_id)
  rule used(f), do: called_remotely(f)
  rule used(f), do: taken(f)
  rule used(f), do: entry(f)
  rule used(full), do: default_stub(stub, full) and used(stub)

  relation named_in(func: func_id, scope: symbol)

  rule named_in({:mfa, m, n, a}, scope) do
    function_def(func: {:mfa, m, n, a})
    source_ref(m, n, scope)
  end

  rule named_in({:mfa, m, n, a}, scope) do
    function_def(func: {:mfa, m, n, a})
    dynamic_ref(m, n, scope)
  end

  rule named_in(full, scope), do: default_stub(stub, full) and named_in(stub, scope)

  # A doctest is a test of the function, and the reason it is public.
  rule named_in(f, "test"), do: doctested_fun(f)

  relation doctested_fun(func: func_id)

  rule doctested_fun({:mfa, m, n, a}) do
    doctested(m, n, a)
    function_def(func: {:mfa, m, n, a})
  end

  # ---------------------------------------------------------------------------
  # Exports
  # ---------------------------------------------------------------------------

  @doc """
  An exported function this program decides the fate of: written out,
  in a module of the program, no stub, no callback or entry, and in a
  library `@doc false` (or its Erlang source's `@private`).
  """
  relation judged_export(func: func_id)

  rule judged_export(f) do
    reviewed()
    function_def(func: f, exported: 1, name: n)
    n != "module_info"
    n != "behaviour_info"
    function_kind(f, "plain")
    not generated(f)
    not default_stub(f, _)
    not used(f)
    published(f)
    in_module(f, m)
    not test_module(m)
    not generated_module(m)
  end

  @doc """
  A module whose source says it is generated (`generated_file`): what a
  generator wrote is the generator's to decide, not the project's.
  """
  relation generated_module(mod: module_name)
  rule generated_module(m), do: module_file(m, file) and generated_file(file)

  @doc "A function whose export the project may take back: any of an application's, a library's hidden ones."
  relation published(func: func_id)
  rule published(f), do: function_def(func: f) and application()

  rule published(f), do: doc_hidden(f)

  rule published({:mfa, m, n, a}) do
    source_hidden(m, n, a)
    function_def(func: {:mfa, m, n, a})
  end

  @doc """
  An exported function nothing calls, captures, applies or routes to,
  and that no source names, tests included: delete it.
  """
  relation unused_export(func: func_id)
  output unused_export

  rule unused_export(f) do
    judged_export(f)
    not called_locally(f)
    not named_in(f, _)
  end

  @doc """
  An exported function only its own module calls, and no other source
  names: make it private. `templates` is 1 where every call is from a
  template compiled into the module or code a macro wrote into it: a
  view's helper, or a function a `use` calls, private in all but name.
  """
  relation private_candidate(func: func_id, templates: number)
  output private_candidate

  rule private_candidate(f, 0) do
    only_local(f)
    called_locally_by_hand(f)
    not in_template(f)
  end

  rule private_candidate(f, 1) do
    only_local(f)
    not called_locally_by_hand(f)
  end

  rule private_candidate(f, 1), do: only_local(f) and in_template(f)

  @doc "A function a template compiled into its own module calls."
  relation in_template(func: func_id)

  rule in_template(f) do
    function_def(func: f, mod: m, name: n)
    template_call(m, n)
  end

  relation only_local(func: func_id)

  rule only_local(f) do
    judged_export(f)
    called_locally(f)
    not named_in(f, _)
  end

  @doc "A function its own module calls from code written out."
  relation called_locally_by_hand(func: func_id)

  rule called_locally_by_hand(f) do
    site_of(caller: c, callee: f)
    c != f
    in_module(c, m)
    in_module(f, m)
    not default_stub(c, f)
    not generated(c)
  end

  rule called_locally_by_hand(full), do: default_stub(stub, full) and called_locally_by_hand(stub)

  rule called_locally_by_hand(f) do
    closure_def(parent_func: c, closure_func: f)
    c != f
    in_module(c, m)
    in_module(f, m)
    not generated(c)
  end

  @doc """
  An exported function only tests name, none of the code: what it does
  the program never asks for. `local` is 1 where its own module calls it.
  """
  relation test_only_export(func: func_id, local: number)
  output test_only_export

  rule test_only_export(f, 1) do
    test_only(f)
    called_locally(f)
    not doctested_fun(f)
  end

  rule test_only_export(f, 0) do
    test_only(f)
    not called_locally(f)
  end

  relation test_only(func: func_id)

  rule test_only(f) do
    judged_export(f)
    named_in(f, "test")
    not named_in(f, "lib")
  end

  # ---------------------------------------------------------------------------
  # Constant arguments
  # ---------------------------------------------------------------------------

  @doc "A call site of a function from another function, no default stub of it."
  relation outer_site(id: instr_id, callee: func_id)

  rule outer_site(i, f) do
    site_of(i, c, f)
    c != f
    not default_stub(c, f)
  end

  @doc """
  A call of a function with default arguments through any of its
  arities: a call of `f/3` that a default stub completes is a call of
  `f/4`, with the default in the place the caller left out.
  """
  relation family_site(id: instr_id, callee: func_id)

  rule family_site(i, f), do: outer_site(i, f)
  rule family_site(i, full), do: default_stub(stub, full) and outer_site(i, stub)

  @doc "What a call gives each position of the full arity: its own argument, or the stub's default."
  relation site_arg(func: func_id, id: instr_id, pos: number, kind: term_kind, value: symbol)

  rule site_arg(func: f, id: i, pos: p, kind: k, value: v) do
    outer_site(i, f)
    arg_term(id: i, pos: p, kind: k, value: v)
  end

  rule site_arg(func: full, id: i, pos: p, kind: k, value: v) do
    default_stub(stub, full)
    outer_site(i, stub)
    arg_term(id: i, pos: p, kind: k, value: v)
  end

  rule site_arg(func: full, id: i, pos: p, kind: k, value: v) do
    default_stub(stub, full)
    outer_site(i, stub)
    function_def(func: stub, arity: a)
    site_of(j, stub, full)
    arg_term(id: j, pos: p, kind: k, value: v)
    p >= a
  end

  relation outer_sites(func: func_id, n: number)

  rule outer_sites(f, n) do
    family_site(callee: f)
    n = count(family_site(i, f))
  end

  @doc "The kinds of argument whose spelling is the whole value."
  relation spelled_kind(kind: term_kind)
  facts spelled_kind: [{"atom"}, {"int"}, {"bigint"}, {"float"}, {"binary"}]

  relation same_constant(func: func_id, pos: number, value: symbol, n: number)

  rule same_constant(func: f, pos: p, value: v, n: n) do
    site_arg(func: f, pos: p, kind: k, value: v)
    spelled_kind(k)
    n = count(site_arg(func: f, id: i, pos: p, kind: k, value: v))
  end

  @doc "A default stub something may call from outside the program."
  relation open_stub(full: func_id)

  rule open_stub(full), do: default_stub(stub, full) and taken(stub)
  rule open_stub(full), do: default_stub(stub, full) and entry(stub)

  @doc "A recursive call that hands a position something other than its own parameter there."
  relation recursion_changes(func: func_id, pos: number)

  rule recursion_changes(f, p) do
    same_constant(func: f, pos: p)
    site_of(i, f, f)
    not arg_param(i, p, p)
  end

  @doc "A function whose every caller is in the program: a private one, or an export no one else may call."
  relation closed(func: func_id)

  rule closed(f) do
    function_def(func: f, exported: 0)
    function_kind(f, "plain")
    not taken(f)
    not generated(f)
  end

  rule closed(f) do
    function_def(func: f, exported: 1)
    function_kind(f, "plain")
    published(f)
    not taken(f)
    not entry(f)
    not generated(f)
    not named_in(f, "lib")
  end

  @doc """
  A parameter every call site from another function gives the same
  constant, over two sites or more: the function could say it itself.
  A default argument's head is the compiler's, not a function of its
  own: its calls are judged as the full arity's.
  """
  relation constant_argument(func: func_id, pos: number, value: symbol, sites: number)
  output constant_argument

  rule constant_argument(func: f, pos: p, value: v, sites: n) do
    reviewed()
    outer_sites(f, n)
    n >= 2
    same_constant(func: f, pos: p, value: v, n: n)
    not recursion_changes(f, p)
    closed(f)
    not open_stub(f)
    not default_stub(stub: f)
    in_module(f, m)
    not generated_module(m)
  end

  # ---------------------------------------------------------------------------
  # Parameters nothing reads
  # ---------------------------------------------------------------------------

  @doc """
  A parameter whose value something may read: the function tests it,
  reads a key of it or uses it otherwise, or hands it to a function the
  program does not hold all the calls of (a library's, a callback, one
  taken as a value), or to one whose parameter is read.
  """
  relation param_read(func: func_id, pos: number)

  rule param_read(f, p), do: param_tested(f, p)
  rule param_read(f, p), do: option_read(func: f, pos: p)
  rule param_read(f, p), do: option_open(f, p)

  rule param_read(f, p) do
    option_handed(func: f, pos: p, callee: g)
    not closed(g)
  end

  rule param_read(f, p) do
    option_handed(func: f, pos: p, callee: g, callee_pos: q)
    param_read(g, q)
  end

  # A function that calls another's lambda directly was handed that fun
  # by every call, and the compiler called it in place of the parameter
  # (`Fun(Msg, Acc)` in `foldl(Fun, Acc, List)`): the source reads a
  # parameter the beam does not.
  rule param_read(g, q) do
    option_handed(callee: g, callee_pos: q)
    calls_lambda(g)
  end

  rule param_read(f, p), do: option_handed(func: f, pos: p) and calls_lambda(f)

  @doc "A function that calls a lambda of another function's directly: a fun the compiler inlined."
  relation calls_lambda(func: func_id)

  rule calls_lambda(f) do
    local_call(caller: f, target: g)
    closure_def(parent_func: p, closure_func: g)
    p != f
  end

  @doc "A function a function a macro or generator wrote calls: its signature is the generated code's."
  relation generated_caller(func: func_id)

  rule generated_caller(f), do: site_of(caller: c, callee: f) and generated(c)

  @doc """
  A parameter a function only hands on, to functions that only hand it
  on in turn, down to one that ignores it (`_opts`): what its callers
  give it reaches nothing. Elixir warns of a parameter a function never
  uses, not of one it only passes along. The function's every caller is
  in the program, so the parameter can go.
  """
  relation unread_parameter(func: func_id, pos: number)
  output unread_parameter

  rule unread_parameter(f, p) do
    reviewed()
    option_handed(func: f, pos: p)
    closed(f)
    not param_read(f, p)
    not generated_caller(f)
    not default_stub(stub: f)
    in_module(f, m)
    not generated_module(m)
  end

  # ---------------------------------------------------------------------------
  # Options no caller gives
  # ---------------------------------------------------------------------------

  @doc """
  A call hands its callee's parameter `pos` what its own parameter
  `param` holds: the parameter itself, or a list the code writes keys
  over it.
  """
  relation option_forward(id: instr_id, pos: number, param: number)

  rule option_forward(i, p, q), do: arg_param(i, p, q)
  rule option_forward(i, p, q), do: option_tail(i, p, q)

  @doc "A parameter holding options a function reads, or hands on to one that does."
  relation option_carrier(func: func_id, pos: number)

  rule option_carrier(g, p), do: option_read(func: g, pos: p)

  rule option_carrier(c, q) do
    option_carrier(g, p)
    site_of(i, c, g)
    option_forward(i, p, q)
  end

  @doc """
  An options parameter whose keys are not all known: a caller outside
  the program may give it, or a call gives it a list neither written in
  the code nor the caller's own options.
  """
  relation options_unknown(func: func_id, pos: number)

  rule options_unknown(g, p), do: option_carrier(g, p) and not closed(g)

  # A function nothing calls gives its options none of the keys a caller
  # might: it is no evidence that a key is never given.
  rule options_unknown(g, p), do: option_carrier(g, p) and not live_site(g)

  @doc """
  A function something calls: a caller other than its own default
  argument's head, or a head something calls.
  """
  relation live_site(func: func_id)

  rule live_site(g), do: site_of(caller: c, callee: g) and not default_stub(c, g)
  rule live_site(g), do: default_stub(stub, g) and site_of(callee: stub)

  rule options_unknown(g, p) do
    option_carrier(g, p)
    site_of(callee: g, id: i)
    not arg_param(id: i, pos: p)
    not option_listed(i, p)
  end

  rule options_unknown(g, p) do
    option_carrier(g, p)
    site_of(i, c, g)
    option_forward(i, p, q)
    options_unknown(c, q)
  end

  @doc "A key some call gives an options parameter, written there or by a caller up the line."
  relation option_passed(func: func_id, pos: number, key: symbol)

  rule option_passed(g, p, k) do
    option_carrier(g, p)
    site_of(callee: g, id: i)
    option_given(id: i, pos: p, key: k)
  end

  rule option_passed(g, p, k) do
    option_carrier(g, p)
    site_of(i, c, g)
    option_forward(i, p, q)
    option_passed(c, q, k)
  end

  @doc """
  An option a function reads that no call gives it: every call is in
  the program and writes its options out, and none writes this key, so
  the read's default is all it ever answers.
  """
  relation unpassed_option(func: func_id, pos: number, key: symbol)
  output unpassed_option

  rule unpassed_option(g, p, k) do
    reviewed()
    option_read(func: g, pos: p, key: k)
    closed(g)
    live_site(g)
    not named_in(g, "test")
    not options_unknown(g, p)
    not option_passed(g, p, k)
    not default_stub(stub: g)
    in_module(g, m)
    not generated_module(m)
  end

  # ---------------------------------------------------------------------------
  # Configuration nothing reads
  # ---------------------------------------------------------------------------

  @doc """
  The calls reading the application environment: the argument naming
  the application and the one naming the key, -1 where the call reads
  every key (`get_all_env/1`).
  """
  relation app_env_api(mod: module_name, func: symbol, arity: number, app: number, key: number)

  facts app_env_api: [
          {"Application", "get_env", 2, 0, 1},
          {"Application", "get_env", 3, 0, 1},
          {"Application", "fetch_env", 2, 0, 1},
          {"Application", "fetch_env!", 2, 0, 1},
          {"Application", "get_all_env", 1, 0, -1},
          {":application", "get_env", 2, 0, 1},
          {":application", "get_env", 3, 0, 1},
          {":application", "get_all_env", 1, 0, -1}
        ]

  @doc "A call reading the application environment, and where it names the application and key."
  relation app_env_call(id: instr_id, caller: func_id, app: number, key: number)

  rule app_env_call(id: i, caller: c, app: ap, key: kp) do
    remote_call(id: i, caller: c, mod: m, func: n, arity: a)
    app_env_api(mod: m, func: n, arity: a, app: ap, key: kp)
  end

  @doc "The application a call reads the environment of, as the code writes it."
  relation app_env_app(id: instr_id, app: symbol)

  rule app_env_app(i, a) do
    app_env_call(id: i, app: ap)
    arg_term(id: i, pos: ap, kind: "atom", value: a)
  end

  @doc """
  A function whose parameter `param` is the key its calls read of
  application `app`'s environment (`get(key) -> application:get_env(app, key)`),
  or the path whose first key is (`Config.get([:instance, :name])`).
  """
  relation app_env_key_param(func: func_id, param: number, app: symbol)

  rule app_env_key_param(w, q, a) do
    app_env_call(id: i, caller: w, key: kp)
    app_env_app(i, a)
    arg_param(i, kp, q)
  end

  rule app_env_key_param(c, q2, a) do
    app_env_key_param(w, q, a)
    site_of(j, c, w)
    arg_param(j, q, q2)
  end

  @doc "A key some call reads of an application's environment, as the code writes it."
  relation app_env_read(app: symbol, key: symbol)

  rule app_env_read(a, k) do
    app_env_call(id: i, key: kp)
    app_env_app(i, a)
    arg_term(id: i, pos: kp, kind: "atom", value: k)
  end

  rule app_env_read(a, k) do
    app_env_key_param(w, q, a)
    site_of(callee: w, id: j)
    arg_term(id: j, pos: q, kind: "atom", value: k)
  end

  rule app_env_read(a, k) do
    app_env_key_param(w, q, a)
    site_of(callee: w, id: j)
    arg_term(id: j, pos: q, kind: "list", value: path)
    term_element(term: path, index: 0, kind: "atom", value: k)
  end

  # `Logger.add_handlers(:app)` installs the handlers `config :app,
  # :logger` lists.
  rule app_env_read(a, ":logger") do
    remote_call(id: i, mod: "Logger", func: "add_handlers", arity: 1)
    arg_term(id: i, pos: 0, kind: "atom", value: a)
  end

  rule app_env_read(a, ":logger") do
    remote_call(id: i, mod: ":logger", func: "add_handlers", arity: 1)
    arg_term(id: i, pos: 0, kind: "atom", value: a)
  end

  @doc "A key Erlang's `application:get_env/1` reads of its caller's own application, whichever."
  relation app_env_read_own(key: symbol)

  rule app_env_read_own(k) do
    remote_call(id: i, mod: ":application", func: "get_env", arity: 1)
    arg_term(id: i, pos: 0, kind: "atom", value: k)
  end

  @doc "A call's key argument that a read above follows: written, a path, or a parameter."
  relation app_env_key_known(id: instr_id, pos: number)

  rule app_env_key_known(i, p), do: arg_term(id: i, pos: p, kind: "atom")
  rule app_env_key_known(i, p), do: arg_param(id: i, pos: p)

  rule app_env_key_known(i, p) do
    arg_term(id: i, pos: p, kind: "list", value: path)
    term_element(term: path, index: 0, kind: "atom")
  end

  @doc """
  An application some call reads keys of that the code computes, or
  every key of, or whose key a caller outside the program may give: any
  key of it may be read.
  """
  relation app_env_open(app: symbol)

  rule app_env_open(a) do
    app_env_call(id: i, key: kp)
    app_env_app(i, a)
    not app_env_key_known(i, kp)
  end

  rule app_env_open(a) do
    app_env_key_param(w, q, a)
    site_of(callee: w, id: j)
    not app_env_key_known(j, q)
  end

  rule app_env_open(a), do: app_env_key_param(func: w, app: a) and taken(w)
  rule app_env_open(a), do: app_env_key_param(func: w, app: a) and entry(w)

  rule app_env_open(a) do
    app_env_key_param(func: w, app: a)
    function_def(func: w, exported: 1)
    not application()
  end

  @doc "A call reading an application's environment where the code computes the application: any may be read."
  relation app_env_open_any()

  rule app_env_open_any() do
    app_env_call(id: i)
    not app_env_app(id: i)
  end

  rule app_env_open_any() do
    remote_call(id: i, mod: ":application", func: "get_env", arity: 1)
    not arg_term(id: i, pos: 0, kind: "atom")
  end

  @doc """
  Keys of an application's environment a tool reads by its own name:
  Ecto's tasks read `ecto_repos`, Phoenix's generators `generators` and
  `namespace`, Ash `ash_domains`.
  """
  relation app_env_tool_key(key: symbol)

  facts app_env_tool_key: [
          {":ecto_repos"},
          {":generators"},
          {":namespace"},
          {":ash_domains"},
          {":ash_apis"}
        ]

  @doc """
  A key a configuration file sets for one of the project's own
  applications that no code reads: no call names it, no compile-time
  read does (`compile_env`), and no read of the application takes a key
  it computes. A key that names a module of the program is the module's
  own configuration, which a library reads by its `otp_app` (a Repo, an
  Endpoint, a Mailer): not judged.
  """
  relation unread_config(app: symbol, key: symbol, file: symbol, line: number)
  output unread_config

  rule unread_config(app: a, key: k, file: f, line: l) do
    reviewed()
    config_set(app: a, key: k, file: f, line: l)
    project_app(a)
    not app_env_read(a, k)
    not app_env_read_own(k)
    not compile_env_read(a, k)
    not app_env_open(a)
    not app_env_open_any()
    not program_module(k)
    not app_env_tool_key(k)
  end

  # ---------------------------------------------------------------------------
  # Servers without state
  # ---------------------------------------------------------------------------

  @doc """
  A GenServer that holds nothing a process is for: no callback but
  `init/1` changes its state, it owns no table, timer, monitor, link,
  port or trapped exit, and it writes no `handle_info`,
  `handle_continue` or `terminate`. What it does could be a module's
  functions (`handlers` is `call`), a `Task` (`cast`, where it takes
  casts), or, where all it does is its `init/1` (`init`), a function
  the application calls as it starts: unless the one process is the
  point, a serialisation of its callers, it is a bottleneck with a
  name.
  """
  relation stateless_server(mod: module_name, handlers: symbol)
  output stateless_server

  rule stateless_server(m, "call") do
    plain_server(m)
    hand_written(m, "handle_call")
    not hand_written(m, "handle_cast")
  end

  rule stateless_server(m, "cast") do
    plain_server(m)
    hand_written(m, "handle_cast")
  end

  rule stateless_server(m, "init") do
    plain_server(m)
    not hand_written(m, "handle_call")
    not hand_written(m, "handle_cast")
  end

  relation plain_server(mod: module_name)

  # A server whose `init/1` a `use` wrote is the macro's design, not the
  # project's.
  rule plain_server(m) do
    reviewed()
    implements_behaviour(m, "GenServer")
    program_module(m)
    hand_written(m, "init")
    not changes_state(m)
    not owns_resource(m)
    not hand_written(m, "handle_info")
    not hand_written(m, "handle_continue")
    not hand_written(m, "terminate")
  end

  rule plain_server(m) do
    reviewed()
    implements_behaviour(m, ":gen_server")
    program_module(m)
    hand_written(m, "init")
    not changes_state(m)
    not owns_resource(m)
    not hand_written(m, "handle_info")
    not hand_written(m, "handle_continue")
    not hand_written(m, "terminate")
  end

  @doc "A module's function of the name written out, not injected by `use`."
  relation hand_written(mod: module_name, name: symbol)

  rule hand_written(m, n) do
    function_def(func: f, mod: m, name: n)
    not generated(f)
  end

  @doc "A function of the module other than `init/1` returns a state of its own making."
  relation changes_state(mod: module_name)

  rule changes_state(m) do
    returned_update(func: f)
    function_def(func: f, mod: m, name: n)
    n != "init"
  end

  @doc "Calls that give a process something to own."
  relation owning_call(mod: module_name, func: symbol)

  facts owning_call: [
          {":erlang", "monitor"},
          {":erlang", "link"},
          {":erlang", "spawn_link"},
          {":erlang", "open_port"},
          {":erlang", "process_flag"},
          {":erlang", "send_after"},
          {":erlang", "start_timer"},
          {":ets", "new"},
          {":timer", "send_interval"},
          {":timer", "send_after"},
          {":timer", "apply_interval"},
          {"Process", "monitor"},
          {"Process", "link"},
          {"Process", "flag"},
          {"Process", "put"},
          {":erlang", "put"},
          {"Process", "send_after"},
          {"Port", "open"},
          {"Registry", "register"},
          {"Phoenix.PubSub", "subscribe"}
        ]

  relation owns_resource(mod: module_name)

  rule owns_resource(m) do
    in_module(f, m)
    remote_call(caller: f, mod: x, func: n)
    owning_call(x, n)
  end

  rule owns_resource(m) do
    in_module(f, m)
    bif_call(caller: f, mod: x, func: n)
    owning_call(x, n)
  end

  rule owns_resource(m), do: in_module(f, m) and ets_new(func: f)
  rule owns_resource(m), do: in_module(f, m) and timer_arm(func: f)
  rule owns_resource(m), do: in_module(f, m) and start_timer_arm(func: f)

  # ---------------------------------------------------------------------------
  # Docs
  # ---------------------------------------------------------------------------

  @doc "A function a module's docs name that nothing defines, with the arities of the name that exist."
  relation stale_doc_ref(where: symbol, names: symbol, exists: symbol)
  output stale_doc_ref

  rule stale_doc_ref(m, r, e), do: stale_doc(m, r, e)
end
