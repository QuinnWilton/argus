defmodule Herbrand.Pass.Constructors.Context do
  @moduledoc false

  # What every rule of one program is lowered against: the program's
  # types and relations, each relation's level and recursion
  # (`Herbrand.Pass.Constructors.Levels`), and how ids are computed. One
  # rule adds to it only the relations made for its own negated and
  # counted atoms.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Typing
  alias Herbrand.Values.Schema

  @enforce_keys [:schema, :relations, :typing, :level, :recursive, :limits, :salt, :bits]
  defstruct [
    :schema,
    :relations,
    :typing,
    :level,
    :recursive,
    :limits,
    :salt,
    :bits,
    apart: :every
  ]

  @typedoc """
  The context:

    * `schema`, `relations`, `typing` — the program's types, its
      relations by name in lower case, and what a rule's variables are
      typed against;
    * `level`, `recursive` — each relation an output depends on with
      its level, and each relation in a recursion with its recursion;
    * `limits` — the relations held to a limit of rows;
    * `salt`, `bits` — how ids are computed
      (`t:Herbrand.Values.id_option/0`);
    * `apart` — the constructors whose values are built ahead of their
      rule where they can be (`Herbrand.Pass.Constructors.Hoist`):
      every one, or those some recursion takes apart.
  """
  @type t :: %__MODULE__{
          schema: Schema.t(),
          relations: %{String.t() => IR.Relation.t()},
          typing: Typing.ctx(),
          level: %{String.t() => non_neg_integer()},
          recursive: %{String.t() => non_neg_integer()},
          limits: %{String.t() => true},
          salt: non_neg_integer(),
          bits: 1..64,
          apart: :every | MapSet.t(Schema.constructor())
        }

  @doc false
  @spec limited?(t(), Schema.constructor()) :: boolean()
  def limited?(%__MODULE__{schema: schema}, constructor),
    do: Schema.bound(schema, constructor.type) != nil

  # The recursion a relation is in, or `nil`. A name the pass has made
  # for a constructor is in none.
  @doc false
  @spec recursion(t(), term()) :: non_neg_integer() | nil
  def recursion(%__MODULE__{recursive: recursive}, relation) when is_binary(relation),
    do: recursive[key(relation)]

  def recursion(%__MODULE__{}, _constructor), do: nil

  # The context with a relation the pass has made for a rule.
  @doc false
  @spec declare(t(), IR.Relation.t()) :: t()
  def declare(%__MODULE__{relations: relations, typing: typing} = ctx, %IR.Relation{} = made) do
    %{
      ctx
      | relations: Map.put(relations, key(made.name), made),
        typing: %{typing | relations: Map.put(typing.relations, key(made.name), made.fields)}
    }
  end
end
