defmodule Herbrand.Test.Surface do
  @moduledoc """
  argus's rules three ways, for the tests that hold them to one another:
  the rule modules argus commits (`Argus.Rules`), the tree of FlowLog
  files they are written as, one file for each module
  (`Herbrand.FlowLog.Emit.files/2`), and that tree printed back as rule
  modules (`Herbrand.Dl.Printer`) under a namespace of their own and
  compiled into this VM, once for the whole run.

  argus ships no such tree: a program it ships is one file that includes
  nothing (`Argus.Rules.tree/0`). So the tree of the modules' files is
  written here, into a temporary root, from the programs as the shipped
  tree lowers them.

  Nothing written or printed is kept: the files and those modules'
  sources live in temporary directories until the suite ends.
  """

  import ExUnit.Assertions

  alias Herbrand.Dl.Printer
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass

  @prefix Herbrand.Test.Printed

  @doc """
  The rules as the tree of their modules' files: `{path, text}` for
  every rule module at the path its name gives (`Argus.Rules.path/1`),
  and for each further way a module of shared relations links, each
  `include` an `.include` of the included module's file. The programs
  are lowered as the tree argus ships is (`Argus.Rules.tree/0`).
  """
  @spec tree() :: [{Path.t(), String.t()}]
  def tree do
    Argus.Rules.entries()
    |> Enum.map(&Link.trace!/1)
    |> Enum.map(&lower/1)
    |> Emit.files(path: &Argus.Rules.path/1, header: &header/1)
  end

  @doc """
  A linked program lowered for FlowLog as the tree argus ships lowers
  it (`Argus.Rules.tree/0`): whatever is held to a file of the tree, or
  to one argus ships, is lowered here.
  """
  @spec lower(Link.Linked.t()) :: Link.Linked.t()
  def lower(linked),
    do:
      linked
      |> Herbrand.TestCheck.check!()
      |> Pass.lower(:flowlog)
      |> Herbrand.Lowered.linked(linked)

  defp header(module) do
    "Written from #{inspect(module)} (#{module.__herbrand__(:file)}). Do not edit:\n" <>
      "edit the module."
  end

  @doc """
  The directory `tree/0` is written under. The first caller writes it;
  the others wait for it and take the one it made.
  """
  @spec root() :: Path.t()
  def root, do: once(:root, &write_tree/0)

  defp write_tree do
    name = "herbrand-surface-dl-#{System.unique_integer([:positive])}"
    root = Path.expand(Path.join(System.tmp_dir!(), name))
    ExUnit.after_suite(fn _result -> File.rm_rf!(root) end)

    for {relative, text} <- tree() do
      file = Path.join(root, relative)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, text)
    end

    root
  end

  # A value made once for the whole run, by whichever caller is first.
  defp once(name, make) do
    key = {__MODULE__, name}

    :global.trans({key, self()}, fn ->
      with nil <- :persistent_term.get(key, nil) do
        made = make.()
        :persistent_term.put(key, made)
        made
      end
    end)
  end

  @doc "The programs' entry files: each one's path under the root, and its path."
  @spec programs() :: [{String.t(), Path.t()}]
  def programs do
    for entry <- Argus.Rules.entries(),
        relative = Argus.Rules.path(entry),
        do: {relative, Path.join(root(), relative)}
  end

  @doc "The committed rule module a rule file is written from."
  @spec entry_module(String.t()) :: module()
  def entry_module(relative), do: Argus.Rules.module(relative)

  @doc "The module a rule file is printed back as."
  @spec printed_module(String.t()) :: module()
  def printed_module(relative), do: Printer.module_name(@prefix, relative)

  @doc """
  The printed units and what compiling each said: per module, the
  modules it defined, which of its includes existed as it compiled, and
  the compiler's diagnostics. The first caller prints and compiles; the
  others wait for it and take what it made.
  """
  @spec compiled() :: %{printed: [map()], compiled: [map()]}
  def compiled, do: once(:compiled, &compile_all/0)

  defp compile_all do
    dir = Path.join(System.tmp_dir!(), "herbrand-surface-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    ExUnit.after_suite(fn _result -> File.rm_rf!(dir) end)

    root = root()

    printed =
      Printer.print_tree(root, prefix: @prefix, programs: Enum.map(programs(), &elem(&1, 0)))

    files =
      for unit <- printed, into: %{} do
        path = Path.join(dir, Path.rootname(Path.relative_to(unit.file, root)) <> ".ex")
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, unit.source)
        {unit.module, path}
      end

    %{printed: printed, compiled: compile(printed, files)}
  end

  # Each module compiled alone, an includer before what it includes: a
  # module that needed one it names would find it missing.
  defp compile(printed, files) do
    includes =
      for unit <- printed, into: %{} do
        {unit.module, for(%IR.Include{unit: included} <- unit.unit.statements, do: included)}
      end

    for module <- includers_first(includes) do
      present = Enum.filter(Map.fetch!(includes, module), &Code.ensure_loaded?/1)

      {compiled, diagnostics} =
        Code.with_diagnostics(fn -> Code.compile_file(Map.fetch!(files, module)) end)

      %{
        module: module,
        defined: Enum.map(compiled, &elem(&1, 0)),
        present: present,
        diagnostics: diagnostics
      }
    end
  end

  defp includers_first(includes) when includes == %{}, do: []

  defp includers_first(includes) do
    included = includes |> Map.values() |> Enum.concat() |> MapSet.new()
    free = includes |> Map.keys() |> Enum.reject(&MapSet.member?(included, &1)) |> Enum.sort()
    assert free != [], "the files include one another in a circle"
    free ++ includers_first(Map.drop(includes, free))
  end

  @doc """
  The program without what only a rule module says: a relation declared
  for programs outside the project (`library: true`), for the program
  that derives it and its readers (`shared: true`) or for its own
  module alone (`private: true`), a rule that means to derive an
  input (`derives_input: true`), and an equality that was written as an
  atom's argument (`Herbrand.IR.Compare`'s `argument`). FlowLog's text
  has no word for any of them, so a file never parses to one.
  """
  @spec unmarked(IR.Program.t()) :: IR.Program.t()
  def unmarked(%IR.Program{statements: statements} = program),
    do: %{program | statements: Enum.map(statements, &unmarked_statement/1)}

  defp unmarked_statement(%IR.Relation{} = relation),
    do: %{relation | library: false, shared: false, private: false}

  defp unmarked_statement(%IR.Rule{body: body} = rule),
    do: %{rule | derives_input: false, body: Enum.map(body, &unmarked_literal/1)}

  defp unmarked_statement(%IR.Component{body: body} = component),
    do: %{component | body: Enum.map(body, &unmarked_statement/1)}

  defp unmarked_statement(other), do: other

  # An equality an argument was written out as stands in a rule's body,
  # in an alternative, or in the body of an aggregate a literal holds.
  defp unmarked_literal(%IR.Compare{left: left, right: right} = compare),
    do: %{compare | argument: nil, left: unmarked_value(left), right: unmarked_value(right)}

  defp unmarked_literal(%IR.Or{alternatives: alternatives} = disjunction) do
    %{
      disjunction
      | alternatives:
          Enum.map(alternatives, fn literals -> Enum.map(literals, &unmarked_literal/1) end)
    }
  end

  defp unmarked_literal(%IR.Not{literal: literal} = negation),
    do: %{negation | literal: unmarked_literal(literal)}

  defp unmarked_literal(other), do: other

  defp unmarked_value(%IR.Aggregate{body: body} = aggregate),
    do: %{aggregate | body: Enum.map(body, &unmarked_literal/1)}

  defp unmarked_value(value), do: IR.map_parts(value, &unmarked_value/1)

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
