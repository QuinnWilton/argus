defmodule Argus.Rules.Clientlib.Closures do
  @moduledoc """
  Closure ownership through nested construction. `enclosing_function` follows the full
  owner chain and includes each function as its own owner. Used to associate nested
  task or exception work with its enclosing function. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  relation enclosing_function(func: func_id, owner: func_id)

  rule enclosing_function(f, f), do: function_def(func: f)
  rule enclosing_function(f, owner), do: closure_def(owner, f)

  rule enclosing_function(f, owner) do
    closure_def(mid, f)
    enclosing_function(mid, owner)
    mid != owner
  end

  @doc """
  The one closure a function builds: with exactly one there is nothing
  to confuse it with.
  """
  relation sole_closure(func: func_id, closure: func_id)

  rule sole_closure(func, closure) do
    closure_def(func, closure)
    count(closure_def(func, c)) == 1
  end

  @doc """
  Use the closure passed at the call site. If none is identified and the function
  builds exactly one closure, use it as a fallback for untracked term/variable
  forwarding.
  """
  relation handed_closure(site: symbol, func: func_id, closure: func_id), library: true

  rule handed_closure(site, f, c) do
    fun_handed(id: site, caller: f, callee: c)
    closure_def(f, c)
  end

  rule handed_closure(site, f, c) do
    call_site(id: site, caller: f)
    not fun_handed(id: site, caller: f)
    sole_closure(f, c)
  end
end
