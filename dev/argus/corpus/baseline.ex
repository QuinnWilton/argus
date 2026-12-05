defmodule Argus.Corpus.BaselineError do
  @moduledoc false

  # A baseline that cannot be named or found: a `--base` revision git does
  # not know, or a commit no clean run recorded a baseline for. The message
  # says how to record one.

  defexception [:reason, :rev, :sha, :dir]

  @type t :: %__MODULE__{
          reason: :unknown_revision | :no_baseline,
          rev: String.t(),
          sha: String.t() | nil,
          dir: Path.t() | nil
        }

  @impl Exception
  def message(%__MODULE__{reason: :unknown_revision, rev: rev}),
    do: "--base #{rev}: git knows no such commit in this argus checkout"

  def message(%__MODULE__{reason: :no_baseline, rev: rev, sha: sha, dir: dir}) do
    """
    --base #{rev}: no baseline is recorded for commit #{sha} (looked in #{dir}).
    Record one from a clean checkout of that commit, in the same Mix environment \
    and with the same ARGUS_CORPUS_ONLY and ARGUS_CORPUS_SETS:

        git checkout #{String.slice(sha, 0, 12)} && mix argus.corpus accept

    A tree with uncommitted changes records none.\
    """
  end
end

defmodule Argus.Corpus.Baseline do
  @moduledoc false

  # What the corpus found before a change, to say what the change moved:
  # every checkout's findings as one run left them.
  #
  # A rule's own pairs say only that its finding appears and goes where it
  # should; a change's reach is every other finding in the corpus. The
  # first corpus run of a checkout records its findings, and every later
  # run (`Argus.CorpusTest`, `mix argus.corpus diff`) compares against that
  # record until `mix argus.corpus accept` takes the findings it sees as
  # the new baseline. A run says what an edit added and removed, and
  # keeps saying it for every edit after it, until the edits' sum is
  # accepted.
  #
  # ## What is compared
  #
  # A finding is named by what a reader of the report would call it: its
  # analysis, title, severity, function and source line (`t:entry/0`).
  # Everything else the reader sees — the detail, the label at its anchor,
  # the help lines, the related frames and where each is — is kept as
  # lines of text with their digest (`t:finding_record/0`). A finding whose name
  # is new is added, one whose name is gone is removed, and one whose name
  # holds while its digest moved is changed: the diff shows the lines that
  # went and came.
  #
  # A baseline written before digests were kept holds names alone. It
  # still loads; its findings can be added or removed but never changed,
  # and a diff against one says so once (`report/2`). `accept` writes the
  # whole record.
  #
  # ## Where baselines live
  #
  # - Per argus worktree, beside the checkout's manifest:
  #   `<checkout>/.argus/baseline-<worktree>` (`path/1`). The default one a
  #   diff reads.
  # - Per argus commit, shared by every worktree at that commit:
  #   `<corpus root>/.baselines/<commit sha>/<environment>/<checkout>`
  #   (`commit_dir/2`). Written, beside the worktree's, whenever a baseline
  #   is recorded from a clean tree (`commit/1`), and read by
  #   `mix argus.corpus diff --base REV`. A tree with uncommitted changes
  #   never writes one: its findings are not the commit's.
  #
  # The environment (`environment/1`) is the Elixir and OTP release and
  # the Mix environment: a checkout's callees' specs are read from the
  # running VM's code path, so a baseline is only another run's with the
  # same one.
  #
  # ## What cannot be compared
  #
  # An analysis that degraded in a run (it timed out, say, on a loaded
  # machine) reported nothing. Its findings are left out of the comparison
  # on both sides, since their absence is no removal, and the checkout is
  # not verified for that analysis: `summary/2` lists it, and never says
  # that nothing moved. A run with a degraded analysis records no
  # baseline, so a baseline's side is always whole.

  alias Argus.Corpus
  alias Argus.Corpus.BaselineError

  @typedoc "A finding's name: what a baseline tells two findings apart by."
  @type entry :: {
          analysis :: atom(),
          title :: String.t(),
          severity :: atom(),
          function :: String.t() | nil,
          at :: String.t() | nil
        }

  @typedoc """
  A finding as a baseline holds it: its name, then the rest of what a
  reader sees as `lines` and their `digest`. Both are nil in a record
  read from a baseline written before they were kept.
  """
  @type finding_record :: %{entry: entry(), digest: binary() | nil, lines: [String.t()] | nil}

  @typedoc "A finding whose name held while the rest moved: its lines before and now."
  @type change :: %{entry: entry(), was: [String.t()], now: [String.t()]}

  @typedoc """
  What changed in one checkout, each list sorted. `undigested` counts
  the baseline's records that hold no digest, which could not have been
  reported as changed.
  """
  @type changes :: %{
          added: [entry()],
          removed: [entry()],
          changed: [change()],
          undigested: non_neg_integer()
        }

  @typedoc """
  A stored baseline: its records, and the digest of the inputs they were
  computed from when those are not pinned by the checkout's name (an
  extra set's beams, `Argus.Corpus.sets/0`).
  """
  @type t :: %{records: [finding_record()], inputs: binary() | nil}

  @typedoc """
  What comparing one checkout came to (`compare/3`): its changes; a
  first baseline `{:recorded, count}`; none recorded because analyses
  degraded; no baseline `{:missing, path}` where `--base` looked; or a
  baseline of other inputs than the run's (`:stale`).
  """
  @type outcome ::
          changes()
          | {:recorded, non_neg_integer()}
          | {:unrecorded, [atom()]}
          | {:missing, Path.t()}
          | :stale

  @format 2

  @doc """
  The records of a checkout's findings, sorted; a file is named relative
  to the checkout.
  """
  @spec records(Corpus.checkout(), Argus.Findings.t() | %{findings: [map()]}) :: [
          finding_record()
        ]
  def records(%{dir: dir}, %{findings: findings}) do
    findings
    |> Enum.map(fn finding ->
      lines = lines(finding, dir)
      %{entry: entry(finding, dir), digest: digest(lines), lines: lines}
    end)
    |> Enum.sort_by(&{&1.entry, &1.lines})
  end

  @doc "The names of a checkout's findings, sorted (`records/2` without the rest)."
  @spec entries(Corpus.checkout(), Argus.Findings.t() | %{findings: [map()]}) :: [entry()]
  def entries(%{dir: dir}, %{findings: findings}),
    do: findings |> Enum.map(&entry(&1, dir)) |> Enum.sort()

  @doc "A record of `entry` alone, as an old baseline holds a finding."
  @spec record(entry()) :: finding_record()
  def record(entry), do: %{entry: entry, digest: nil, lines: nil}

  @doc "A record of `entry` with the rest a reader sees, as `lines`."
  @spec record(entry(), [String.t()]) :: finding_record()
  def record(entry, lines), do: %{entry: entry, digest: digest(lines), lines: lines}

  defp entry(finding, dir),
    do: {finding.analysis, finding.title, finding.severity, function(finding), at(finding, dir)}

  defp digest(lines), do: :crypto.hash(:sha256, :erlang.term_to_binary(lines))

  # What a reader sees past the finding's name, a line each, each led by
  # what it is: a diff of two findings is a diff of these lines.
  defp lines(finding, dir) do
    detail =
      for line <- String.split(Map.get(finding, :detail) || "", "\n"), line != "" do
        "detail: " <> line
      end

    label =
      case Map.get(finding, :at_label) do
        nil -> []
        label -> ["label: " <> label]
      end

    through =
      case Map.get(finding, :end_line) do
        nil -> []
        line -> ["through: line #{line}"]
      end

    help = for line <- Map.get(finding, :help) || [], do: "help: " <> line

    frames =
      for frame <- Map.get(finding, :related) || [] do
        where = Enum.reject([function(frame), at(frame, dir), through(frame)], &is_nil/1)
        Enum.join(["frame: " <> frame.label, "@" | where], " ")
      end

    detail ++ label ++ through ++ help ++ frames
  end

  defp through(%{end_line: line}) when is_integer(line), do: "through line #{line}"
  defp through(_frame), do: nil

  defp function(%{mfa: {module, name, arity}}), do: "#{inspect(module)}.#{name}/#{arity}"
  defp function(%{module: module}) when module != nil, do: inspect(module)
  defp function(_finding), do: nil

  defp at(%{file: file} = finding, dir) when is_binary(file) do
    relative = if Path.type(file) == :absolute, do: Path.relative_to(file, dir), else: file

    case finding do
      %{line: line} when is_integer(line) -> "#{relative}:#{line}"
      _ -> relative
    end
  end

  defp at(_finding, _dir), do: nil

  # ── Where ─────────────────────────────────────────────────────────────

  @doc "Where this worktree keeps a checkout's baseline."
  @spec path(Corpus.checkout()) :: Path.t()
  def path(%{dir: dir}), do: Path.join([dir, ".argus", "baseline-" <> Corpus.worktree()])

  @doc """
  The directory holding every checkout's baseline for an argus commit
  run in `environment`: `<corpus root>/.baselines/<sha>/<environment>`.
  """
  @spec commit_dir(String.t(), String.t()) :: Path.t()
  def commit_dir(sha, environment),
    do: Path.join([Corpus.root(), ".baselines", sha, environment])

  @doc """
  What a commit's baselines are keyed by besides the commit: the Elixir
  and OTP release running, and `mix_env`.
  """
  @spec environment(atom()) :: String.t()
  def environment(mix_env),
    do: "elixir-#{System.version()}-otp-#{:erlang.system_info(:otp_release)}-#{mix_env}"

  @doc """
  The commit the argus tree at `root` is, when its findings are that
  commit's: `{:ok, sha}` for a git checkout with nothing uncommitted and
  nothing untracked; else `{:dirty, why}`. Under `ARGUS_ROUX_PATH` the
  query runtime is not the locked one, and no tree is its commit's.
  """
  @spec commit(Path.t()) :: {:ok, String.t()} | {:dirty, String.t()}
  def commit(root \\ Corpus.source_root()) do
    with nil <- Argus.Env.get(:roux_path),
         {:ok, ""} <- git(root, ["status", "--porcelain"]),
         {:ok, sha} <- git(root, ["rev-parse", "HEAD"]) do
      {:ok, sha}
    else
      path when is_binary(path) -> {:dirty, "ARGUS_ROUX_PATH is set"}
      {:ok, _changes} -> {:dirty, "the tree has uncommitted changes"}
      {:error, why} -> {:dirty, "git says: #{why}"}
    end
  end

  @doc """
  The commit `rev` names in the argus tree at `root`; raises
  `Argus.Corpus.BaselineError` when git knows none.
  """
  @spec resolve!(String.t(), Path.t()) :: String.t()
  def resolve!(rev, root \\ Corpus.source_root()) do
    case git(root, ["rev-parse", "--verify", "--quiet", rev <> "^{commit}"]) do
      {:ok, sha} when sha != "" -> sha
      _ -> raise BaselineError, reason: :unknown_revision, rev: rev
    end
  end

  @doc """
  The directory of the baselines recorded for `rev` in `environment`
  (`commit_dir/2`); raises `Argus.Corpus.BaselineError`, saying how to
  record them, when the revision is unknown or nothing was recorded.
  """
  @spec base_dir!(String.t(), String.t(), Path.t()) :: Path.t()
  def base_dir!(rev, environment, root \\ Corpus.source_root()) do
    sha = resolve!(rev, root)
    dir = commit_dir(sha, environment)

    case File.ls(dir) do
      {:ok, [_ | _]} -> dir
      _ -> raise BaselineError, reason: :no_baseline, rev: rev, sha: sha, dir: dir
    end
  end

  defp git(root, args) do
    case System.cmd("git", ["-C", root | args], stderr_to_stdout: true) do
      {out, 0} -> {:ok, String.trim(out)}
      {out, _status} -> {:error, String.trim(out)}
    end
  rescue
    # No git on the PATH: no tree is a commit's.
    error in ErlangError -> {:error, Exception.message(error)}
  end

  # ── Reading and writing ───────────────────────────────────────────────

  @doc """
  The checkout's baseline, or `:none` when no run recorded one: this
  worktree's, or the one in `dir` (a `commit_dir/2`) when given.
  """
  @spec read(Corpus.checkout(), Path.t() | nil) :: {:ok, t()} | :none
  def read(checkout, dir \\ nil) do
    with {:ok, binary} <- File.read(file(checkout, dir)),
         {:ok, term} <- decode(binary),
         {:ok, baseline} <- load(term) do
      {:ok, baseline}
    else
      _ -> :none
    end
  end

  defp file(checkout, nil), do: path(checkout)
  defp file(%{name: name}, dir), do: Path.join(dir, name)

  # A baseline that does not decode (a write cut short, another
  # version's format) is no baseline: the next run records one afresh.
  defp decode(binary) do
    {:ok, :erlang.binary_to_term(binary, [:safe])}
  rescue
    ArgumentError -> :error
  end

  defp load(%{format: @format, records: records, inputs: inputs}) when is_list(records) do
    records =
      for {entry, digest, lines} <- records, do: %{entry: entry, digest: digest, lines: lines}

    {:ok, %{records: records, inputs: inputs}}
  end

  # Before digests were kept: a list of names.
  defp load(entries) when is_list(entries) do
    if Enum.all?(entries, &match?({_, _, _, _, _}, &1)),
      do: {:ok, %{records: Enum.map(entries, &record/1), inputs: nil}},
      else: :error
  end

  defp load(_other), do: :error

  @doc """
  Records `records` as the checkout's baseline in this worktree, and in
  the commit's directory too when `commit: dir` names one (a
  `commit_dir/2`, for a clean tree). `inputs:` is kept with them. Each
  file is written under a name of its own and renamed into place.
  """
  @spec write!(Corpus.checkout(), [finding_record()], keyword()) :: :ok
  def write!(checkout, records, opts \\ []) do
    stored =
      for %{entry: entry, digest: digest, lines: lines} <- records, do: {entry, digest, lines}

    term = %{format: @format, records: stored, inputs: Keyword.get(opts, :inputs)}
    binary = :erlang.term_to_binary(term, [:deterministic, :compressed])

    targets = [path(checkout) | List.wrap(opts[:commit] && file(checkout, opts[:commit]))]

    Enum.each(targets, fn target ->
      File.mkdir_p!(Path.dirname(target))
      staging = "#{target}.#{:os.getpid()}.#{System.unique_integer([:positive])}"
      File.write!(staging, binary)
      File.rename!(staging, target)
    end)
  end

  # ── Comparing ─────────────────────────────────────────────────────────

  @doc """
  What `current` has that `baseline` lacks, the reverse, and what both
  have under one name with different digests.

  Names are compared as multisets: a title reported twice in a function
  where it was once is one entry added. Under one name, records with the
  same digest cancel first; a baseline record with no digest then cancels
  any record left; what remains on both sides pairs off as changed, and
  the excess on one side is added or removed.
  """
  @spec changes([finding_record()], [finding_record()]) :: changes()
  def changes(baseline, current) do
    was = Enum.group_by(baseline, & &1.entry)
    now = Enum.group_by(current, & &1.entry)

    parts =
      for entry <- Enum.uniq(Map.keys(was) ++ Map.keys(now)) do
        pair_off(entry, Map.get(was, entry, []), Map.get(now, entry, []))
      end

    %{
      added: parts |> Enum.flat_map(& &1.added) |> Enum.sort(),
      removed: parts |> Enum.flat_map(& &1.removed) |> Enum.sort(),
      changed: parts |> Enum.flat_map(& &1.changed) |> Enum.sort(),
      undigested: Enum.count(baseline, &(&1.digest == nil))
    }
  end

  defp pair_off(entry, was, now) do
    {undigested, digested} = Enum.split_with(was, &(&1.digest == nil))
    was_lines = Enum.map(digested, & &1.lines)
    now_lines = Enum.map(now, & &1.lines)

    # Multiset differences: what each side has that the other lacks.
    left_was = Enum.sort(was_lines -- now_lines)
    left_now = Enum.sort(now_lines -- was_lines)

    # A record with no digest stands for any one finding of its name.
    unmatched = max(length(undigested) - length(left_now), 0)
    left_now = Enum.drop(left_now, length(undigested))
    excess = length(left_now) - length(left_was)

    %{
      changed:
        for({old, new} <- Enum.zip(left_was, left_now), do: %{entry: entry, was: old, now: new}),
      added: List.duplicate(entry, max(excess, 0)),
      removed: List.duplicate(entry, max(-excess, 0) + unmatched)
    }
  end

  @doc """
  Compares a checkout's records with its baseline, recording them as the
  baseline when it has none (`t:outcome/0`).

  ## Options

  - `:degraded` — the analyses that degraded in the run. Their records
    are left out on both sides, and a run with one records no baseline
    (`{:unrecorded, degraded}`).
  - `:base` — a commit's directory (`base_dir!/3`) to read the baseline
    from, not this worktree's. A checkout with none there is
    `{:missing, path}`: another commit's baseline is never recorded from
    this run.
  - `:commit` — this tree's own commit directory, when it is clean: a
    first run's baseline is recorded there as well (`write!/3`).
  - `:inputs` — a digest of the run's inputs. A baseline recorded from
    other inputs is `:stale`, and says nothing about this run.
  """
  @spec compare(Corpus.checkout(), [finding_record()], keyword()) :: outcome()
  def compare(checkout, records, opts \\ []) do
    degraded = Keyword.get(opts, :degraded, [])
    base = Keyword.get(opts, :base)
    inputs = Keyword.get(opts, :inputs)
    kept = fn records -> Enum.reject(records, &(elem(&1.entry, 0) in degraded)) end

    case {read(checkout, base), base, degraded} do
      {{:ok, %{inputs: recorded}}, _, _} when recorded != inputs ->
        :stale

      {{:ok, baseline}, _, _} ->
        changes(kept.(baseline.records), kept.(records))

      {:none, base, _} when base != nil ->
        {:missing, file(checkout, base)}

      {:none, nil, []} ->
        write!(checkout, records, Keyword.take(opts, [:commit, :inputs]))
        {:recorded, length(records)}

      {:none, nil, _} ->
        {:unrecorded, degraded}
    end
  end

  @doc "The analyses a run's results say degraded."
  @spec degraded(%{optional(:degraded) => [map()], optional(atom()) => term()}) :: [atom()]
  def degraded(results),
    do: results |> Map.get(:degraded, []) |> Enum.map(& &1.analysis) |> Enum.uniq()

  @doc "Whether a checkout's changes moved anything."
  @spec moved?(changes()) :: boolean()
  def moved?(%{added: added, removed: removed, changed: changed}),
    do: added != [] or removed != [] or changed != []

  # ── Reporting ─────────────────────────────────────────────────────────

  @doc """
  The changes across checkouts, by title: a line per analysis and title
  counting what was added (`+`), removed (`-`) and changed (`~`), the
  checkouts' rows under each when `rows?`, and under a changed row the
  lines that went and came. Empty when nothing changed.
  """
  @spec report([{Corpus.checkout(), changes()}], keyword()) :: [String.t()]
  def report(changed, opts \\ []) do
    rows? = Keyword.get(opts, :rows, false)

    rows =
      for {co, changes} <- changed,
          {sign, entries} <- [
            {"+", Enum.map(changes.added, &{&1, []})},
            {"-", Enum.map(changes.removed, &{&1, []})},
            {"~", Enum.map(changes.changed, &{&1.entry, moved_lines(&1)})}
          ],
          {{analysis, title, severity, function, at}, lines} <- entries,
          do: {{analysis, title}, sign, co.name, severity, function, at, lines}

    rows
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.sort_by(fn {{analysis, title}, rows} -> {-length(rows), analysis, title} end)
    |> Enum.flat_map(fn {{analysis, title}, rows} ->
      count = fn sign -> Enum.count(rows, &(elem(&1, 1) == sign)) end
      counts = String.pad_trailing("+#{count.("+")} -#{count.("-")} ~#{count.("~")}", 13)
      heading = "#{counts} #{analysis}: #{title}"

      if rows?,
        do: [heading | Enum.flat_map(Enum.sort_by(rows, &Tuple.delete_at(&1, 0)), &row/1)],
        else: [heading]
    end)
  end

  # Only what differs: the lines the baseline alone has, then the run's.
  defp moved_lines(%{was: was, now: now}),
    do: Enum.map(was -- now, &("- " <> &1)) ++ Enum.map(now -- was, &("+ " <> &1))

  defp row({_title, sign, checkout, severity, function, at, lines}) do
    where = Enum.reject([function, at], &is_nil/1) |> Enum.join(" ")
    ["    #{sign} #{checkout}  #{where} (#{severity})" | Enum.map(lines, &("        " <> &1))]
  end

  @typedoc """
  A diff as `summary/2` tells it: the `lines` to print; whether any
  finding `moved?`; and what was `unverified`, as `{checkout name,
  reason, degraded?}` — `degraded?` when the reason is a degraded
  analysis, which a caller may allow.
  """
  @type summary :: %{
          lines: [String.t()],
          moved?: boolean(),
          unverified: [{String.t(), String.t(), boolean()}]
        }

  @doc """
  The whole diff over `outcomes`, one per checkout: what `compare/3`
  came to with the analyses that degraded in the run, or `{:error, why}`
  for a checkout that could not be analyzed.

  The moved findings come first (`report/2`, with rows), then a `not
  verified` section naming every checkout and analysis the diff could
  not speak for, then one note when a baseline held no digests. The line
  saying no finding moved is there only when none did and nothing was
  unverified. `against:` names the baseline in that line.
  """
  @spec summary([{Corpus.checkout(), {outcome(), [atom()]} | {:error, String.t()}}], keyword()) ::
          summary()
  def summary(outcomes, opts \\ []) do
    against = Keyword.get(opts, :against, "the baseline")

    compared = for {co, {%{added: _} = changes, _degraded}} <- outcomes, do: {co, changes}
    moved = Enum.filter(compared, fn {_co, changes} -> moved?(changes) end)

    recorded =
      for {co, {{:recorded, count}, _}} <- outcomes,
          do: "#{co.name}: no baseline; recorded its #{count} finding(s) as one"

    unverified = Enum.flat_map(outcomes, &unverified/1)
    undigested = Enum.count(compared, fn {_co, changes} -> changes.undigested > 0 end)

    lines =
      recorded ++
        report(moved, rows: true) ++
        unverified_lines(unverified) ++
        undigested_lines(undigested) ++
        if(moved == [] and unverified == [],
          do: [
            "argus: no finding moved since #{against} (#{length(compared)} checkout(s) compared)"
          ],
          else: []
        )

    %{lines: lines, moved?: moved != [], unverified: unverified}
  end

  defp unverified({co, {:error, why}}),
    do: [{co.name, "could not be analyzed: #{first_line(why)}", false}]

  defp unverified({co, {outcome, degraded}}) do
    reasons =
      case outcome do
        {:missing, path} ->
          [{"no baseline recorded at #{path}", false}]

        :stale ->
          [{"its beams are not the ones its baseline was recorded from", false}]

        {:unrecorded, _degraded} ->
          [{"no baseline, and none recorded from a degraded run", false}]

        _compared ->
          []
      end

    for {reason, degraded?} <- reasons ++ Enum.map(degraded, &{"#{&1} degraded", true}),
        do: {co.name, reason, degraded?}
  end

  defp first_line(why), do: why |> String.split("\n", parts: 2) |> hd()

  defp unverified_lines([]), do: []

  defp unverified_lines(unverified) do
    ["not verified (nothing is said of these; their findings may have moved):"] ++
      for {name, reason, _degraded?} <- unverified, do: "    ? #{name}  #{reason}"
  end

  defp undigested_lines(0), do: []

  defp undigested_lines(count) do
    [
      "note: #{count} checkout(s)' baselines predate detail digests: a finding there is " <>
        "reported added or removed, never changed, until `mix argus.corpus accept` records it whole"
    ]
  end
end
