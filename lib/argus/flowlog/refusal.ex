defmodule Argus.FlowLog.Refusal do
  @moduledoc """
  What a solve answers when the program's own limits say there is no
  answer: `{:refused, refusal}`, beside `{:ok, outputs}` and `{:error,
  reason}`.

  A refusal is an answer about the facts. The same program over the
  same facts is refused the same way every time, so a refused solve is
  kept as an answered one is, where a solve that failed (an engine that
  crashed, a timeout) is tried again. Nothing a refused solve wrote is
  read.

    * `{:limitsize, relation, rows, limit}` — `relation` outgrew the
      rows its program holds it to (`limit`). A stage's budget is one:
      the stage then runs the next program of its chain
      (`Argus.StageFallback`);
    * `{:value_limit, type, rows, limit}` — the program holds more
      values of `type` than the type's `bound:`;
    * `{:value_bound, type}` — a value of `type` deeper or larger than
      the type's bound was built.
  """

  @type t ::
          {:limitsize, relation :: String.t(), rows :: non_neg_integer(),
           limit :: non_neg_integer()}
          | {:value_limit, type :: String.t(), rows :: non_neg_integer(),
             limit :: non_neg_integer()}
          | {:value_bound, type :: String.t()}

  @typedoc "What a solve answers: its outputs, a refusal, or why it failed."
  @type outcome(outputs) :: {:ok, outputs} | {:refused, t()} | {:error, term()}
end
