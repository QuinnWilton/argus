defmodule Argus.Test.Fixtures.Kinds.ListedExport do
  @moduledoc """
  An atom made of a caller's text, in a private function two exports
  lead to. Where one export is the other with an argument defaulted,
  it adds nothing a reader of the finding needs and the fuller arity
  is listed alone. Where the two have names of their own, both are.
  """

  defmodule DefaultedArgument do
    @moduledoc "`intern/1` is `intern/2` with the prefix defaulted: `intern/2` is listed."
    def intern(name, prefix \\ "user_"), do: make(prefix <> name)

    defp make(text), do: String.to_atom(text)
  end

  defmodule TwoNames do
    @moduledoc "`intern/1` calls `intern_as/2`, an export of another name: both are listed."
    def intern(name), do: intern_as(name, "user_")
    def intern_as(name, prefix), do: make(prefix <> name)

    defp make(text), do: String.to_atom(text)
  end
end
