defmodule Argus.Graph.Programs do
  @moduledoc false

  # The Datalog programs the graph solves, as a solve reads them.
  #
  # A program is the call graph's (`:stage0`), the arguments stage's
  # (`:arguments`), the points-to stage's
  # (`:points_to`; `:points_to_selective`, which it runs in place of the
  # full one when that outgrows its budget; and
  # `:points_to_field_insensitive`, in place of the selective one), the
  # values stage's (`:values`, and `:values_unknown` in its place past
  # its budget), a built-in analysis's (its name), or a program of a
  # caller's own (`{:dl, path}`).
  #
  #   * `program_files(program)` — the program's files, each by the name
  #     it is included by, its path under its tree and its content's
  #     digest (`Argus.FlowLog.Text.program_files/1`): reads the tree's
  #     `dl_tree` input (`tree/1`), so any edit under it walks every
  #     program's includes again, and only a program that includes the
  #     edited file comes out different.
  #   * `program_io(program)` — what the program reads and writes, as
  #     FlowLog resolves them (`Argus.FlowLog.manifest/2`), kept in the
  #     blob store's action cache by the program's files and the
  #     toolchain's sources: a warm run asks no tool, and needs no Rust.
  #   * `program_digest(program)` — the program as a solve of it loads it
  #     (`Argus.FlowLog.program_digest/2`: of a generated file of
  #     declarations, only the relations it loads, and the toolchain's
  #     sources, which pin FlowLog): what every solve of it is keyed on,
  #     and what its engine is built for.
  #
  # Each is `{:ok, value}` or `{:error, reason}`: a program whose file is
  # missing, or that the solver rejects, fails every solve that reads it
  # with the reason.

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.Analysis.Catalog
  alias Argus.FlowLog.Text
  alias Argus.FlowLog.Values
  alias Roux.Runtime

  @typedoc "A program the graph solves."
  @type program ::
          :stage0
          | :arguments
          | :points_to
          | :points_to_selective
          | :points_to_field_insensitive
          | :values
          | :values_unknown
          | atom()
          | {:dl, Path.t()}

  # The stages' programs by name, each with its file under the rules'
  # root (`Argus.Staged.programs/0`).
  @stage_programs Map.new(Argus.Staged.programs())

  @doc "The file a program's solve runs, or an error for an unknown analysis."
  @spec rules_path(program()) :: {:ok, Path.t()} | {:error, term()}
  def rules_path({:dl, path}), do: {:ok, Path.expand(path)}

  def rules_path(program) when is_map_key(@stage_programs, program),
    do: {:ok, Argus.RuleTree.path(Map.fetch!(@stage_programs, program))}

  def rules_path(analysis) when is_atom(analysis), do: Catalog.rules_path(analysis)

  @typedoc """
  What a program is read from, as the `dl_tree` input is keyed: the
  directory of argus's own programs, or a caller's program file.
  """
  @type tree :: Path.t() | {:program, Path.t()}

  @doc """
  What a program is read from (`t:tree/0`): argus's shipped tree
  (`Argus.RuleTree.root/0`) for its own, and for a program of a caller's own,
  that program — its file and every file it includes, never the
  directory it sits in, which may be anywhere (a home directory, the
  system's temporary one).
  """
  @spec tree(program()) :: tree()
  def tree({:dl, path}), do: {:program, Path.expand(path)}
  def tree(_builtin), do: Argus.RuleTree.path("") |> Path.expand()

  @doc """
  The `dl_tree` input for a tree: each Datalog file under argus's
  directory, or each file a caller's program includes (itself among
  them), by its path relative to the directory and its content's
  digest. A caller's file that cannot be read is named with the reason.
  """
  @spec tree_digests(tree()) :: %{String.t() => String.t() | {:unreadable, term()}}
  def tree_digests({:program, path}) do
    Map.new(Text.program_files(path), fn {_spelled, file} ->
      case File.read(file) do
        {:ok, bytes} -> {file, sha(bytes)}
        {:error, reason} -> {file, {:unreadable, reason}}
      end
    end)
  rescue
    error in File.Error -> %{error.path => {:unreadable, error.reason}}
  end

  def tree_digests(root) do
    root = Path.expand(root)

    # Each file's digest kept in the VM while its stamp holds: a session
    # per API call reads argus's hundred programs' stamps, not their text.
    for file <- Argus.RawFile.files(root, ".dl"), into: %{} do
      digest = Roux.Stamp.memo({__MODULE__, :sha, file}, [file], fn -> sha(File.read!(file)) end)
      {Path.relative_to(file, root), digest}
    end
  end

  # A program's includes, walked once for each content of its tree
  # (every file's digest, the `dl_tree` input), and kept in the VM and
  # the store: an edit anywhere in the tree walks it again. Without the
  # input, walked every time.
  defp walk(_db, path, nil), do: Text.program_files(path)

  defp walk(db, path, digests) do
    key = {__MODULE__, :walk, path, sha(:erlang.term_to_binary(digests, [:deterministic]))}
    Roux.Stamp.memo(key, [], fn -> Text.program_files(path) end, store: db.blob)
  end

  # A file's digest as the tree's input holds it, or read.
  defp digest(tree, root, digests, file) do
    key = if match?({:program, _}, tree), do: file, else: Path.relative_to(file, root)

    case digests && Map.get(digests, key) do
      digest when is_binary(digest) -> digest
      _ -> file |> File.read!() |> sha()
    end
  end

  # The directory a program's files are named relative to.
  defp dir({:program, path}), do: Path.dirname(path)
  defp dir(root), do: root

  defquery :program_files, key: program do
    # Which file an analysis's program is: its module's to say.
    if is_atom(program) and not is_map_key(@stage_programs, program),
      do: _ = Runtime.query(db, :analysis_code, program)

    with {:ok, path} <- rules_path(program) do
      tree = tree(program)
      digests = Runtime.input(db, :dl_tree, tree, default: nil)
      root = dir(tree)

      try do
        {:ok,
         for {spelled, file} <- walk(db, path, digests) do
           {spelled, Path.relative_to(file, root), digest(tree, root, digests, file)}
         end}
      rescue
        error in File.Error -> {:error, {:unreadable, Path.relative_to(error.path, root)}}
      end
    end
  end

  defquery :program_io, key: program do
    with {:ok, files} <- Runtime.query(db, :program_files, program),
         {:ok, solver} <- solver(db),
         {:ok, path} <- rules_path(program) do
      # Kept in the VM, and in the store for a fresh one.
      Roux.Stamp.memo(
        io_key(files, solver.version, path),
        [],
        fn -> io(path) end,
        store: db.blob
      )
    end
  end

  # A program's sidecar is written with its text, by the same lowering,
  # and is no file of the tree's digests: its content is in the key, and
  # so is that a program has none. A program with none is read by a
  # plan made here (`Argus.FlowLog.Values.plain/1`), so the format of a
  # plan is in the key too.
  defp io_key(files, version, path) do
    sidecar =
      case File.read(Values.sidecar(path)) do
        {:ok, content} -> sha(content)
        {:error, _} -> nil
      end

    {__MODULE__, :io, files, version, sidecar, Values.format()}
  end

  # The manifest in the shape a solve reads it: each relation by its name
  # and the file it is read from or written to.
  #
  # `values` is the plan of a program that holds union values
  # (`Argus.FlowLog.Values`), by which a solve of it is refused or read
  # back, and `nil` for a program without a sidecar. `read` is the plan
  # its output rows are read by: that one, or, for a program that holds
  # no value, the one its manifest gives (`Argus.FlowLog.Values.plain/1`),
  # so that a number is an integer in either's rows.
  defp io(path) do
    with {:ok, manifest} <- Argus.FlowLog.manifest(path),
         {:ok, values} <- values(path) do
      {:ok,
       %{
         inputs: Enum.map(manifest.inputs, &{&1.name, &1.file}),
         outputs: Enum.map(manifest.outputs, &{&1.name, &1.file}),
         values: values,
         read: values || Values.plain(manifest)
       }}
    end
  end

  defp values(path) do
    case Values.read(path) do
      {:ok, plan} -> {:ok, plan}
      :none -> {:ok, nil}
      {:error, _} = error -> error
    end
  end

  defquery :program_digest, key: program do
    with {:ok, files} <- Runtime.query(db, :program_files, program),
         {:ok, io} <- Runtime.query(db, :program_io, program),
         {:ok, solver} <- solver(db),
         {:ok, path} <- rules_path(program) do
      relations = io.inputs |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort()

      try do
        # The files by their digests: a program read once per VM.
        {:ok,
         Roux.Stamp.memo(
           {__MODULE__, :digest, files, relations, solver.version},
           [],
           fn -> Argus.FlowLog.program_digest(path, relations) end,
           store: db.blob
         )}
      rescue
        # A file of the program went missing since its files were read.
        error in File.Error -> {:error, {:unreadable, error.path}}
      end
    end
  end

  @doc """
  The engine settings the graph's `solver` input names: `%{version:,
  timeout:, workers:}`, the version naming the FlowLog toolchain's
  sources (`Argus.FlowLog.Native.digest/0`).
  """
  @spec solver(Roux.Database.t()) ::
          {:ok, %{version: String.t(), timeout: timeout(), workers: pos_integer() | :auto}}
          | {:error, term()}
  def solver(db) do
    case Runtime.input(db, :solver, :all, default: nil) do
      %{version: _} = solver -> {:ok, solver}
      nil -> {:error, :solver_unset}
    end
  end

  defp sha(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)
end
