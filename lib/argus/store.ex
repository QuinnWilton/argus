defmodule Argus.Store do
  @moduledoc """
  Where argus keeps what outlives a run on this machine, and how it is
  collected.

  Everything is under one directory, `home/0`: `ARGUS_HOME` when set,
  else `$XDG_CACHE_HOME/argus`, else `~/.cache/argus`.

      <home>/store/      the blob store: facts, solves, the traces that find them again,
                         and the programs rule modules were written as (`dl/rules/`)
      <home>/flowlog/    the engine toolchain (`Argus.FlowLog.Toolchain`) and argus's
                         own rules as files (`Argus.RuleTree`)
      <home>/scratch/    what a run writes for its own use and removes as it ends
                         (`scratch/1`): the facts and outputs of a solve in flight
      <home>/priors/     the answers to priors' questions (`Argus.Priors.Cache`)
      <home>/corpus/     the corpus's checkouts (`Argus.Corpus`)
      <home>/changes/    what `mix argus.changes` recorded of a commit

  Each has a variable that moves it alone (`dir/1`; `Argus.Env` lists
  them). The blob store is one per user, shared by every project,
  worktree and frontend, unless a project's configuration names one of
  its own (`store:`, `Argus.Config`). A project's own state (its
  manifest) lives in the project (`Argus.Project`'s `state_dir`); only
  content-addressed values, which any run may share, live here.

  The store's root is made by `Roux.Blob.open/1` alone (mode `0700`),
  which refuses one another user could have written
  (`Roux.Blob.TrustError`): what it holds is decoded as trusted, and so
  are the programs written in it (`Argus.Analysis.Catalog.written/3`).

  ## Collection

  Nothing is removed unless it is asked for: `argus gc`, or `mix
  argus.gc` (`collect/2`). A run never collects, so none stalls on it; a
  run of a project whose store has not been collected for a month says
  so (`overdue?/2`). A collection holds the store's lock
  (`collect.lock`, a directory naming the process that made it), so two
  never run over one store, and stamps the store when it is done
  (`gc.stamp`).

  What goes is decided by what is on the disk, never by who collects: a
  thing's age since a run last used it, or the death of the process
  that made it. The environment of the collecting process (its `PATH`,
  its Rust, its version of argus) names nothing to keep or to remove,
  so a collection from a job, another checkout or another version takes
  nothing a run here still uses. And it removes only entries of the
  roots it is given (`collect/2`), each directly under a directory
  argus made: a path anywhere else is never touched.
  """

  require Logger

  alias Argus.Env

  @typedoc "One of the directories under `home/0` that a variable of its own moves."
  @type kept :: :store | :flowlog | :priors | :corpus | :changes

  @typedoc """
  What a collection removed: the blob store's entries (`Roux.Blob.gc/2`'s
  answer; `nil` where no store has been made), counts of the rest, and
  each path it removed outside the blob store's own entries (`removed`,
  sorted).
  """
  @type collected :: %{
          store: Path.t(),
          flowlog: Path.t() | nil,
          scratch_root: Path.t() | nil,
          blobs: map() | nil,
          programs: non_neg_integer(),
          rule_trees: non_neg_integer(),
          toolchains: non_neg_integer(),
          engines: non_neg_integer(),
          logs: non_neg_integer(),
          scratch: non_neg_integer(),
          removed: [Path.t()]
        }

  @day 24 * 60 * 60
  @week 7 * @day
  @overdue 30 * @day

  # ── Where ───────────────────────────────────────────────────────────

  @doc """
  Whether anything outlives a run: false under `ARGUS_NO_CACHE`, and
  every run then uses a temporary store of its own and keeps no
  manifest.
  """
  @spec keep?() :: boolean()
  def keep?, do: not Env.set?(:no_cache)

  @doc """
  The directory everything argus keeps goes under: `ARGUS_HOME`, else
  `argus` under the user's cache directory (`$XDG_CACHE_HOME`, else
  `~/.cache`). Without a home directory (`HOME` unset, as a service or a
  bare container may run), `argus-<uid>` under the system's temporary
  directory, so a run still keeps its caches. Each root argus keeps
  there is made owner-only, and refused when another user could have
  written it, wherever it is.
  """
  @spec home() :: Path.t()
  def home do
    cond do
      dir = Env.get(:home) -> Path.expand(dir)
      dir = Env.get(:xdg_cache_home) -> Path.join(Path.expand(dir), "argus")
      (home = System.user_home()) not in [nil, ""] -> Path.join([home, ".cache", "argus"])
      true -> Path.join([System.tmp_dir!(), "argus-#{uid()}", "argus"])
    end
  end

  @doc """
  One of the directories argus keeps: where its variable says
  (`ARGUS_CACHE_DIR` for the store, `ARGUS_FLOWLOG_DIR`,
  `ARGUS_PRIORS_DIR`, `ARGUS_CORPUS_DIR`), else under `home/0` by its
  name.
  """
  @spec dir(kept()) :: Path.t()
  def dir(kept) when kept in [:store, :flowlog, :priors, :corpus, :changes] do
    case moved(kept) do
      nil -> Path.join(home(), Atom.to_string(kept))
      dir -> Path.expand(dir)
    end
  end

  defp moved(:store), do: Env.get(:cache_dir)
  defp moved(:flowlog), do: Env.get(:flowlog_dir)
  defp moved(:priors), do: Env.get(:priors_dir)
  defp moved(:corpus), do: Env.get(:corpus_dir)
  defp moved(:changes), do: nil

  @doc "The blob store's directory (`dir(:store)`)."
  @spec root() :: Path.t()
  def root, do: dir(:store)

  @doc "The user this VM runs as, by number (`id -u`), found once per VM."
  @spec uid() :: non_neg_integer()
  def uid do
    case :persistent_term.get({__MODULE__, :uid}, nil) do
      nil ->
        {out, 0} = System.cmd("id", ["-u"])
        uid = out |> String.trim() |> String.to_integer()
        :persistent_term.put({__MODULE__, :uid}, uid)
        uid

      uid ->
        uid
    end
  end

  # ── Scratch ─────────────────────────────────────────────────────────

  @doc """
  Where runs make their scratch directories: `scratch` under `home/0`.
  Under the directory argus keeps everything in, so that what a killed
  run leaves is where a collection looks for it (`collect/2`) and
  nowhere a collection has no business removing from.
  """
  @spec scratch_root() :: Path.t()
  def scratch_root, do: Path.join(home(), "scratch")

  @doc """
  Makes a scratch directory of the caller's own, named for this VM's OS
  process (`argus_<kind>_<pid>_<n>`, or `argus_<pid>_<n>` for no kind)
  so that a collection can tell one whose maker is gone. The caller
  removes it when it is done. Under `scratch_root/0`; where that cannot
  be made (a home a build sandbox cannot write), under the system's
  temporary directory, in a directory of the user's own.
  """
  @spec scratch(String.t() | nil) :: {:ok, Path.t()} | {:error, File.posix()}
  def scratch(kind \\ nil) do
    name =
      Enum.join(
        ["argus", kind, :os.getpid(), System.unique_integer([:positive])]
        |> Enum.reject(&is_nil/1),
        "_"
      )

    fallback = Path.join([System.tmp_dir!(), "argus-#{uid()}", "scratch"])

    with {:error, _} <- make_scratch(scratch_root(), name),
         do: make_scratch(fallback, name)
  end

  @doc "`scratch/1`, raising `File.Error` where the directory cannot be made."
  @spec scratch!(String.t() | nil) :: Path.t()
  def scratch!(kind \\ nil) do
    case scratch(kind) do
      {:ok, dir} ->
        dir

      {:error, reason} ->
        raise File.Error,
          reason: reason,
          action: "make a scratch directory under",
          path: scratch_root()
    end
  end

  defp make_scratch(root, name) do
    dir = Path.join(root, name)

    with :ok <- File.mkdir_p(root),
         _ = File.chmod(root, 0o700),
         :ok <- File.mkdir(dir) do
      {:ok, dir}
    end
  end

  # ── Opening ─────────────────────────────────────────────────────────

  @doc """
  The blob store a run keeps its facts and solves in: a temporary one
  under `ARGUS_NO_CACHE`, removed when its session closes; else the one
  at `root/0` (`open/0`). Shared by every run on the machine, every
  worktree and every VM: entries are immutable and named by content.
  """
  @spec default() :: Roux.Blob.t()
  def default do
    if keep?(), do: open(), else: Roux.Blob.temporary()
  end

  @doc """
  The blob store at `root/0`, opened. One argus cannot make (a home it
  cannot write, as a build sandbox's) is no reason to fail a run: it
  gets a temporary store instead, and keeps nothing for the next, which
  is said once per VM. Raises `Roux.Blob.TrustError` for a store another
  user could have written.
  """
  @spec open() :: Roux.Blob.t()
  def open do
    root = root()

    case Roux.Blob.open(root) do
      {:ok, store} ->
        store

      {:error, reason} when is_atom(reason) ->
        unkept(root, reason)
        Roux.Blob.temporary()

      {:error, _} ->
        Roux.Blob.open!(root)
    end
  end

  defp unkept(root, reason) do
    unless :persistent_term.get({__MODULE__, :unkept, root}, false) do
      :persistent_term.put({__MODULE__, :unkept, root}, true)

      Logger.warning(
        "argus: cannot keep its cache in #{root} (#{:file.format_error(reason)}), so a run " <>
          "keeps nothing for the next: set #{Env.name(:cache_dir)} to a directory you can write"
      )
    end
  end

  # ── Collection ──────────────────────────────────────────────────────

  @doc """
  Whether the store at `root` was last collected more than a month
  before `now` (seconds since the epoch), or holds entries and never
  was. A store that does not exist, or that nothing was ever written
  to, is not overdue.
  """
  @spec overdue?(Path.t(), integer()) :: boolean()
  def overdue?(root, now \\ System.os_time(:second)) do
    case File.stat(Path.join(root, "gc.stamp"), time: :posix) do
      {:ok, %File.Stat{mtime: stamped}} ->
        now - stamped > @overdue

      {:error, _} ->
        # Never collected: overdue once the store itself is a month old.
        match?(
          {:ok, %File.Stat{mtime: made}} when now - made > @overdue,
          File.stat(Path.join(root, "FORMAT"), time: :posix)
        )
    end
  end

  @doc """
  Whether a run at `now` should say the store at `root` is overdue
  (`overdue?/2`): once a day, however many runs the day holds. A compile
  that says it every time is read by nobody. The first run to ask marks
  the store (`gc.reminded`), and a store that cannot be marked is told
  each time, as before.
  """
  @spec remind?(Path.t(), integer()) :: boolean()
  def remind?(root, now \\ System.os_time(:second)) do
    reminded = Path.join(root, "gc.reminded")

    overdue?(root, now) and
      case File.stat(reminded, time: :posix) do
        {:ok, %File.Stat{mtime: last}} when now - last < @day ->
          false

        _ ->
          _ = File.touch(reminded, now)
          true
      end
  end

  @doc """
  Collects what nothing will read again, and says what went.

  `roots` names what is collected, and nothing else is touched:

    * `:store` (required) — a blob store's directory: its entries that
      no manifest retains (`Roux.Blob.gc/2`, with `:grace` and `:keep`
      of `opts`), the programs rule modules were written as there
      (`dl/rules/`) that no run used for a week, and the scratch
      directories and writes in flight of processes that are gone;
    * `:flowlog` — a toolchain directory (`Argus.FlowLog.Toolchain.root/0`):
      the toolchains no run used for a month, the rule trees of other
      builds of argus a day old, the prebuilt bundles of other releases
      a month old, and under each toolchain that stays the plans of
      programs no run solved for a week and the logs as old;
    * `:scratch` — a scratch directory (`scratch_root/0`): the scratch
      directories of argus runs whose VM is gone.

  The command gives the machine's roots; anything else that collects, a
  test among them, names roots of its own and touches no one else's.

  The collection holds the store's lock while it runs, and answers
  `{:error, {:locked, pid}}` where a collection by a live process
  holds it. It stamps the store as it ends. A store another user could
  have written is `{:error, %Roux.Blob.TrustError{}}`. Where no store
  has been made at `:store`, none is: the other roots are collected,
  and nothing is locked or stamped.
  """
  @spec collect(keyword(), keyword()) :: {:ok, collected()} | {:error, term()}
  def collect(roots, opts \\ []) when is_list(roots) and is_list(opts) do
    root = Keyword.fetch!(roots, :store)
    now = Keyword.get(opts, :now, System.os_time(:second))

    if File.exists?(root) do
      with {:ok, store} <- Roux.Blob.open(root),
           :ok <- lock(root) do
        try do
          blobs = Roux.Blob.gc(store, Keyword.take(opts, [:grace, :keep]))
          collected = collect_rest(roots, blobs, now)
          File.touch!(Path.join(root, "gc.stamp"), now)
          {:ok, collected}
        after
          unlock(root)
        end
      end
    else
      # No store has been made there, and collecting is no reason to make
      # one. The other roots are collected all the same: each removal is
      # of a thing nothing uses, which two collections may both attempt.
      {:ok, collect_rest(roots, nil, now)}
    end
  end

  defp collect_rest(roots, blobs, now) do
    root = Keyword.fetch!(roots, :store)
    flowlog = Keyword.get(roots, :flowlog)
    scratch = Keyword.get(roots, :scratch)

    going =
      [programs: older(ls(Path.join([root, "dl", "rules"])), now - @week)] ++
        flowlog_going(flowlog, now) ++
        [scratch: scratch_going(root, scratch)]

    removed =
      for {_kind, paths} <- going,
          path <- paths,
          do: remove(path, Enum.reject([root, flowlog, scratch], &is_nil/1))

    Map.merge(
      Map.new(going, fn {kind, paths} -> {kind, length(paths)} end),
      %{
        store: root,
        flowlog: flowlog,
        scratch_root: scratch,
        blobs: blobs,
        removed: Enum.sort(removed)
      }
    )
  end

  @doc "What a collection removed, and where it was, as the lines a command prints."
  @spec describe(collected()) :: [String.t()]
  def describe(collected) do
    blobs = collected.blobs || %{removed: 0, bytes: 0, kept: 0, partial: false}

    counted =
      for {key, text, place} <- [
            {:programs, "written rule modules unused for a week",
             Path.join([collected.store, "dl", "rules"])},
            {:rule_trees, "unpacked rule trees of other versions",
             collected.flowlog && Path.join(collected.flowlog, "dl")},
            {:toolchains, "toolchains unused for a month and bundles of other versions",
             collected.flowlog},
            {:engines, "plans of programs unsolved for a week", collected.flowlog},
            {:logs, "engine logs older than a week", collected.flowlog},
            {:scratch, "scratch directories of runs that are gone", scratch_places(collected)}
          ],
          count = Map.fetch!(collected, key),
          count > 0,
          do: "removed #{count} #{text} from #{place}"

    stored =
      if collected.blobs,
        do:
          "#{collected.store}: removed #{blobs.removed} (#{blobs.bytes} bytes), kept #{blobs.kept}",
        else: "#{collected.store}: no store there, so no entry to collect"

    [stored | counted] ++
      if blobs.partial do
        [
          "a root or trace changed as it was read, so no stored entry was removed: " <>
            "collect again when no other run is using the store"
        ]
      else
        []
      end
  end

  defp scratch_places(%{store: store, scratch_root: nil}), do: store
  defp scratch_places(%{store: store, scratch_root: scratch}), do: "#{scratch} and #{store}"

  defp flowlog_going(nil, _now), do: [rule_trees: [], toolchains: [], engines: [], logs: []]

  defp flowlog_going(root, now) do
    alias Argus.FlowLog.{Prebuilt, Toolchain}

    tree = Argus.RuleTree.Embedded.digest()

    # Another version's tree is read by that version alone, which unpacks
    # it again in a moment, and a tree half unpacked by a VM that is gone
    # is nobody's.
    trees =
      for path <- ls(Path.join(root, "dl")),
          name = Path.basename(path),
          name != tree,
          Regex.match?(~r/\A\.?[0-9a-f]{64}(\.\d+\.\d+)?\z/, name),
          do: path

    # A toolchain is kept for as long as runs use it, whoever collects:
    # the one this process would build is not what another checkout, an
    # older argus or a job with another `PATH` runs on.
    {unused, kept} =
      Enum.split_with(Toolchain.all(root), &(Toolchain.used(&1) < now - @overdue))

    engines =
      for dir <- kept,
          path <- ls(Path.join(dir, "engines")),
          not compiled?(path),
          used(path, Path.join([dir, "logs", "run-#{Path.basename(path)}.log"])) < now - @week,
          do: path

    logs = for dir <- kept, path <- older(ls(Path.join(dir, "logs")), now - @week), do: path

    [
      rule_trees: older(trees, now - @day),
      toolchains: unused ++ Prebuilt.stale(root, now - @overdue),
      engines: engines,
      logs: logs
    ]
  end

  # A compiled engine took minutes to build, and goes only with its
  # toolchain. A plan for the generic engine is made again in a moment.
  defp compiled?(dir), do: Enum.any?(~w(engine engine-quick), &File.exists?(Path.join(dir, &1)))

  # When a program was last solved: its engine's run log is written by
  # every run.
  defp used(dir, log), do: max(mtime(dir), mtime(log))

  # A scratch directory of a run's, as `scratch/1` names it: the OS
  # process, then a number.
  @scratch ~r/\Aargus_(?:[a-z_]+_)?(\d+)_\d+\z/

  # What a process of the blob store's names its own by
  # (`Roux.Blob.IO.ospid/0`): its OS process and its VM's token, then a
  # number.
  @in_store ~r/\A(\d+)\.[0-9a-f]+-\d+\z/

  # What a VM that was killed left: a scratch directory names its maker
  # by its OS process, and one whose process is gone is no run's. The
  # blob store's own collection takes its leftovers a day on, whoever
  # made them; here they go as soon as their maker has.
  defp scratch_going(store, scratch) do
    candidates =
      for {dir, pattern} <- [
            {scratch, @scratch},
            {Path.join(store, "scratch"), @in_store},
            {Path.join(store, "tmp"), @in_store}
          ],
          dir != nil,
          path <- ls(dir),
          [_, pid] <- [Regex.run(pattern, Path.basename(path))],
          do: {path, pid}

    live = alive(candidates |> Enum.map(&elem(&1, 1)) |> Enum.uniq())
    for {path, pid} <- candidates, not MapSet.member?(live, pid), do: path
  end

  # ── The lock ────────────────────────────────────────────────────────

  # A directory, which only one process can make, holding the OS
  # process that made it. One whose process is gone is taken over by
  # renaming it aside, which only one contender can do; a contender that
  # finds it has moved a live collector's lock puts it back.
  defp lock(root) do
    path = Path.join(root, "collect.lock")

    case File.mkdir(path) do
      :ok ->
        File.write!(Path.join(path, "pid"), System.pid())

      {:error, :eexist} ->
        case holder(path) do
          {:live, pid} -> {:error, {:locked, pid}}
          :dead -> take_over(root, path)
        end

      {:error, reason} ->
        {:error, {:unlockable, path, reason}}
    end
  end

  defp take_over(root, path) do
    aside = Path.join(root, "collect.lock.#{System.pid()}")

    with :ok <- File.rename(path, aside),
         :dead <- holder(aside) do
      File.rm_rf!(aside)
      lock(root)
    else
      {:live, pid} ->
        # Another contender took it between the look and the rename.
        _ = File.rename(aside, path)
        {:error, {:locked, pid}}

      # It went as this was reaching for it: another contender has it.
      {:error, _} ->
        lock(root)
    end
  end

  defp holder(path) do
    case File.read(Path.join(path, "pid")) do
      {:ok, pid} -> if alive?(String.trim(pid)), do: {:live, String.trim(pid)}, else: :dead
      # Made and not yet written: its maker is alive.
      {:error, _} -> if mtime(path) > System.os_time(:second) - 60, do: {:live, "?"}, else: :dead
    end
  end

  defp unlock(root), do: File.rm_rf(Path.join(root, "collect.lock"))

  defp alive?(pid), do: Regex.match?(~r/\A\d+\z/, pid) and MapSet.member?(alive([pid]), pid)

  # Those of `pids` that name a process here, asked of one shell however
  # many there are: a store that thousands of killed runs left scratch
  # in would otherwise start a program for each. `kill -0` signals
  # nothing. When the shell cannot be asked, every process is taken to
  # be there, and what is its stays.
  defp alive([]), do: MapSet.new()

  defp alive(pids) do
    script = ~S(for pid do kill -0 "$pid" 2>/dev/null && echo "$pid"; done; true)

    pids
    |> Enum.chunk_every(1000)
    |> Enum.flat_map(fn chunk ->
      case System.cmd("/bin/sh", ["-c", script, "sh" | chunk]) do
        {out, 0} -> String.split(out, "\n", trim: true)
        {_out, _status} -> chunk
      end
    end)
    |> MapSet.new()
  rescue
    _ -> MapSet.new(pids)
  end

  # ── Files ───────────────────────────────────────────────────────────

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names |> Enum.sort() |> Enum.map(&Path.join(dir, &1))
      {:error, _} -> []
    end
  end

  defp older(paths, cutoff), do: Enum.filter(paths, &(mtime(&1) < cutoff))

  # A path that is gone was last touched never.
  defp mtime(path) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{mtime: mtime}} -> mtime
      {:error, _} -> 0
    end
  end

  # Every path a collection removes was listed from under one of its
  # roots. Held here once more, where the removal is: a path that is
  # under none of them is a bug in what listed it, and is not removed.
  defp remove(path, roots) do
    unless Enum.any?(roots, &String.starts_with?(Path.expand(path), Path.expand(&1) <> "/")) do
      raise ArgumentError,
            "argus gc: refusing to remove #{path}, which is under none of the roots " <>
              "being collected (#{Enum.join(roots, ", ")})"
    end

    _ = File.rm_rf(path)
    path
  end
end
