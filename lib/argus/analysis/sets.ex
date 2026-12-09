defmodule Argus.Analysis.Sets do
  @moduledoc false

  # The concern vocabulary and the named sets of analyses a selection
  # (`Argus.Findings.run/2`'s `:analyses`, expanded by
  # `Argus.Analysis.Selection`) names.
  #
  # An analysis answers "what goes wrong". Mechanism (rpc vs
  # GenServer.call), phase (init vs terminate) and proximity (export vs
  # request-direct) are columns on a relation, never separate analyses; a
  # defect has one owner, and every built-in analysis is named after the
  # concern it owns.
  #
  # A set names analyses a caller runs together: `:all` (every built-in
  # but `:coverage`, which measures the extractor pipeline rather than the
  # analyzed code), `:default` (what the `:argus` compiler runs without configuration),
  # `:security`, `:effects` and `:otp` (everything else). A selection is a
  # set or a list of concern names and sets; a name that is not a built-in
  # is an unknown analysis. `:default` brings an analysis module of
  # argus's own besides, which is no built-in (`modules/1`).
  #
  # `Argus.Analysis` delegates `sets/0` and `set/1` here.

  alias Argus.Analysis.Catalog

  @doc """
  The named sets of analyses `Argus.run_analyses/2` accepts in place of a
  list: `:all` (every built-in but `:coverage`, which measures the
  extractor pipeline rather than the code), `:default` (what the `:argus`
  compiler runs without configuration), `:security`, `:effects` and `:otp` (everything
  else).
  """
  @spec sets() :: %{atom() => [atom()]}
  def sets do
    all = Catalog.names() -- [:coverage]
    security = Enum.filter([:unsafe_input, :exposure], &(&1 in all))
    effects = Enum.filter([:effects], &(&1 in all))

    %{
      all: all,
      default: Enum.filter(default_set(), &(&1 in all)),
      security: security,
      effects: effects,
      otp: all -- (security ++ effects)
    }
  end

  # What the `:argus` compiler runs unconfigured: the OTP concerns whose findings are
  # structural and low-noise enough to report on every compile. effects,
  # ets, blocking and the security concerns are asked for by name.
  # unsafe_input stays out: a sink a request reaches is worth a compile's
  # attention, but its atom creation no request reaches — reported where
  # a caller's input reaches it, 113 rows over the evaluation programs
  # (four apps, the Phoenix stack, OTP kernel, stdlib and mnesia) where
  # "reachable from an export" was 261 — is still mostly library API
  # doing what it is for (erl_scan, a generator, a cache naming its
  # processes), with a few real finds among it (a dependency's vulnerable
  # tesla adapter, an Ecto type casting any string to an atom). races
  # is here because its rows are few and real: over the closed-issue
  # corpus and four large programs, one registry race (tesla's), ETS
  # races in postgrex, hammer, ztlp and blockster and OTP's own mnesia
  # internals, Mnesia races in blockster and ztlp — each a read deciding
  # a write another process can interleave.
  defp default_set do
    [
      :startup,
      :coupling,
      :shutdown,
      :structure,
      :races,
      :failure,
      :mailbox
    ]
  end

  @doc """
  The analysis modules of argus's own a set brings besides its members,
  each standing for its default names as a package's analysis module
  does (`Argus.Analysis.Selection`). They are no built-in: they read the
  project as well as its beams. `:default` brings the design review
  (`Argus.Design.Analysis`), whose default kinds were found to state
  nothing untrue of the projects it was checked against.
  """
  @spec modules(atom()) :: [module()]
  def modules(:default), do: [Argus.Design.Analysis]
  def modules(_set), do: []

  @doc "The analyses in a named set: `{:ok, names}` or `:error`."
  @spec set(atom()) :: {:ok, [atom()]} | :error
  def set(name) when is_atom(name), do: Map.fetch(sets(), name)
end
