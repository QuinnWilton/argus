defmodule Herbrand.Test.Surface do
  @moduledoc """
  argus's rules as rule files and as rule modules, for the tests that
  hold the two to each other: every `.dl` file printed as an Elixir
  module (`Herbrand.Dl.Printer`), once for the whole run, beside the
  modules argus commits under `Argus.Rules`.
  """

  alias Herbrand.Dl.Printer
  alias Herbrand.IR

  @root Path.expand("../../priv/dl", __DIR__)
  @prefix Argus.Rules
  @stages ~w[stage0 points_to points_to_selective points_to_field_insensitive values values_unknown]

  @doc "The directory of the rule files."
  @spec root() :: Path.t()
  def root, do: @root

  @doc "The programs' entry files: each one's path under the root, and its path."
  @spec programs() :: [{String.t(), Path.t()}]
  def programs do
    analyses = Path.wildcard(Path.join(@root, "analyses/*.dl"))
    stages = Enum.map(@stages, &Path.join(@root, &1 <> ".dl"))
    for path <- analyses ++ stages, do: {Path.relative_to(path, @root), path}
  end

  @doc "The module a rule file is printed as."
  @spec entry_module(String.t()) :: module()
  def entry_module(relative), do: Printer.module_name(@prefix, relative)

  @doc """
  Every rule file printed as a rule module, once for the whole run: the
  first caller prints, and the others wait for it and take what it made.
  """
  @spec printed() :: [Herbrand.Dl.Printed.t()]
  def printed do
    key = {__MODULE__, :printed}

    :global.trans({key, self()}, fn ->
      with nil <- :persistent_term.get(key, nil) do
        printed =
          Printer.print_tree(@root, prefix: @prefix, programs: Enum.map(programs(), &elem(&1, 0)))

        :persistent_term.put(key, printed)
        printed
      end
    end)
  end

  @doc """
  The program without the components nothing instantiates: one an
  instance is made of stays, and what those inherit and instantiate in
  turn. FlowLog reads the rest and makes nothing of it; the linker leaves
  it out.
  """
  @spec without_unused_components(IR.Program.t()) :: IR.Program.t()
  def without_unused_components(%IR.Program{statements: statements} = program) do
    components =
      for %IR.Component{} = component <- statements, into: %{}, do: {component.name, component}

    used = used(for(%IR.Init{component: name} <- statements, do: name), components, [])

    kept =
      Enum.reject(statements, fn
        %IR.Component{name: name} -> name not in used
        _other -> false
      end)

    %{program | statements: kept}
  end

  defp used([], _components, used), do: used

  defp used([name | rest], components, used) do
    if name in used do
      used(rest, components, used)
    else
      %IR.Component{parent: parent, body: body} = Map.fetch!(components, name)
      inner = for %IR.Init{component: inner} <- body, do: inner
      used(List.wrap(parent) ++ inner ++ rest, components, [name | used])
    end
  end
end
