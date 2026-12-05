defmodule Argus.RuleTree do
  @moduledoc false

  # Where argus's Datalog rules are on disk: `root/0` is the directory
  # every program and stage of argus's own is read from.
  #
  # The rules are written as Elixir modules (`Argus.Rules`), and FlowLog
  # reads a program from a file. Each of argus's programs is written as
  # one file that holds it whole and includes no other
  # (`Argus.Rules.tree/0`). So the tree of
  # `.dl` files the modules are written as travels inside the code
  # (`Argus.RuleTree.Embedded`), in a Mix build and an escript alike, and is
  # unpacked, once per tree of rules, beside the engine toolchain
  # (`unpacked/0`): `<toolchain root>/dl/<digest of the tree>/`. The
  # unpacking is atomic (a directory of its own, renamed into place), so
  # runs racing to unpack the same tree agree, and a tree once unpacked is
  # never written again: another version of the rules is another
  # directory.
  #
  # The tree is a product of argus's build, as the toolchain is, and no
  # run's: it is the same for every project and every store, so it is
  # kept with the toolchain (`ARGUS_FLOWLOG_DIR`) and not in a blob store.
  # A run that names its store (`store:`, `ARGUS_CACHE_DIR`) then reads
  # and writes no other store. A rule module of a caller's own is another
  # matter: its program is written under the store of the run that solves
  # it (`Argus.Analysis.Catalog.written/3`).
  #
  # The files there are a build's output. A rule is edited in its module
  # under `lib/argus/rules/`, and the next compile ships another tree.

  alias Argus.FlowLog.Toolchain
  alias Argus.RuleTree.Embedded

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
        root = Embedded.unpack!(unpacked())
        :persistent_term.put({__MODULE__, :shipped}, {digest, root})
        root
    end
  end

  @doc """
  Where the shipped rules are unpacked, one directory per tree: `dl/`
  under the toolchain's cache root (`Argus.FlowLog.Toolchain.root/0`),
  made and judged as that root is. argus solves the programs it finds
  there, so a root another user could have written is refused
  (`Argus.FlowLog.Toolchain.TrustError`). Where the root cannot be made
  at all (a home a build sandbox cannot write), a directory of the
  user's own under the system's temporary directory, held to the same.
  """
  @spec unpacked() :: Path.t()
  def unpacked do
    case Toolchain.owned_dir("dl") do
      {:ok, dir} ->
        dir

      {:error, {:untrusted_root, path, detail}} ->
        raise Toolchain.TrustError, path: path, detail: detail

      {:error, {:unwritable_root, _path, _detail}} ->
        dir = Path.join([System.tmp_dir!(), "argus-#{Argus.Store.uid()}", "dl"])
        File.mkdir_p!(dir)

        for made <- [Path.dirname(dir), dir] do
          _ = File.chmod(made, 0o700)

          with {:error, detail} <- Toolchain.check_trust(made),
               do: raise(Toolchain.TrustError, path: made, detail: detail)
        end

        dir
    end
  end

  @doc """
  The file of the tree a rule module's program is written as, relative
  to `root/0`: the parts of the module's name under `Argus.Rules`, in
  snake case (`Argus.Rules.path/1`, which is this).

  The naming lives here, with the tree, and names nothing of the rule
  modules' own code: the query graph finds a built-in analysis's file
  from the module the analysis names (`c:Argus.Analysis.rules/0`)
  without reaching the rules, or Herbrand, in the code it is versioned
  by.

      iex> Argus.RuleTree.program(Argus.Rules.Analyses.StateMachine)
      "analyses/state_machine.dl"
  """
  @spec program(module()) :: Path.t()
  def program(module) when is_atom(module) do
    ["Argus", "Rules" | parts] = Module.split(module)
    Path.join(Enum.map(parts, &Macro.underscore/1)) <> ".dl"
  end

  @doc "A file under the rules' directory: `path` relative to `root/0`."
  @spec path(Path.t()) :: Path.t()
  def path(relative), do: Path.join(root(), relative)
end
