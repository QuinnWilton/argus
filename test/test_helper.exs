# The graph backend's blob store is the suite's, a store of this
# checkout's own under the user's cache (`Argus.Test.Store`), never the
# machine's nor inside the working tree, where every file watcher over
# the tree took each of its writes: every graph run here, and in every
# peer (`Argus.Test.Peer`), keeps its facts and solves there.
System.put_env("ARGUS_CACHE_DIR", Argus.Test.Store.root())

# `@tag :tmp_dir` tests write under tmp/, a link into the same directory
# of the user's cache where there is no tmp/ yet (`Argus.Test.Store`).
_ = Argus.Test.Store.link_tmp()

# What earlier runs' tests left in their tmp_dirs, removed at once
# (`Argus.Test.Files.rm_tmp_dirs!/0`) rather than by ExUnit as each test
# starts, through the file server the run's tests share.
Argus.Test.Files.rm_tmp_dirs!()

# One variable sets the runs of every property (`Argus.Test.Runs`): a
# property that names no count of its own takes it from StreamData's
# default.
if runs = Argus.Test.Runs.asked(), do: Application.put_env(:stream_data, :max_runs, runs)

# Answers to the same solve are shared across the run (`Argus.Test.Memo`),
# and facts and solves kept across runs in the blob store above.
Argus.Test.Memo.start()

# The graph's store, collected once a day as a driver run collects it,
# but after the results: whether a collection is due is decided here,
# and the stamp touched, so that no driver run inside the suite starts
# one in the middle of a test. A collection reads every trace and kept
# solve it keeps, and the suite writes hundreds of thousands a day, so
# it keeps those used within the day rather than a driver's week: one
# unused for a day was written by code this checkout no longer has, and
# costs every collection after it a read. It says it is collecting and
# what it took, so the wait for it is never silent. The stores of
# checkouts whose build is gone go then too (`Argus.Test.Store`).
if Argus.Store.keep?() do
  store = Argus.Store.default()
  stamp = Path.join(store.root, "gc.stamp")
  day = 24 * 60 * 60

  due? =
    case File.stat(stamp, time: :posix) do
      {:ok, %File.Stat{mtime: mtime}} -> mtime < System.os_time(:second) - day
      {:error, _} -> true
    end

  if due? do
    File.mkdir_p!(store.root)
    File.touch!(stamp)

    ExUnit.after_suite(fn _result ->
      IO.puts(:stderr, "\nCollecting the suite's store (#{store.root}), once a day...")
      {micros, stats} = :timer.tc(fn -> Roux.Blob.gc(store, keep: day) end)

      IO.puts(
        :stderr,
        "Collected it in #{div(micros, 1_000_000)}s: removed #{stats.removed} entries " <>
          "(#{div(stats.bytes, 1_000_000)} MB), kept #{stats.kept}."
      )

      for dir <- Argus.Test.Store.prune_orphans(),
          do: IO.puts(:stderr, "Removed the store of a checkout whose build is gone: #{dir}")
    end)
  end
end

# A test of a store itself (`@tag :cache`) has nothing to test when
# ARGUS_NO_CACHE turns the stores off. The identity checks of what a key
# covers (`@tag :identity_verify`, under test/argus/graph/identity: the
# schema perturbations, the producers' closures, a module's rows
# extracted apart and together) take seconds each and only move with the
# schema, the keys or what a producer reads, so they run in CI and on
# request (`mix test --include identity_verify`), not on every edit. The
# graph's incremental≡batch gate (`@tag :parity`) solves every analysis a
# dozen times over, and the kinds fixtures' isolation check beside it
# solves each family alone: CI runs them, and so does a change to the
# graph or to a rule that reads across modules
# (`mix test --include parity`). The closed-issue corpus (`@tag :corpus`)
# clones and compiles some 160 trees of real projects, and analyzes them
# even warm for minutes: CI runs it nightly, and so does a rule change
# (`mix test --only corpus`, narrowed by `ARGUS_CORPUS_ONLY`). The built escript (`@tag :escript`) and
# the real rebar3 and gleam (`:rebar3`, `:gleam`) run in CI's escript job
# and on request: `mix test --include escript --include rebar3 --include
# gleam`.
exclude = if Argus.Store.keep?(), do: [:identity_verify], else: [:cache, :identity_verify]

# A test that solves (`@tag :flowlog`, or its `@describetag` and
# `@moduletag`) needs FlowLog engines, which argus builds with Rust
# (`Argus.FlowLog.Toolchain`). Without Rust those tests are excluded,
# said once here, and the rest of the suite still runs. A module or
# describe that mostly solves tags itself and opts the rest out
# (`flowlog: false`), which is why the filter is `flowlog: true`. CI
# installs Rust in every job that tests, so there a missing toolchain is
# an error, never a silently smaller suite.
#
# The toolchain is built here, before any test runs: its first build
# takes minutes, far past a test's timeout. Programs then run in the
# generic engine (`Argus.FlowLog.engine/2`), which needs no build, unless
# their compiled engine is installed already (`mix argus.flowlog build`
# installs argus's own). A test of compiled engines builds them itself.
exclude =
  cond do
    Argus.FlowLog.available?() ->
      case Argus.FlowLog.toolchain(progress: &IO.puts(:stderr, &1)) do
        {:ok, _toolchain} ->
          exclude

        {:error, reason} ->
          raise "building the FlowLog toolchain failed: " <> Argus.FlowLog.describe_error(reason)
      end

    System.get_env("CI") ->
      raise "the FlowLog toolchain is unavailable, and CI runs the :flowlog tests: " <>
              Argus.FlowLog.not_found_message()

    true ->
      IO.puts(
        :stderr,
        "no Rust toolchain: the :flowlog tests are excluded (#{Argus.FlowLog.not_found_message()})"
      )

      [{:flowlog, true} | exclude]
  end

# A test that runs Soufflé itself (`@tag :souffle`) holds a fixture's
# saved rows to the Soufflé installed here. Where there is none the
# fixture's rows are still what the engines are held to.
exclude = if System.find_executable("souffle"), do: exclude, else: [:souffle | exclude]

# `ARGUS_TEST_TIMINGS=N` prints the N slowest tests as they ran beside the
# others (`Argus.Test.Timings`), as CI's log does: `mix test --slowest`
# measures another run, one test at a time with no timeout.
formatters =
  if System.get_env("ARGUS_TEST_TIMINGS"),
    do: [ExUnit.CLIFormatter, Argus.Test.Timings],
    else: [ExUnit.CLIFormatter]

# A test's own program (some forty across the suite) solves a handful of
# rows, so its engine is built unoptimized, about three times faster
# (`Argus.FlowLog.Program.profile/1`); argus's own programs are built as
# they ship. `ARGUS_FLOWLOG_BUILD_PROFILE=release` builds them all
# optimized.
if System.get_env("ARGUS_FLOWLOG_BUILD_PROFILE", "") == "",
  do: System.put_env("ARGUS_FLOWLOG_BUILD_PROFILE", "quick")

# A test's own program builds its engine on first use. Builds asked for
# while another runs are built together after it (`Argus.FlowLog.Builder`),
# but on a cold cache a test may still wait out others' builds before its
# own, minutes past ExUnit's minute. Built once, an engine is kept for as
# long as its program does not change, and a warm run builds nothing.
timeout = if Argus.FlowLog.available?(), do: 1_200_000, else: 60_000

# `:toolchains` compiles the kinds fixtures with another Erlang and Elixir
# than the suite runs on, through asdf (`test/kinds/toolchain_test.exs`):
# `mix test --only toolchains`, where both are installed.
#
# `:scenarios_full` checks every combination of every scenario class's
# shape knobs, where an ordinary run checks a slice by its seed
# (`test/kinds/scenarios_test.exs`): `mix test --include scenarios_full`.
# `:mutation` changes the rules one at a time and reports what no test
# notices (`test/mutation/rule_mutation_test.exs`); it is a report, run
# with `ARGUS_MUTATE=<analysis> mix test --only mutation`.
ExUnit.start(
  exclude: [
    :parity,
    :corpus,
    :escript,
    :rebar3,
    :gleam,
    :toolchains,
    :mutation,
    :scenarios_full | exclude
  ],
  formatters: formatters,
  timeout: timeout
)
