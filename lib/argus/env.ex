defmodule Argus.Env do
  # Every variable argus reads, in the order the table lists them: the
  # key it is asked by here, its name, who sets it, and what it does.
  @variables [
    {:home, "ARGUS_HOME", :user,
     "The directory everything argus keeps between runs goes under, and its runs' " <>
       "scratch files. Default: `$XDG_CACHE_HOME/argus`, else `~/.cache/argus`."},
    {:xdg_cache_home, "XDG_CACHE_HOME", :user,
     "Where a user's caches go, as the XDG base directory specification has it: " <>
       "read only for `ARGUS_HOME`'s default."},
    {:cache_dir, "ARGUS_CACHE_DIR", :user,
     "The blob store's directory: the facts, the solves and the traces that find " <>
       "them again. Default: `store` under `ARGUS_HOME`."},
    {:no_cache, "ARGUS_NO_CACHE", :user,
     "Set to anything but `0` or `false`, nothing outlives a run: a temporary store, " <>
       "and no manifest."},
    {:offline, "ARGUS_OFFLINE", :user,
     "Set to anything but `0` or `false`, argus fetches nothing: no prebuilt " <>
       "toolchain, no prior."},
    {:flowlog_dir, "ARGUS_FLOWLOG_DIR", :user,
     "The engine toolchain's directory: the tool, the engines, their logs and " <>
       "argus's rules as files. Default: `flowlog` under `ARGUS_HOME`."},
    {:cargo, "ARGUS_CARGO", :user,
     "The `cargo` that builds the toolchain, where it is not on `PATH` or in " <>
       "`~/.cargo/bin`."},
    {:flowlog_engine, "ARGUS_FLOWLOG_ENGINE", :user,
     "`generic` or `compiled`, to run every program in one kind of engine. " <>
       "Default: a compiled engine where one is installed, else the generic one."},
    {:flowlog_prebuilt, "ARGUS_FLOWLOG_PREBUILT", :user,
     "`0` never fetches a prebuilt toolchain: it is built from source or absent."},
    {:flowlog_workers, "ARGUS_FLOWLOG_WORKERS", :user,
     "The worker threads of one solve. Default: the schedulers, at most four."},
    {:flowlog_engines, "ARGUS_FLOWLOG_ENGINES", :user,
     "How many engines a session keeps running between solves."},
    {:flowlog_build_jobs, "ARGUS_FLOWLOG_BUILD_JOBS", :user,
     "The jobs of a toolchain build. Default: the cores, held to the memory a job takes."},
    {:flowlog_build_profile, "ARGUS_FLOWLOG_BUILD_PROFILE", :maintainer,
     "`quick` builds compiled engines unoptimized, which the test suite does. " <>
       "Default: `release`."},
    {:flowlog_target, "ARGUS_FLOWLOG_TARGET", :maintainer,
     "The Rust target a toolchain is built for, when a release bundles one for " <>
       "another machine. Default: the host's."},
    {:priors_dir, "ARGUS_PRIORS_DIR", :user,
     "Where the answers to priors' questions are kept. Default: `priors` under " <>
       "`ARGUS_HOME`."},
    {:typesafe_api_key, "TYPESAFE_API_KEY", :user,
     "The key of the service the priors ask, where `priors:` asks it."},
    {:corpus_dir, "ARGUS_CORPUS_DIR", :maintainer,
     "Where the corpus's checkouts are kept. Default: `corpus` under `ARGUS_HOME`."},
    {:corpus_only, "ARGUS_CORPUS_ONLY", :maintainer,
     "The corpus pairs to run, by issue (`redix#334`), separated by commas."},
    {:corpus_sets, "ARGUS_CORPUS_SETS", :maintainer,
     "A file of further checkouts for `mix argus.corpus diff`."},
    {:corpus_jobs, "ARGUS_CORPUS_JOBS", :maintainer,
     "How many checkouts the corpus analyzes side by side. Default: the schedulers, " <>
       "at most four."},
    {:roux_path, "ARGUS_ROUX_PATH", :maintainer,
     "A checkout of roux to build argus against, in place of the released package " <>
       "(`mix.exs` reads it)."}
  ]

  @keys Enum.map(@variables, &elem(&1, 0))

  rows = fn audience ->
    for {_key, name, ^audience, doc} <- @variables, into: "" do
      "| `#{name}` | #{doc} |\n"
    end
  end

  @moduledoc """
  The environment variables argus reads, each read here and nowhere
  else (a test holds `lib` to it).

  ## For anyone who runs argus

  | Variable | What it does |
  |---|---|
  #{rows.(:user)}
  ## For work on argus itself

  | Variable | What it does |
  |---|---|
  #{rows.(:maintainer)}
  The test suite reads variables of its own (`ARGUS_PROPERTY_RUNS`,
  `ARGUS_TEST_STORE` and the rest), which `AGENTS.md` and the suite's
  support modules describe: nothing under `lib` reads one.
  """

  @typedoc "A variable, by the key it is asked for here."
  @type key ::
          unquote(Enum.reduce(Enum.reverse(@keys), fn key, acc -> {:|, [], [key, acc]} end))

  @doc """
  The variable's value, or `nil` where it is unset or empty.

      iex> Argus.Env.get(:typesafe_api_key) in [nil, System.get_env("TYPESAFE_API_KEY")]
      true
  """
  @spec get(key()) :: String.t() | nil
  def get(key) when key in @keys do
    case System.get_env(name(key)) do
      "" -> nil
      value -> value
    end
  end

  @doc """
  Whether a variable that switches something on is set: to anything but
  `0` or `false`.
  """
  @spec set?(key()) :: boolean()
  def set?(key) when key in @keys, do: get(key) not in [nil, "0", "false"]

  @doc "The variable as a whole number above zero, or `nil` where it is unset or is none."
  @spec positive(key()) :: pos_integer() | nil
  def positive(key) when key in @keys do
    case Integer.parse(get(key) || "") do
      {count, ""} when count > 0 -> count
      _ -> nil
    end
  end

  @doc "Sets the variable for this VM and the programs it starts."
  @spec put(key(), String.t()) :: :ok
  def put(key, value) when key in @keys and is_binary(value),
    do: System.put_env(name(key), value)

  @doc """
  The variable's name, as a message names it.

      iex> Argus.Env.name(:cache_dir)
      "ARGUS_CACHE_DIR"
  """
  @spec name(key()) :: String.t()
  for {key, name, _audience, _doc} <- @variables do
    def name(unquote(key)), do: unquote(name)
  end

  @doc "Every variable: its key, its name, whom it is for and what it does."
  @spec variables() :: [{key(), String.t(), :user | :maintainer, String.t()}]
  def variables, do: @variables
end
