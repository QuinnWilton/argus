defmodule Argus.Rules.Clientlib.Functions do
  @moduledoc """
  A function's ID as text, for the columns that hold text.

  A function is the value `mfa(mod, name, arity)` (`func_id`), and a rule that wants
  its module, its name or its arity matches the term. A few columns hold a function
  beside something that is none (a parameter's position, `"dynamic"`, a module), or
  inside a longer text (`"outside " <> callee`), and spell it as the host does:
  `Mod:name/arity` (`Argus.InstrId.func_id/3`). `func_text` is that spelling,
  and `module_text` the same for a `module`.
  """

  use Herbrand.Rules, library: true

  @doc """
  The text a function is spelled as where a column holds text. Inline: a rule that
  holds the function reads its text, and a rule that holds both compares them.
  A rule that holds only the text reads `function_of_text`, which stage 0
  publishes (`Argus.Rules.Staged.Stage0`).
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
    m = {:dynamic_module}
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
    m = {:dynamic_module}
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
    runs = {:runs_module, name}
    server = {:mod, name}
  end

  rule runs_server(runs, server) do
    runs = {:runs_dynamic}
    server = {:dynamic_module}
  end

  @doc """
  The text what a process runs is spelled as where a column holds text: the
  function's ID, the module's name, or `dynamic` (`Argus.Values`, "A module").
  """
  relation runs_text(runs: runs, text: symbol), inline: true

  rule runs_text(runs, text) do
    runs = {:runs_function, func}
    func_text(func, text)
  end

  rule runs_text(runs, text), do: runs = {:runs_module, text}

  rule runs_text(runs, text) do
    runs = {:runs_dynamic}
    text = "dynamic"
  end

  @doc """
  What a started process runs is a function the program defines:
  `not runs_defined(runs)` holds of a start that names none, of a module, and
  of a function the program only calls.
  """
  relation runs_defined(runs: runs)

  rule runs_defined({:runs_function, f}), do: function_def(func: f)
end
