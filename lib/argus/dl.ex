defmodule Argus.Dl do
  @moduledoc """
  Where argus's Datalog rules are on disk: `root/0` is the directory
  every program, stage and include is read from.

  The rules are written as Elixir modules (`Argus.Rules`), and FlowLog
  reads its programs and their `.include`s from files. So the tree of
  `.dl` files the modules are written as travels inside the code
  (`Argus.Dl.Embedded`), in a Mix build and an escript alike, and is
  unpacked, once per tree of rules, under the blob store
  (`Argus.Dirs.dl/0`): `<store>/dl/<digest of the tree>/`. The unpacking
  is atomic (a directory of its own, renamed into place), so runs racing
  to unpack the same tree agree, and a tree once unpacked is never
  written again: another version of the rules is another directory.

  The files there are a build's output. A rule is edited in its module
  under `lib/argus/rules/`, and the next compile ships another tree.
  """

  alias Argus.Dl.Embedded

  @doc """
  The directory of argus's Datalog rules: the one the `:dl_root`
  application variable names (a copy of the tree a test edits a rule
  in, in a VM of its own), else the shipped rules (`shipped/0`).
  """
  @spec root() :: Path.t()
  def root do
    case Application.get_env(:argus_beam, :dl_root) do
      nil -> shipped()
      root -> root
    end
  end

  @doc """
  The rules argus ships: the tree the code carries, unpacked. Memoized
  for the VM by the tree's digest, so code loaded again with other rules
  (a recompile inside a running VM) is another tree.
  """
  @spec shipped() :: Path.t()
  def shipped do
    digest = Embedded.digest()

    case :persistent_term.get({__MODULE__, :shipped}, nil) do
      {^digest, root} ->
        root

      _none_or_another_tree ->
        root = Embedded.unpack!(Argus.Dirs.dl())
        :persistent_term.put({__MODULE__, :shipped}, {digest, root})
        root
    end
  end

  @doc "A file under the rules' directory: `path` relative to `root/0`."
  @spec path(Path.t()) :: Path.t()
  def path(relative), do: Path.join(root(), relative)
end
