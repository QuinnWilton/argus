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
  The text of a function the program defines, for a rule that holds only a text
  and asks whether it spells one: `not function_text_defined(text)` holds of
  `"dynamic"` and of a function the program only calls.
  """
  relation function_text_defined(text: symbol)

  rule function_text_defined(text) do
    function_def(func: f)
    func_text(f, text)
  end
end
