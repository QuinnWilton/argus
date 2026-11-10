defmodule Herbrand.Conformance.Case do
  @moduledoc """
  One case of the conformance suite: a program, its inputs, and what the
  semantics say a solve of them answers.

    * `name` — what the case shows, in a sentence; no two cases share
      one;
    * `rules` — the sentences of `docs/herbrand/semantics.md` it tests,
      by the ids the document gives them (`<a id="...">`);
    * `features` — what an engine must hold to run it;
    * `program` — FlowLog text;
    * `inputs` — every input's rows, typed, by the relation's name;
    * `expect` — what the semantics say (`t:expect/0`);
    * `pins` — by engine, an answer the engine is known to give today
      that is not the semantics' (`t:pin/0`).
  """

  alias Herbrand.Reference

  @enforce_keys [:name, :rules, :features, :program, :inputs, :expect]
  defstruct [:name, :rules, :features, :program, :inputs, :expect, pins: %{}]

  @typedoc """
  What the semantics say of the case:

    * `{:ok, rows}` — every output's rows, sorted, by the relation's
      name;
    * `{:limit, relation, limit}` — the relation outgrew its limit, and
      the solve answers no output;
    * `{:refused, kind}` — the solve refuses the inputs. An engine
      conforms by refusing, whatever it says; `kind` is what the
      reference engine says (`t:Herbrand.Reference.Error.kind/0`);
    * `{:rejected, code}` — the program has no meaning:
      `Herbrand.Check` refuses it with this code, and no engine is
      asked.
  """
  @type expect ::
          {:ok, Reference.rows()}
          | {:limit, String.t(), non_neg_integer()}
          | {:refused, atom()}
          | {:rejected, String.t()}

  @typedoc """
  What an engine answered: every output's rows, a limit reached, a
  refusal (of the program or of its inputs) with the engine's reason, or
  `:diverges` for a solve that did not end in the time it was given.
  """
  @type answer ::
          {:ok, Reference.rows()}
          | {:limit, String.t(), non_neg_integer()}
          | {:refused, term()}
          | :diverges

  @typedoc """
  A tracked defect of one engine: on this case it answers `answer`
  (`:refuses` for any refusal), which is not what the semantics say, for
  the reason `why`. A pin is held as strictly as an expectation, so an
  engine that is fixed fails its pin until the pin is removed.

  `reference`, when not empty, are options with which the reference
  engine gives the pinned answer: the defect is then one the reference
  can be asked to imitate (`overflow: :wrap`).
  """
  @type pin :: %{
          answer: answer() | :refuses,
          why: String.t(),
          reference: [Reference.option()]
        }

  @type t :: %__MODULE__{
          name: String.t(),
          rules: [String.t()],
          features: [atom()],
          program: String.t(),
          inputs: Reference.rows(),
          expect: expect(),
          pins: %{optional(atom()) => pin()}
        }
end
