defmodule Argus.Rules.Clientlib.Functions do
  @moduledoc """
  What a rule asks of a function, a module or an atom by itself: a
  function's ID as text for the columns that hold text, the instruction
  where one function calls another, a function a compiler lifted out of
  another, and a text that spells an Erlang atom.

  A function is the value `mfa(mod, name, arity)` (`func_id`), and a rule that wants
  its module, its name or its arity matches the term. A few columns hold a function
  beside something that is none (a parameter's position, `"dynamic"`, a module), and
  spell it as the host does: `Mod:name/arity` (`Argus.InstrId.func_id/3`).
  `func_text` is that spelling, and `module_text` the same for a `module`.
  """

  use Herbrand.Rules, library: true

  # `call_instr` reads the call sites stage 0 publishes.
  include Argus.Rules.Staged.Stage0

  @doc """
  The text a function is spelled as where a column holds text. Inline: a rule that
  holds the function reads its text, and a rule that holds both compares them.
  """
  relation func_text(func: func_id, text: symbol), inline: true

  rule func_text(f, text) do
    f = {:mfa, m, n, a}
    text = m <> ":" <> n <> "/" <> to_string(a)
  end

  @doc """
  The text a module is spelled as where a column holds text: the module's name,
  `via:` and the registry for a process named through one, `dynamic` for none
  the bytecode names (`Argus.Values`, "A module"). Inline, as `func_text` is:
  for the output columns that show a peer beside words that are none.
  """
  relation module_text(mod: module, text: symbol), inline: true

  rule module_text(m, text), do: m = {:mod, text}

  rule module_text(m, text) do
    m = {:via_registry, registry}
    text = "via:" <> registry
  end

  rule module_text(m, text) do
    m = {:dynamic}
    text = "dynamic"
  end

  @doc """
  The module's name a text spells, where a column of text holds one beside
  the word for none: any text but `dynamic`. A `module_name` is sealed
  (`Argus.Schema.sealed/0`), and this is the one relation that reads text as
  one, so no rule makes a module that is spelled `dynamic`: a fact's column
  that holds only names is a `module_name` already, and any other text comes
  through here.
  """
  relation module_named(text: symbol, name: module_name), inline: true

  rule module_named(text, name) do
    text != "dynamic"
    name = as(text, module_name)
  end

  @doc """
  The module a text spells, where a column of text holds one: `dynamic` is
  none, and any other text a module's name. A rule takes no text apart, so a
  text that spells a registry (`via:Registry`) is a name here, and
  `resolved_target` holds it to be none by its spelling.
  """
  relation spelled_module(text: symbol, mod: module), inline: true

  rule spelled_module(text, m) do
    text = "dynamic"
    m = {:dynamic}
  end

  rule spelled_module(text, m) do
    module_named(text, name)
    m = {:mod, name}
  end

  @doc """
  The module a started server runs, as a call's target names one: the callback
  module the start names, or none where it names none. A start that runs a
  function (a spawn) has no row.
  """
  relation runs_server(runs: runs, server: module), inline: true

  rule runs_server(runs, server) do
    runs = {:module, name}
    server = {:mod, name}
  end

  rule runs_server(runs, server) do
    runs = {:dynamic}
    server = {:dynamic}
  end

  @doc """
  The text what a process runs is spelled as where a column holds text: the
  function's ID, the module's name, or `dynamic` (`Argus.Values`, "A module").
  """
  relation runs_text(runs: runs, text: symbol), inline: true

  rule runs_text(runs, text) do
    runs = {:function, func}
    func_text(func, text)
  end

  rule runs_text(runs, text), do: runs = {:module, text}

  rule runs_text(runs, text) do
    runs = {:dynamic}
    text = "dynamic"
  end

  @doc """
  What a started process runs is a function the program defines:
  `not runs_defined(runs)` holds of a start that names none, of a module, and
  of a function the program only calls.
  """
  relation runs_defined(runs: runs)

  rule runs_defined({:function, f}), do: function_def(func: f)

  @doc """
  The staged instruction where func calls project function callee. Use it to anchor
  function-level findings without reading remote_call.
  """
  relation call_instr(func: func_id, callee: func_id, id: instr_id)

  rule call_instr(f, g, id) do
    call_site(id: id, caller: f, callee_mod: mod, callee_func: name, arity: arity)
    g = {:mfa, mod, name, arity}
    function_def(func: g)
  end

  @doc """
  A text that spells an Erlang atom as `inspect/1` does, with a colon: no
  module of Elixir's, no `nil` or boolean, and no word argus writes in an
  atom's place (`dynamic`). Inline, and the one place the spelling is read.
  """
  relation erlang_atom(text: symbol), inline: true

  rule erlang_atom(text), do: matches?(text, ":.*")

  @doc """
  A text that spells a tuple as `inspect/1` does: a literal's spelling where the
  column holds any literal's and says no kind. Inline, and the one place the
  spelling is read.
  """
  relation spells_tuple(text: symbol), inline: true

  rule spells_tuple(text), do: matches?(text, "[{].*")

  @doc """
  A function a compiler lifted out of the function it is written in, and so
  one that may run many times for one run of that function: an anonymous
  function, a comprehension, or another the compiler named with a leading `-`
  (a named fun of Erlang's, an inlined `lists` loop, an `after` block).
  """
  relation lifted_function(func: func_id), inline: true

  rule lifted_function(f), do: function_kind(func: f, kind: "closure")
  rule lifted_function(f), do: function_kind(func: f, kind: "comprehension")
  rule lifted_function(f), do: function_kind(func: f, kind: "lifted")
end
