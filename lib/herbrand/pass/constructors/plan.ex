defmodule Herbrand.Pass.Constructors.Plan do
  @moduledoc false

  # What the pass knows of a whole program before it writes a statement:
  # every statement lowered, and from those which levels build each
  # constructor's rows, which constructors an input gives, which terms
  # are only compared, and which types count their values. The lowered
  # program's statements (`Herbrand.Pass.Constructors.Statements`) and
  # its boundary are read off it.

  alias Herbrand.IR
  alias Herbrand.Pass.Constructors.Lowering
  alias Herbrand.Pass.Constructors.Made
  alias Herbrand.Values.Schema

  @enforce_keys [
    :flat,
    :written,
    :schema,
    :relations,
    :live,
    :limits,
    :salt,
    :bits,
    :lowered,
    :builders,
    :given,
    :compared,
    :collide,
    :checked?,
    :counts,
    :uncounted,
    :joined,
    :counted
  ]
  defstruct @enforce_keys

  @typedoc """
  The plan:

    * `flat`, `written` — the program, each term resolved to its union,
      and the name each relation was written under where a pass before
      this one renamed it;
    * `schema`, `relations`, `live`, `limits` — the program's types,
      its relations by name in lower case, those an output depends on,
      and those held to a limit of rows;
    * `salt`, `bits` — how ids are computed
      (`t:Herbrand.Values.id_option/0`);
    * `lowered` — each statement's place in the program with what takes
      it (`t:Herbrand.Pass.Constructors.Lowering.entry/0`);
    * `builders` — the levels at which each constructor's rows are
      built: by a rule, by a fact, or given by an input (level 0);
    * `given` — the constructors whose given rows the solve reads;
    * `compared` — the constructors a rule writes a term of that it
      only compares and that has rows to be held apart from, and
      whether a rule compares two such terms with each other;
    * `collide` — the constructors whose rows the solve itself holds to
      one row for each id;
    * `checked?` — whether the given values are checked ahead of the
      solve (`t:Herbrand.Values.given_option/0`);
    * `counts`, `uncounted` — the types whose values the solve counts
      against their `bound:`, each with it, and those it leaves to
      whoever gives it its values;
    * `joined` — the relations a rule in a recursion reads its own
      values back from, each with the type it is counted against;
    * `counted` — the type each relation held to a type's `bound:`
      counts, by the relation's name in lower case.
  """
  @type t :: %__MODULE__{
          flat: IR.Program.t(),
          written: %{String.t() => String.t()},
          schema: Schema.t(),
          relations: %{String.t() => IR.Relation.t()},
          live: %{String.t() => true},
          limits: %{String.t() => true},
          salt: non_neg_integer(),
          bits: 1..64,
          lowered: [{non_neg_integer(), [Lowering.entry()]}],
          builders: Made.builders(),
          given: [Schema.constructor()],
          compared: %{Schema.constructor() => boolean()},
          collide: %{Schema.constructor() => true},
          checked?: boolean(),
          counts: %{String.t() => non_neg_integer()},
          uncounted: %{String.t() => non_neg_integer()},
          joined: [{String.t(), String.t()}],
          counted: %{String.t() => String.t()}
        }
end
