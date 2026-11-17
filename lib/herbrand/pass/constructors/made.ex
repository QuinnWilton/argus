defmodule Herbrand.Pass.Constructors.Made do
  @moduledoc false

  # The names of what `Herbrand.Pass.Constructors` makes: the relations of
  # a constructor (its rows, those built at a level, those an input
  # gives, those only compared), the relation of a type's ids, the two
  # outputs a host reads a stop from, and a name FlowLog's text takes for
  # a variable or a column. One place, so that the rules that build a
  # relation and the statements that declare it cannot name it twice.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.FlowLog.Names

  @typedoc "A constructor: its type and its name, with what its schema says of it."
  @type constructor :: %{
          required(:type) => String.t(),
          required(:name) => String.t(),
          optional(atom()) => term()
        }

  @typedoc "The levels at which rules build each constructor's rows."
  @type builders :: %{constructor() => [non_neg_integer()]}

  @doc false
  @spec collision() :: String.t()
  def collision, do: "herbrand__collision"

  @doc false
  @spec bound() :: String.t()
  def bound, do: "herbrand__bound"

  @doc false
  @spec ids(String.t()) :: String.t()
  def ids(type), do: "#{key(type)}__ids"

  # A name FlowLog's text takes for a variable or a column.
  @doc false
  @spec variable(String.t()) :: String.t()
  def variable(name), do: if(Names.variable?(name), do: name, else: name <> "_")

  @doc false
  @spec base(constructor()) :: String.t()
  def base(%{type: type, name: name}), do: "#{key(type)}__#{name}"

  # The input that holds the rows of a constructor's values that the
  # solve's inputs hold.
  @doc false
  @spec given(constructor()) :: String.t()
  def given(constructor), do: base(constructor) <> "__given"

  # The relation that holds the terms of a constructor that rules only
  # compare: each one's id and columns, as a row of the constructor's
  # relation would hold them.
  @doc false
  @spec compared_name(constructor()) :: String.t()
  def compared_name(constructor), do: base(constructor) <> "__compared"

  # The relation that holds a constructor's rows built at `at`.
  @doc false
  @spec built(builders(), constructor(), non_neg_integer()) :: String.t()
  def built(plan_builders, constructor, at) do
    case Map.get(plan_builders, constructor, []) do
      [_one] -> base(constructor)
      _several -> "#{base(constructor)}__at#{at}"
    end
  end

  # The relation that holds a constructor's rows built at or below
  # `at`, or `nil` when none is.
  @doc false
  @spec read(builders(), constructor(), non_neg_integer()) :: String.t() | nil
  def read(plan_builders, constructor, at) do
    levels = Map.get(plan_builders, constructor, [])

    case Enum.filter(levels, &(&1 <= at)) do
      [] -> nil
      ^levels -> base(constructor)
      [first] -> built(plan_builders, constructor, first)
      below -> "#{base(constructor)}__upto#{List.last(below)}"
    end
  end

  @doc false
  @spec final(%{:builders => builders(), optional(atom()) => term()}, constructor()) ::
          String.t() | nil
  def final(plan, constructor),
    do: if(is_map_key(plan.builders, constructor), do: base(constructor))
end
