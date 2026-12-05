defmodule Argus.Specs.Memo do
  @moduledoc false

  # A run's memo of the specs it has read: the handle an extractor is
  # given as `installed_specs` (`t:Argus.Extractor.module_data/0`) and
  # hands to `Argus.Specs.installed/2`, so that a module's specs are read
  # once for a run however many call sites ask.
  #
  # An extractor passes the handle on and reads nothing of it. The
  # pipeline makes one for a run and closes it (`new/1`, `close/1`).

  alias Argus.Specs.Source

  @enforce_keys [:table, :source]
  defstruct [:table, :source]

  @typedoc "A memo: the table it keeps what was read in, and where the specs are read from."
  @type t :: %__MODULE__{table: :ets.tid(), source: Source.t() | nil}

  @typedoc """
  What stands for a memo where specs are asked for: a memo, or the bare
  table of one, which a caller that keeps its own table hands over.
  """
  @type context :: t() | :ets.tid()

  @doc "A memo for a run that reads specs from `source` (the code path without one)."
  @spec new(Source.t() | nil) :: t()
  def new(source) do
    %__MODULE__{
      table: :ets.new(:argus_extraction_memo, [:set, :public, read_concurrency: true]),
      source: source
    }
  end

  @spec table(context()) :: :ets.tid()
  def table(%__MODULE__{table: table}), do: table
  def table(table), do: table

  @spec close(context()) :: true
  def close(memo), do: :ets.delete(table(memo))

  @spec source(context()) :: Source.t() | nil
  def source(%__MODULE__{source: source}), do: source

  # Keep accepting the ETS contexts used by direct Specs callers.
  def source(table) do
    case :ets.lookup(table, :specs_source) do
      [{:specs_source, source}] -> source
      [] -> nil
    end
  end
end
