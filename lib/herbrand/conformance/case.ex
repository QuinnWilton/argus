defmodule Herbrand.Conformance.Case do
  @moduledoc """
  One case of the conformance suite: a program, its inputs, and what the
  semantics say a solve of them answers.

    * `name` — what the case shows, in a sentence; no two cases share
      one;
    * `rules` — the sentences of `docs/herbrand/semantics.md` it tests,
      by the ids the document gives them (`<a id="...">`);
    * `features` — what an engine must hold to run it;
    * `program` — FlowLog text, or, for what the text does not spell at
      all (union values and lists), the rule module that is the program
      (`Herbrand.Rules`);
    * `marks` — what the program says that FlowLog's text does not
      spell (`t:marks/0`), put on the parsed program;
    * `inputs` — every input's rows, typed, by the relation's name;
    * `expect` — what the semantics say (`t:expect/0`);
    * `pins` — by engine, an answer the engine is known to give today
      that is not the semantics' (`t:pin/0`). A case of the suite has
      none: an engine's test puts its own on the case it judges
      (`Herbrand.Conformance`, "A known defect is data").

  Documented, not promised, as `Herbrand.Conformance` is.
  """

  alias Herbrand.Reference

  @enforce_keys [:name, :rules, :features, :program, :inputs, :expect]
  defstruct [:name, :rules, :features, :program, :inputs, :expect, pins: %{}, marks: []]

  @typedoc """
  The features of a program that its text cannot say, by relation as
  the text declares it:

    * `prefer:` — the columns each relation's preference groups by;
    * `tiers:` — the tier of each of a relation's rules, in the order
      the rules are written (rules of the relation alone);
    * `witness:` — the columns of each relation that are witnesses;
    * `inline:` — the relations that are inline;
    * `binds:` — by instance, as its `.init` names it, the members it
      gives relations, each with the relation;
    * `params:` — by component, the types it declares that are type
      parameters: `:default` for one an instance may leave out, which
      is then the type the text declares, and `:open` for one every
      instance gives;
    * `types:` — by instance, the type parameters it gives types, each
      with the type;
    * `demand:` — by relation, its demand relation and the columns that
      are its key.
  """
  @type marks :: [
          prefer: %{String.t() => [String.t()]},
          tiers: %{String.t() => [non_neg_integer()]},
          witness: %{String.t() => [String.t()]},
          inline: [String.t()],
          binds: %{String.t() => [{String.t(), String.t()}]},
          params: %{String.t() => %{String.t() => :default | :open}},
          types: %{String.t() => [{String.t(), Herbrand.IR.type()}]},
          demand: %{String.t() => {String.t(), [String.t()]}}
        ]

  @typedoc """
  What the semantics say of the case:

    * `{:ok, rows}` — every output's rows, sorted, by the relation's
      name;
    * `{:limit, relation, limit}` — the relation outgrew its limit, and
      the solve answers no output;
    * `{:bound, type}` — a rule would build a list of the type past its
      bound, or the solve builds more values of the type than its
      limit, and the solve answers no output;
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
          | {:bound, String.t()}
          | {:refused, atom()}
          | {:rejected, String.t()}

  @typedoc """
  What an engine answered: every output's rows, a limit reached, a
  bound reached, a refusal (of the program or of its inputs) with the engine's reason, or
  `:diverges` for a solve that did not end in the time it was given.
  """
  @type answer ::
          {:ok, Reference.rows()}
          | {:limit, String.t(), non_neg_integer()}
          | {:bound, String.t()}
          | {:refused, term()}
          | :diverges

  @typedoc """
  A tracked defect of one engine: on this case it answers `answer`
  (`:refuses` for any refusal), which is not what the semantics say, for
  the reason `why`. A pin is held as strictly as an expectation, so an
  engine that is fixed fails its pin until the pin is removed.
  """
  @type pin :: %{answer: answer() | :refuses, why: String.t()}

  @type t :: %__MODULE__{
          name: String.t(),
          rules: [String.t()],
          features: [atom()],
          program: String.t() | module(),
          inputs: Reference.rows(),
          expect: expect(),
          pins: %{optional(atom()) => pin()},
          marks: marks()
        }
end
