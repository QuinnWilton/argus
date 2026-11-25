defmodule Herbrand.Pass.Constructors.Lowering do
  @moduledoc false

  # One rule or fact part way through being lowered: the names it has
  # given out, each variable's type where it matters, the id of each
  # term it has taken apart or built, and what it adds to the body, to
  # the heads and to the program.
  #
  # The fields fall in three groups by who writes them. Every part of
  # the pass gives out names and types. The terms
  # (`Herbrand.Pass.Constructors.Term`) write what a value needs said
  # beside it: literals, heads, facts, bounds. The rule
  # (`Herbrand.Pass.Constructors.Rule`) writes what its tests make: the
  # relations of its negated and counted atoms, and which of its
  # comparisons hold terms apart.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Pass.Constructors.Context
  alias Herbrand.Values.Schema

  @enforce_keys [:rule, :fact?, :helpers, :ctx]
  defstruct [
    :rule,
    :fact?,
    :helpers,
    :ctx,
    taken: [],
    types: %{},
    memo: %{},
    extra: [],
    pending: [],
    heads: [],
    joined: [],
    bounds: [],
    strict?: false,
    over?: false,
    lengths: %{},
    facts: [],
    made: [],
    compared: [],
    mutual: [],
    apart: []
  ]

  @typedoc """
  What takes a statement's place, constructor relations still named by
  what they hold (`{:read | :build | :built | :compare, constructor}`)
  until the plan knows which levels build what:

    * `{:keep, statement}` — a statement as it is, or one made whole;
    * `{:rule, level, rule}` — a rule, with its head's level;
    * `{:hoisted, level, rule}` — a rule that builds a value ahead of
      the rule that holds it, at the level of the atom that binds it;
    * `{:built, constructor, row}` — a fact of a constructor's relation;
    * `{:compared, constructor, row}` — a term of constants that is
      only compared, as a row of its constructor's;
    * `{:mutual, constructor}` — a rule compares two terms of the
      constructor with each other;
    * `{:reached, type}` — a fact states a list past its type's bound;
    * `{:held, relation}` — a rule left out was a rule of a relation
      held to a limit, which keeps one that derives nothing.
  """
  @type entry ::
          {:keep, IR.statement()}
          | {:rule | :hoisted, non_neg_integer(), IR.Rule.t()}
          | {:built | :compared, Schema.constructor(), [IR.expr()]}
          | {:mutual, Schema.constructor()}
          | {:reached, String.t()}
          | {:held, String.t()}

  @typedoc "A list the rule builds of a type that bounds its length: the variable that holds its length (`:always` past the bound), the bound, and the type."
  @type bound :: {String.t() | :always, non_neg_integer(), String.t()}

  @typedoc """
  The state:

    * `rule`, `ctx` — the rule as it was handed over (`nil` for a
      fact, which has no variable), and what it is lowered against;
    * `fact?` — whether there is no body to hold: a term of constants
      is then stated, and never built where a body holds;
    * `taken`, `types` — the names given out, and each variable's type;
    * `memo` — the id of each term taken apart or built: a variable, or
      a constant's number;
    * `pending` — what must be said beside the columns of the term
      being laid out, until its atom is written;
    * `extra` — literals added to the body, last first;
    * `heads`, `joined` — the constructor rows the rule derives beside
      its own, and those a rule of their own derives and this one
      reads back, last first;
    * `facts` — the constructor rows that are facts, last first;
    * `bounds`, `lengths`, `strict?`, `over?` — the bounded lists the
      rule builds, the lengths it knows by the variable that holds the
      list, whether the head's computed values are computed in the body,
      and whether the rule would build a list past its bound;
    * `made`, `helpers` — the relations made for negated and counted
      atoms with their rules, last first, and how many the program has;
    * `compared`, `mutual`, `apart` — the terms only compared (the
      constructor, the id, the columns), the constructors of two terms
      compared with each other, and the comparisons that do either.
  """
  @type t :: %__MODULE__{
          rule: IR.Rule.t() | nil,
          fact?: boolean(),
          helpers: non_neg_integer(),
          ctx: Context.t(),
          taken: [String.t()],
          types: %{String.t() => IR.type()},
          memo: %{IR.expr() => IR.expr()},
          extra: [IR.literal()],
          pending: [IR.literal()],
          heads: [IR.Atom.t()],
          joined: [IR.Atom.t()],
          bounds: [bound()],
          strict?: boolean(),
          over?: boolean(),
          lengths: %{String.t() => non_neg_integer()},
          facts: [entry()],
          made: [entry()],
          compared: [{Schema.constructor(), IR.expr(), [IR.expr()]}],
          mutual: [Schema.constructor()],
          apart: [IR.Compare.t()]
        }

  # The state a rule's lowering starts from: `helpers` is how many
  # relations the program's rules before it made.
  @doc false
  @spec rule(IR.Rule.t(), non_neg_integer(), Context.t()) :: t()
  def rule(%IR.Rule{} = rule, helpers, %Context{} = ctx),
    do: %__MODULE__{rule: rule, fact?: rule.body == [], helpers: helpers, ctx: ctx}

  # The state a fact's lowering starts from. A fact makes no relation.
  @doc false
  @spec fact(Context.t()) :: t()
  def fact(%Context{} = ctx), do: %__MODULE__{rule: nil, fact?: true, helpers: 0, ctx: ctx}

  # A name of the rule's own, which nothing in it has.
  @doc false
  @spec fresh(t(), String.t()) :: {String.t(), t()}
  def fresh(%__MODULE__{} = state, stem) do
    name = Pass.fresh(stem, state.rule, state.taken)
    {name, %{state | taken: [name | state.taken]}}
  end

  # A variable's type, where nothing has said it yet.
  @doc false
  @spec put_type(t(), String.t(), IR.type()) :: t()
  def put_type(%__MODULE__{} = state, name, type),
    do: %{state | types: Map.put_new(state.types, name, type)}

  # A rule the pass leaves out was still a rule of its head's relation,
  # and a relation is held to its limit when a rule derives it: the
  # relation keeps one, which derives nothing.
  @doc false
  @spec held(term(), %{String.t() => true}) :: [entry()]
  def held(relation, limits) when is_binary(relation),
    do: if(is_map_key(limits, key(relation)), do: [{:held, relation}], else: [])

  def held(_constructor, _limits), do: []
end
