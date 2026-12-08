defmodule Herbrand.Vocabulary do
  @moduledoc """
  The words of the rule language, as data: every statement and the
  options it takes, every primitive type, operator, aggregate, string
  test and built-in function, and the other words a statement is read
  by.

  One table, and three readers. The statement macros (`Herbrand.Rules`)
  take their statements, options, primitive types and operators from
  it, so a word is in the language exactly when it is here, and an
  option a statement does not take is refused with the ones it does
  (`unknown_options/2`). The checker (`Herbrand.Check.Types`) takes the
  built-in functions and their types from it. And the test of the
  reference (`docs/herbrand/reference.md`) reads it for what the
  reference must name, so a word added here with no mention there
  fails.

  It is for tools too: an editor that completes a statement's options,
  a formatter (`locals_without_parens/0`), a linter of a project's own.

  What a word means is not here: `Herbrand.Rules` says how each is
  written, and `docs/herbrand/semantics.md` what a program means.

  ## Stability

  Documented, not promised: the table follows the language, and a
  release that adds to the language adds to it.
  """

  @typedoc """
  A statement macro: its name, the numbers of arguments it is written
  with, and how it is written.
  """
  @type statement :: %{name: atom(), arities: [arity(), ...], written: String.t()}

  @typedoc """
  An option: its name, what takes it (a statement's name, or a form
  inside one: `:use` for `use Herbrand.Rules`, `:type_parameter` for a
  component's `type name`, `:prefer` for a relation's preference,
  `:list` for a list type, `:aggregate` for `sum`, `mean`, `min` and
  `max` over a body, `:program` for `use Herbrand.Program`), and how it is
  written.
  """
  @type option :: %{name: atom(), of: atom(), written: String.t()}

  @typedoc """
  A word a statement is read by that is neither a statement, an option,
  an operator nor a function: where it stands (in a type, among a
  body's literals, or in an expression) and how it is written.
  """
  @type form :: %{word: atom(), in: :type | :literal | :expression, written: String.t()}

  @typedoc "A primitive type as the program holds it (`t:Herbrand.IR.type/0`)."
  @type primitive ::
          :symbol
          | :int8
          | :int16
          | :int32
          | :int64
          | :uint8
          | :uint16
          | :uint32
          | :uint64
          | :f32
          | :f64
          | :bool
          | :id128

  @typedoc """
  A built-in function's types: the types each argument may have, in
  order, or `:variadic` with the types every one of one argument or
  more may have; and the type of its value.
  """
  @type signature ::
          {[[primitive(), ...]], primitive()} | {:variadic, [primitive(), ...], primitive()}

  @typedoc """
  A function whose value has its arguments' one type: the types they
  may have, and how many there are (`nil` for two or more).
  """
  @type own_type :: {[primitive(), ...], pos_integer() | nil}

  @statements [
    %{name: :include, arities: [1], written: "include Some.Module"},
    %{name: :type, arities: [1, 2], written: "type name :: type"},
    %{name: :relation, arities: [1, 2], written: "relation name(field: type, ...)"},
    %{name: :input, arities: [1, 2], written: "input name(field: type, ...)"},
    %{name: :output, arities: [1, 2], written: "output name"},
    %{name: :limit, arities: [2], written: "limit name, rows"},
    %{name: :rule, arities: [2, 3], written: "rule head do ... end"},
    %{name: :fact, arities: [1], written: "fact name(value, ...)"},
    %{name: :facts, arities: [1], written: "facts name: [{value, ...}, ...]"},
    %{name: :component, arities: [2, 3], written: "component Name do ... end"},
    %{name: :instance, arities: [1, 2], written: "instance name = Component"}
  ]

  @options [
    %{name: :library, of: :use, written: "library: true"},
    %{name: :bound, of: :type, written: "bound: n"},
    %{name: :made_by, of: :type, written: "made_by: [relation, ...]"},
    %{name: :default, of: :type_parameter, written: "default: type"},
    %{name: :max, of: :list, written: "list(type, max: n)"},
    %{name: :library, of: :relation, written: "library: true"},
    %{name: :shared, of: :relation, written: "shared: true"},
    %{name: :inline, of: :relation, written: "inline: true"},
    %{name: :private, of: :relation, written: "private: true"},
    %{name: :prefer, of: :relation, written: "prefer: [by: [:column, ...]]"},
    %{name: :demand, of: :relation, written: "demand: [:column, ...]"},
    %{name: :by, of: :prefer, written: "by: [:column, ...]"},
    %{name: :library, of: :input, written: "library: true"},
    %{name: :file, of: :output, written: ~s(file: "name")},
    %{name: :derives_input, of: :rule, written: "derives_input: true"},
    %{name: :tier, of: :rule, written: "tier: n"},
    %{name: :extends, of: :component, written: "extends: Parent"},
    %{name: :over, of: :aggregate, written: "over: atom(...) and ..."},
    %{name: :entry, of: :program, written: "entry: Some.Rules"},
    %{name: :name, of: :program, written: ~s(name: "text")},
    %{name: :interface, of: :program, written: "interface: false"},
    %{name: :complete, of: :program, written: "complete: false"},
    %{name: :lints, of: :program, written: "lints: [Some.Lint, ...]"}
  ]

  @forms [
    %{word: :record, in: :type, written: "record(field: type, ...)"},
    %{word: :subtype, in: :type, written: "subtype(type)"},
    %{word: :one_of, in: :type, written: ~s[one_of("member", ...)]},
    %{word: :list, in: :type, written: "list(type)"},
    %{word: :min, in: :type, written: "min(type)"},
    %{word: :max, in: :type, written: "max(type)"},
    %{word: :witness, in: :type, written: "witness(type)"},
    %{word: :and, in: :literal, written: "a and b"},
    %{word: :or, in: :literal, written: "a or b"},
    %{word: :not, in: :literal, written: "not atom(...)"},
    %{word: :!, in: :literal, written: "!atom(...)"},
    %{word: :count, in: :expression, written: "count(atom(...) and ...)"},
    %{word: :as, in: :expression, written: "as(value, type)"},
    %{word: :bnot, in: :expression, written: "bnot(a)"},
    %{word: :<>, in: :expression, written: "a <> b"},
    %{word: :@, in: :expression, written: "@name"}
  ]

  @primitives %{
    symbol: :symbol,
    string: :symbol,
    number: :int32,
    int8: :int8,
    int16: :int16,
    int32: :int32,
    int64: :int64,
    uint8: :uint8,
    uint16: :uint16,
    uint32: :uint32,
    unsigned: :uint32,
    uint64: :uint64,
    float: :f32,
    f32: :f32,
    f64: :f64,
    bool: :bool,
    id128: :id128
  }

  @comparisons %{:= => :eq, :== => :eq, :!= => :ne, :< => :lt, :<= => :le, :> => :gt, :>= => :ge}

  @arithmetic %{
    :+ => :add,
    :- => :sub,
    :* => :mul,
    :/ => :div,
    :** => :pow,
    :&&& => :band,
    :||| => :bor,
    :<<< => :bshl,
    :>>> => :bshr
  }

  # Arithmetic that Elixir spells as a function of two values, and the
  # bit operators by FlowLog's words and by Elixir's.
  @arithmetic_functions %{
    div: :div,
    rem: :mod,
    band: :band,
    bor: :bor,
    bxor: :bxor,
    bshl: :bshl,
    bshr: :bshr,
    bshru: :bshru,
    bsl: :bshl,
    bsr: :bshr
  }

  @aggregates %{sum: :sum, mean: :mean, min: :min, max: :max}

  # The string tests, each written with the text it is asked of first, as
  # `String.contains?/2` is. The IR holds FlowLog's order: what is looked
  # for, then the text.
  @string_tests %{matches?: :match, contains?: :contains}

  @integer_types [:int8, :int16, :int32, :int64, :uint8, :uint16, :uint32, :uint64]
  @numbers @integer_types ++ [:f32, :f64]
  @numeric_or_bool @numbers ++ [:bool]

  # `hash` and `hash128` take one argument or more. There is a
  # conversion to each integer type, named for it.
  @functions %{
    "strlen" => {[[:symbol]], :int32},
    "substr" => {[[:symbol], [:int32], [:int32]], :symbol},
    "to_string" => {[@numeric_or_bool], :symbol},
    "to_number" => {[[:symbol]], :int32},
    "to_float" => {[[:symbol | @numbers]], :f64},
    "trunc" => {[[:f32, :f64]], :int32},
    "to_int8" => {[@integer_types], :int8},
    "to_int16" => {[@integer_types], :int16},
    "to_int32" => {[@integer_types], :int32},
    "to_int64" => {[@integer_types], :int64},
    "to_uint8" => {[@integer_types], :uint8},
    "to_uint16" => {[@integer_types], :uint16},
    "to_uint32" => {[@integer_types], :uint32},
    "to_uint64" => {[@integer_types], :uint64},
    "cat" => {[[:symbol], [:symbol]], :symbol},
    "hash" => {:variadic, [:symbol | @numeric_or_bool], :uint64},
    "hash128" => {:variadic, [:symbol, :id128 | @numeric_or_bool], :id128},
    "id_with" => {[[:id128], @integer_types, @integer_types], :id128},
    "id_low" => {[[:id128]], :uint64}
  }

  @own_type_functions %{
    "min" => {@numbers, nil},
    "max" => {@numbers, nil},
    "range" => {@integer_types, 2}
  }

  @doc """
  The statement macros, in the order `Herbrand.Rules` describes them.

      iex> for statement <- Herbrand.Vocabulary.statements(), do: statement.name
      [:include, :type, :relation, :input, :output, :limit, :rule, :fact, :facts, :component, :instance]
  """
  @spec statements() :: [statement()]
  def statements, do: @statements

  @doc """
  The statement macros as the `locals_without_parens` a formatter needs
  to leave them without parentheses.
  """
  @spec locals_without_parens() :: keyword(arity())
  def locals_without_parens do
    for %{name: name, arities: arities} <- @statements, arity <- arities, do: {name, arity}
  end

  @doc "Every option of the language, each with what takes it."
  @spec options() :: [option()]
  def options, do: @options

  @doc """
  The options `owner` takes: a statement's name, or one of the forms
  `t:option/0` lists. A statement with none answers none.

      iex> for option <- Herbrand.Vocabulary.options(:rule), do: option.written
      ["derives_input: true", "tier: n"]

      iex> Herbrand.Vocabulary.options(:limit)
      []
  """
  @spec options(atom()) :: [option()]
  def options(owner) when is_atom(owner), do: Enum.filter(@options, &(&1.of == owner))

  @doc """
  The keys of `given` that are no option of `owner`, in the order they
  are given: what a statement refuses, with `options/1` to say what it
  takes.

      iex> Herbrand.Vocabulary.unknown_options(:relation, private: true, mode: :mutable)
      [:mode]
  """
  @spec unknown_options(atom(), keyword()) :: [atom()]
  def unknown_options(owner, given) when is_atom(owner) and is_list(given) do
    known = for option <- options(owner), do: option.name
    Enum.uniq(Keyword.keys(given)) -- known
  end

  @doc """
  The other words a statement is read by: the forms of a type, the
  words that join a body's literals, and the expressions that are
  neither an operator nor a function.
  """
  @spec forms() :: [form()]
  def forms, do: @forms

  @doc """
  The primitive types by the names a column is declared with: `number`
  is `int32`, `string` is `symbol`.
  """
  @spec primitives() :: %{atom() => primitive()}
  def primitives, do: @primitives

  @doc "The comparisons, each as a rule writes it, with the IR's name for it."
  @spec comparisons() :: %{atom() => atom()}
  def comparisons, do: @comparisons

  @doc "The arithmetic and bit operators written between two values."
  @spec arithmetic() :: %{atom() => atom()}
  def arithmetic, do: @arithmetic

  @doc """
  The arithmetic and bit operations written as a function of two
  values: division and remainder, and the bit operations by FlowLog's
  words and by Elixir's.
  """
  @spec arithmetic_functions() :: %{atom() => atom()}
  def arithmetic_functions, do: @arithmetic_functions

  @doc "The aggregates that take `over:` (`count` takes its body alone)."
  @spec aggregates() :: %{atom() => atom()}
  def aggregates, do: @aggregates

  @doc "The string tests: literals of a body, each with the text it is asked of first."
  @spec string_tests() :: %{atom() => atom()}
  def string_tests, do: @string_tests

  @doc """
  The built-in functions and their types, by name.

      iex> Herbrand.Vocabulary.functions()["strlen"]
      {[[:symbol]], :int32}
  """
  @spec functions() :: %{String.t() => signature()}
  def functions, do: @functions

  @doc """
  The functions whose value has their arguments' one type (`min` and
  `max` of two values or more, `range`).
  """
  @spec own_type_functions() :: %{String.t() => own_type()}
  def own_type_functions, do: @own_type_functions
end
