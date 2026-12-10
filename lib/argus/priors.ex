defmodule Argus.Priors do
  @moduledoc """
  Heuristic facts: a classifier's answers to the questions bytecode cannot
  settle, as layer-3 relations.

  Some judgements an analysis needs are ones a reader makes from names —
  whether `totp_seed` is a secret, whether a module fronts a process,
  what a helper reads, whether the string a library makes an atom of is
  a pool's name or a URL's scheme. `Argus.Priors` asks those of a System-One model
  (typesafe.ai's Jev, through `Argus.Priors.Jev`) and writes the answers
  into the facts directory as `prior_*` relations, each row with the
  model's probability in thousandths. Rules read them as a positive
  premise only: a prior can add a finding marked heuristic or move a
  severity, never remove a structural row, so a run with priors reports
  everything a run without them does.

  ## Modes

  Off by default: nothing is asked and every prior relation is empty. In
  `:cached_only` mode answers come from `Argus.Priors.Cache` alone — a
  cassette imported with `mix argus.priors import` makes such a run
  deterministic and offline. In `:live` mode misses are asked of the
  oracle, which needs `TYPESAFE_API_KEY` (or an `:oracle` of your own).

      Argus.run_analyses(mods, analyses: [:exposure], priors: :live)
      Argus.run_analyses(mods, analyses: [:exposure], priors: :cached_only)

  The other options (`:oracle`, `:oracle_opts`, `:model`, `:cache_dir`,
  `:batch_size`, `:concurrency`) are `Argus.Priors.Driver.derive/3`'s,
  passed under `:priors_opts`.

  ## Questions

  Each `Argus.Priors.Question` fills one relation from the residue of one
  judgement. `questions/0` lists the built-in ones; the calibration that
  admitted each is in the module's own docs.
  """

  alias Argus.Priors.{Driver, Jev}

  @type mode :: :off | :cached_only | :live

  @typedoc """
  What asking one question cost: the subjects it was asked of, the
  requests made, and of the answers how many the cache held, how many
  the oracle was asked and how many failed, with the tokens sent.
  """
  @type stats :: %{
          subjects: non_neg_integer(),
          requests: non_neg_integer(),
          cached: non_neg_integer(),
          asked: non_neg_integer(),
          failed: non_neg_integer(),
          input_tokens: non_neg_integer()
        }

  @questions [
    Argus.Priors.Questions.PeerAnswers,
    Argus.Priors.Questions.ProcessRole,
    Argus.Priors.Questions.Reads,
    Argus.Priors.Questions.Sensitivity,
    Argus.Priors.Questions.Tooling,
    Argus.Priors.Questions.ValueSource
  ]

  @doc "The built-in questions."
  @spec questions() :: [module()]
  def questions, do: @questions

  @doc """
  Checks the priors options before any extraction, so a run that cannot
  ask fails at once rather than after the work is done.
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    priors_opts = Keyword.get(opts, :priors_opts, [])

    case Keyword.get(opts, :priors, :off) do
      :off ->
        :ok

      :cached_only ->
        :ok

      :live ->
        oracle = Keyword.get(priors_opts, :oracle, Jev)

        # Offline, a live run asks no oracle (`Argus.Graph.Priors`), so needs no key.
        if oracle == Jev and not Argus.Offline.offline?() and
             Jev.api_key(Keyword.get(priors_opts, :oracle_opts, [])) == :error do
          raise ArgumentError,
                "priors: :live asks #{inspect(oracle)}, which needs #{Jev.env_var()} " <>
                  "in the environment (or :api_key under :priors_opts' :oracle_opts); " <>
                  "use priors: :cached_only for answers already in the cache"
        end

        :ok

      other ->
        raise ArgumentError, "priors: expected :off, :cached_only or :live, got #{inspect(other)}"
    end
  end

  @doc """
  The relations every question in `questions` (default: the built-in
  ones) reads — what a caller deriving from its own facts must supply.
  """
  @spec relations_read([module()]) :: [atom()]
  def relations_read(questions \\ @questions) do
    questions |> Enum.flat_map(& &1.relations_read()) |> Enum.uniq()
  end

  @doc """
  Every question's rows from typed facts already in hand — the shape
  `Argus.Pipeline.extract/2` returns with `format: :typed`, holding at
  least `relations_read/1` — as `{%{relation => rows}, %{question => stats}}`.
  A question that yields nothing still maps to `[]`, so a consumer can
  set every prior relation, empty or not. A row holds a permille as the
  integer it is, and a function as its ID, as a producer hands its rows
  (`t:Argus.Facts.raw/0`): `Argus.Values.encode/2` spells them as text.
  """
  @spec rows(Argus.Facts.t(), keyword()) ::
          {%{atom() => [[Argus.Facts.cell()]]}, %{module() => stats()}}
  def rows(facts, opts) do
    questions = Keyword.get(opts, :questions, @questions)
    {rows, stats} = Driver.derive_all(questions, facts, opts)

    {Map.new(rows, fn {question, relation_rows} -> {question.relation(), relation_rows} end),
     stats}
  end
end
