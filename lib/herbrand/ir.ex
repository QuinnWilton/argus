defmodule Herbrand.IR do
  @moduledoc """
  A Datalog program as written, as plain data.

  A `Herbrand.IR.Program` holds the program's statements in source order:
  relation declarations, type declarations, rules, facts, directives,
  components and their instantiations. Components stay components and
  relation references stay as spelled (`runs.walk.reaches`); nothing is
  instantiated or resolved here. `Herbrand.Program` does that.

  ## Units and whole programs

  One file or one rule module is a unit: its statements may hold
  `Herbrand.IR.Include`, and its atoms may name their arguments by field
  (`t:arguments/0`). A whole program holds neither: `Herbrand.Link` (for
  modules) and `Herbrand.Dl.Parser` (for files) splice each included unit
  in place, and the linker puts every named argument at its field's
  position. `Herbrand.FlowLog.Emit` writes whole programs only.

  ## Layout does not reach the IR

  The IR holds no source position and no comment, so two programs that
  differ only in layout or comments are equal terms. Positions and doc
  comments live beside the program, in tables keyed by a node's `t:id/0`:
  its path from the program's root. A path is a property of the tree's
  shape, so it is as stable as the program itself.

    * `[3]` is the fourth top-level statement;
    * `[3, 0]` is the first statement of the component at `[3]`;
    * `[3, {:head, 1}]` is the second head of the rule at `[3]`;
    * `[3, {:body, 2}]` is its third body literal, and
      `[3, {:body, 2}, {:alt, 0}, {:body, 1}]` the second literal of the
      first alternative of the disjunction there;
    * `[3, {:bind, 0}]` is the rule that the first binding of the
      instance at `[3]` stands for (`Herbrand.IR.Init`).

  ## Normal forms

  A few spellings that mean the same are one term:

    * a rule body is a conjunction, and a disjunction is one literal of it
      (`Herbrand.IR.Or`), so `h :- a ; b.` and `h :- (a ; b).` are equal;
    * a parenthesized conjunction inside a body is spliced into the
      conjunction around it;
    * `number` and `int32`, `symbol` and `string`, `float` and `f32`,
      `unsigned` and `uint32` are one type each;
    * an integer is its value whether written in decimal or hexadecimal,
      and a string is its value whether quoted or raw;
    * arithmetic is a tree, so parentheses that repeat the operators'
      precedence are not kept.

  ## Stability

  Documented, not promised: the structs here are the language as data,
  and gain fields as it gains features. While Herbrand is 0.x a minor
  release may change it; a caller pins `~> 0.1.0` (see `Herbrand`, "What
  is promised").
  """

  @typedoc """
  A node's path from the program's root: statement indexes (through
  components), then steps into a rule's heads and body, or to the rule
  a binding of an instance stands for.
  """
  @type id :: [non_neg_integer() | {:head | :body | :alt | :bind, non_neg_integer()}]

  @typedoc "A primitive column type, by FlowLog's canonical name."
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
  A type as a declaration names it: a primitive, a declared type by name
  (possibly dotted, for a component instance's), or a tuple of named fields
  written in place.

  Two more forms stand only as the whole type of a top-level
  `Herbrand.IR.TypeDecl`, and are named everywhere else: a union of
  constructors, each with named, typed fields (`{:union, constructors}`),
  and a list of elements of one type (`{:list, element, max}`, where
  `max` bounds the list's length or is `nil` for no bound). Either may
  name itself, directly or through other types.
  """
  @type type ::
          primitive()
          | {:named, String.t()}
          | {:tuple, [{String.t(), type()}]}
          | {:union, [{String.t(), [{String.t(), type()}]}]}
          | {:list, type(), max :: integer() | nil}

  @typedoc """
  A column's type: a plain type, a lattice keeping the least or greatest
  value, or a witness: a value carried with the relation's lattice
  value, from the row that gave it.
  """
  @type column_type :: type() | {:min, type()} | {:max, type()} | {:witness, type()}

  @typedoc "How an input relation may change between solves."
  @type mode :: :mutable | :static | :append

  @typedoc "An arithmetic operator."
  @type arith_op ::
          :add | :sub | :mul | :div | :mod | :pow | :band | :bor | :bxor | :bshl | :bshr | :bshru

  @typedoc "A comparison operator. `:eq` binds as well as tests."
  @type compare_op :: :eq | :ne | :lt | :le | :gt | :ge

  @typedoc "An aggregate operator."
  @type aggregate_op :: :count | :sum | :min | :max | :mean

  @typedoc "A value expression."
  @type expr ::
          __MODULE__.Var.t()
          | __MODULE__.Wildcard.t()
          | __MODULE__.Int.t()
          | __MODULE__.Str.t()
          | __MODULE__.Float.t()
          | __MODULE__.Bool.t()
          | __MODULE__.BinOp.t()
          | __MODULE__.Call.t()
          | __MODULE__.Tuple.t()
          | __MODULE__.Construct.t()
          | __MODULE__.Cons.t()
          | __MODULE__.Nil.t()
          | __MODULE__.Cast.t()
          | __MODULE__.Aggregate.t()

  @typedoc """
  The arguments of an atom or a fact: one per column, in the relation's
  order, or named by field. Among named arguments a field left out is a
  wildcard, so `{:named, []}` reads no column at all.
  """
  @type arguments :: [expr()] | {:named, [{String.t(), expr()}]}

  @typedoc "One literal of a rule body."
  @type literal ::
          __MODULE__.Atom.t()
          | __MODULE__.Not.t()
          | __MODULE__.StringConstraint.t()
          | __MODULE__.Compare.t()
          | __MODULE__.Or.t()

  @typedoc "A statement of a program or of a component's body."
  @type statement ::
          __MODULE__.Relation.t()
          | __MODULE__.TypeDecl.t()
          | __MODULE__.Rule.t()
          | __MODULE__.Fact.t()
          | __MODULE__.Input.t()
          | __MODULE__.Output.t()
          | __MODULE__.Limit.t()
          | __MODULE__.Component.t()
          | __MODULE__.Init.t()
          | __MODULE__.Include.t()

  defmodule Program do
    @moduledoc """
    Statements in source order: a whole program, every include spliced in,
    or one unit (a file or a rule module), which may hold
    `Herbrand.IR.Include`.
    """
    @enforce_keys [:statements]
    defstruct [:statements]
    @type t :: %__MODULE__{statements: [Herbrand.IR.statement()]}
  end

  defmodule Span do
    @moduledoc "Where a node starts in the source: a file, and a one-based line and column."
    @enforce_keys [:file, :line, :column]
    defstruct [:file, :line, :column]
    @type t :: %__MODULE__{file: Path.t(), line: pos_integer(), column: pos_integer()}
  end

  defmodule Field do
    @moduledoc "One named, typed column of a relation."
    @enforce_keys [:name, :type]
    defstruct [:name, :type]
    @type t :: %__MODULE__{name: String.t(), type: Herbrand.IR.column_type()}
  end

  defmodule Relation do
    @moduledoc """
    A relation declaration (`.decl`). `mode` is how an input relation may
    change, or `nil` when the declaration does not say. `library` says
    the relation is declared for programs other than the project's own,
    so that no program of the project reading it is not a fault and its
    columns' types are not the project's alone to change; FlowLog's text
    has no word for it. `shared` says the relation is declared once for
    the program that derives it and for the programs that read what
    that one wrote: in a program that derives it, it is as any derived
    relation, and in one that does not, the linker makes it an input
    (`Herbrand.Link`). `prefer` names the columns a preference groups
    the relation's rows by (`[]` for one group of them all), or is `nil`
    for a relation that keeps every row: among the rows of one group,
    the relation holds those of the earliest tier that derives any
    (`Herbrand.IR.Rule`); FlowLog's text has no word for it. `inline`
    says the relation is never computed: a rule that reads it means
    what it would with the relation's rules written in its place
    (`Herbrand.Pass.Inline`); FlowLog's text has no word for it either.
    `demand` names a relation of the same scope and the columns that are
    its key, or is `nil`: the relation is derived only for the keys the
    demand relation holds, which is every rule and fact of it read with
    the demand relation's atom in its body, over the head's values in
    those columns (`Herbrand.Pass.Demand`); FlowLog's text has no word
    for it. `private` says the relation is its module's alone: where
    rule modules are linked it is named with its module, and a
    statement of another module that names it is refused
    (`Herbrand.Link`); FlowLog's text has no word for it.
    """
    @enforce_keys [:name, :fields]
    defstruct [
      :name,
      :fields,
      mode: nil,
      library: false,
      shared: false,
      prefer: nil,
      inline: false,
      demand: nil,
      private: false
    ]

    @type t :: %__MODULE__{
            name: String.t(),
            fields: [Herbrand.IR.Field.t()],
            mode: Herbrand.IR.mode() | nil,
            library: boolean(),
            shared: boolean(),
            prefer: [String.t()] | nil,
            inline: boolean(),
            demand: {relation :: String.t(), columns :: [String.t()]} | nil,
            private: boolean()
          }
  end

  defmodule TypeDecl do
    @moduledoc """
    A type declaration (`.type`): an alias (`=`), which names a tuple type
    or stands for another type, or a subtype (`<:`), which is distinct to a
    type checker and the same at run time. An alias of a union or of a
    list declares that type: its name is the type's own, and two such
    declarations are two types whatever they hold. FlowLog's text spells
    neither (`Herbrand.Pass.Constructors`).

    `bound` is how many distinct values of a union or list type a solve
    may build, or `nil` for any number: a solve that builds more
    answers that the bound was reached, as one does that builds a list
    longer than its type's `max` (`t:Herbrand.IR.type/0`).

    `members` makes a subtype of `symbol` a closed one: the strings a
    program may write where the type is held (`Herbrand.Check`,
    `H0505`) and an input may be given there
    (`Herbrand.Values.Closed`), or `nil` for a type that takes any. It
    is a matter of the checker and of where rows are given: in a solve
    the type is a `symbol`, and FlowLog's text has no word for its
    members.

    A type parameter (`kind: :param`) is a type a component leaves to
    whoever instantiates it (`Herbrand.IR.Init`): `type` is the type an
    instance that gives none holds it at, or `nil` where every instance
    must give one. It stands in a component alone, and an instance
    holds it as an alias of the type it was given.

    `made_by` makes a subtype a sealed one: the relations whose rules
    may read a value as the type with `as` or write a constant of it in
    a head, each by its name, or `nil` for a type any rule may. A
    sealed type's values are an input's, a fact's, or made by a rule of
    one of those relations (`Herbrand.Check`, `H0507`). It is the
    checker's alone too.
    """
    @enforce_keys [:name, :kind, :type]
    defstruct [:name, :kind, :type, bound: nil, members: nil, made_by: nil]

    @type t :: %__MODULE__{
            name: String.t(),
            kind: :alias | :subtype | :param,
            type: Herbrand.IR.type() | nil,
            bound: integer() | nil,
            members: [String.t()] | nil,
            made_by: [String.t()] | nil
          }
  end

  defmodule Rule do
    @moduledoc """
    A rule: one or more heads, each derived from the body, a conjunction of
    literals. `derives_input` says the rule derives rows of an input
    relation on purpose; FlowLog's text has no word for it. `tier` is
    the rule's place in the preference of the relations it derives
    (`Herbrand.IR.Relation`): a row of a later tier stands only where no
    earlier tier derives a row of its group. It is 0, the earliest,
    unless the rule says.
    """
    @enforce_keys [:heads, :body]
    defstruct [:heads, :body, derives_input: false, tier: 0]

    @type t :: %__MODULE__{
            heads: [Herbrand.IR.Atom.t(), ...],
            body: [Herbrand.IR.literal(), ...],
            derives_input: boolean(),
            tier: non_neg_integer()
          }
  end

  defmodule Fact do
    @moduledoc "A ground fact: a relation and the constants of one row."
    @enforce_keys [:relation, :args]
    defstruct [:relation, :args]
    @type t :: %__MODULE__{relation: String.t(), args: Herbrand.IR.arguments()}
  end

  defmodule Include do
    @moduledoc """
    Another unit's statements, to be spliced in here: a rule module by
    name (in a module's IR), or a file by its path as spelled, relative to
    the including file (in a file's IR). A unit reached a second time is
    not spliced again.
    """
    @enforce_keys [:unit]
    defstruct [:unit]
    @type t :: %__MODULE__{unit: module() | Path.t()}
  end

  defmodule Input do
    @moduledoc "An `.input` directive, with its parameters in the order written."
    @enforce_keys [:relation]
    defstruct [:relation, params: []]
    @type t :: %__MODULE__{relation: String.t(), params: [{String.t(), String.t()}]}
  end

  defmodule Output do
    @moduledoc "An `.output` directive, with its parameters (`filename`) in the order written."
    @enforce_keys [:relation]
    defstruct [:relation, params: []]
    @type t :: %__MODULE__{relation: String.t(), params: [{String.t(), String.t()}]}
  end

  defmodule Limit do
    @moduledoc "A `.limitsize` directive: a solve stops as the relation outgrows `rows`."
    @enforce_keys [:relation, :rows]
    defstruct [:relation, :rows]
    @type t :: %__MODULE__{relation: String.t(), rows: non_neg_integer()}
  end

  defmodule Component do
    @moduledoc """
    A component (`.comp`): statements instantiated under a name by an
    `Herbrand.IR.Init`. `parent` names the one component it inherits, whose
    statements come before its own.
    """
    @enforce_keys [:name, :body]
    defstruct [:name, :body, parent: nil]

    @type t :: %__MODULE__{
            name: String.t(),
            parent: String.t() | nil,
            body: [Herbrand.IR.statement()]
          }
  end

  defmodule Init do
    @moduledoc """
    An instantiation (`.init name = Component`), at the top level or in a
    component. `bindings` gives members of the component to relations of
    the scope the instance is made in, each as the member's name and the
    relation's as spelled: `{"edge", "calls"}` on an instance `walk`
    means the rule `walk.edge(from, to) :- calls(from, to)`, with a
    variable for each of the member's columns, named as the column is.
    `types` gives the component's type parameters
    (`Herbrand.IR.TypeDecl`) types of that scope, each as the
    parameter's name and the type. FlowLog's text has no word for
    either.
    """
    @enforce_keys [:name, :component]
    defstruct [:name, :component, bindings: [], types: []]

    @type t :: %__MODULE__{
            name: String.t(),
            component: String.t(),
            bindings: [{member :: String.t(), relation :: String.t()}],
            types: [{parameter :: String.t(), Herbrand.IR.type()}]
          }
  end

  defmodule Atom do
    @moduledoc """
    A relation applied to arguments: a rule's head, or a positive literal of
    its body. `relation` is the reference as spelled, dotted for a member of
    a component instance. A head's arguments are any expressions; a body
    atom's are variables, constants and wildcards.
    """
    @enforce_keys [:relation, :args]
    defstruct [:relation, :args]
    @type t :: %__MODULE__{relation: String.t(), args: Herbrand.IR.arguments()}
  end

  defmodule Not do
    @moduledoc "A negated atom or a negated string constraint."
    @enforce_keys [:literal]
    defstruct [:literal]

    @type t :: %__MODULE__{
            literal: Herbrand.IR.Atom.t() | Herbrand.IR.StringConstraint.t()
          }
  end

  defmodule StringConstraint do
    @moduledoc """
    A string test, in FlowLog's order: `left` is what is looked for (the
    regular expression the whole string matches, or the part it
    contains) and `right` the text. The surface writes the text first:
    `matches?(text, pattern)`, `contains?(text, part)`.
    """
    @enforce_keys [:op, :left, :right]
    defstruct [:op, :left, :right]

    @type t :: %__MODULE__{
            op: :match | :contains,
            left: Herbrand.IR.expr(),
            right: Herbrand.IR.expr()
          }
  end

  defmodule Compare do
    @moduledoc """
    A comparison of two expressions. With `:eq` it also binds: a variable or
    tuple pattern on one side takes the other side's value.

    `argument` is set where the equality is an atom's computed argument,
    written out (`level_xp(l + 1, next)` as `level_xp(value, next)` and
    `value = l + 1`), and is the argument as its author wrote it (`"l +
    1"`): the left is the variable that stands in the atom, and a fault
    of the equality's types is reported as the argument's.
    """
    @enforce_keys [:op, :left, :right]
    defstruct [:op, :left, :right, argument: nil]

    @type t :: %__MODULE__{
            op: Herbrand.IR.compare_op(),
            left: Herbrand.IR.expr(),
            right: Herbrand.IR.expr(),
            argument: String.t() | nil
          }
  end

  defmodule Or do
    @moduledoc "A disjunction: two or more alternatives, each a conjunction of literals."
    @enforce_keys [:alternatives]
    defstruct [:alternatives]
    @type t :: %__MODULE__{alternatives: [[Herbrand.IR.literal(), ...], ...]}
  end

  defmodule Var do
    @moduledoc "A variable, by name (a Doop-style `?` prefix is part of the name)."
    @enforce_keys [:name]
    defstruct [:name]
    @type t :: %__MODULE__{name: String.t()}
  end

  defmodule Wildcard do
    @moduledoc "The placeholder `_`: an atom argument or tuple component nothing reads."
    defstruct []
    @type t :: %__MODULE__{}
  end

  defmodule Int do
    @moduledoc "An integer constant."
    @enforce_keys [:value]
    defstruct [:value]
    @type t :: %__MODULE__{value: integer()}
  end

  defmodule Str do
    @moduledoc "A string constant, by its value (escapes decoded)."
    @enforce_keys [:value]
    defstruct [:value]
    @type t :: %__MODULE__{value: String.t()}
  end

  defmodule Float do
    @moduledoc """
    A floating-point constant, kept as its decimal spelling so that no
    digit is lost between the source and the engine.
    """
    @enforce_keys [:text]
    defstruct [:text]
    @type t :: %__MODULE__{text: String.t()}
  end

  defmodule Bool do
    @moduledoc "A boolean constant (`True` or `False`)."
    @enforce_keys [:value]
    defstruct [:value]
    @type t :: %__MODULE__{value: boolean()}
  end

  defmodule BinOp do
    @moduledoc "Arithmetic on two expressions."
    @enforce_keys [:op, :left, :right]
    defstruct [:op, :left, :right]

    @type t :: %__MODULE__{
            op: Herbrand.IR.arith_op(),
            left: Herbrand.IR.expr(),
            right: Herbrand.IR.expr()
          }
  end

  defmodule Call do
    @moduledoc "A function applied to values (`cat`, `to_string`, `strlen`, an external function)."
    @enforce_keys [:name, :args]
    defstruct [:name, :args]
    @type t :: %__MODULE__{name: String.t(), args: [Herbrand.IR.expr()]}
  end

  defmodule Tuple do
    @moduledoc """
    A tuple: built from values in a head or an expression, or a pattern
    taking a tuple apart on one side of `=` (where `_` skips a component).
    """
    @enforce_keys [:elements]
    defstruct [:elements]
    @type t :: %__MODULE__{elements: [Herbrand.IR.expr(), ...]}
  end

  defmodule Construct do
    @moduledoc """
    A value of a union type: one of the type's constructors, by name, and
    a value for each of its fields in the order they are declared. In a
    head it is built from values; on one side of `=`, as an atom's
    argument or inside another term it may be a pattern, where `_` skips
    a field.

    A term is written without its union: `type` is `nil`. Two unions may
    declare a constructor of one name, and a term that names one is of
    the union its place asks for: the column it stands in, the field of
    the term around it, the other side of its comparison. Where a name
    is declared twice, `type` is that union's name once the program is
    read (`Herbrand.Values.Resolve`), so that nothing after reads the
    name alone.
    """
    @enforce_keys [:constructor, :args]
    defstruct [:constructor, :args, type: nil]

    @type t :: %__MODULE__{
            constructor: String.t(),
            args: [Herbrand.IR.expr()],
            type: String.t() | nil
          }
  end

  defmodule Cons do
    @moduledoc "A list that is not empty: its first element and the list of the rest."
    @enforce_keys [:head, :tail]
    defstruct [:head, :tail]
    @type t :: %__MODULE__{head: Herbrand.IR.expr(), tail: Herbrand.IR.expr()}
  end

  defmodule Nil do
    @moduledoc "The empty list, of whichever list type its place asks."
    defstruct []
    @type t :: %__MODULE__{}
  end

  defmodule Cast do
    @moduledoc "An explicit cast (`as(value, Type)`), which a type checker reads and a solve does not."
    @enforce_keys [:expr, :type]
    defstruct [:expr, :type]
    @type t :: %__MODULE__{expr: Herbrand.IR.expr(), type: Herbrand.IR.type()}
  end

  defmodule Aggregate do
    @moduledoc """
    A value computed over the matches of a body: `count`, which takes no
    target, or `sum`, `min`, `max`, `mean` of a target expression.
    """
    @enforce_keys [:op, :body]
    defstruct [:op, :body, target: nil]

    @type t :: %__MODULE__{
            op: Herbrand.IR.aggregate_op(),
            target: Herbrand.IR.expr() | nil,
            body: [Herbrand.IR.literal(), ...]
          }
  end

  @primitives [
    :symbol,
    :int8,
    :int16,
    :int32,
    :int64,
    :uint8,
    :uint16,
    :uint32,
    :uint64,
    :f32,
    :f64,
    :bool,
    :id128
  ]

  @doc "Every primitive type."
  @spec primitives() :: [primitive(), ...]
  def primitives, do: @primitives

  # Every struct of the IR, for `shape/0`. `Herbrand.LinkTest` holds the
  # list to the modules there are.
  @structs [
    Program,
    Span,
    Field,
    Relation,
    TypeDecl,
    Rule,
    Fact,
    Include,
    Input,
    Output,
    Limit,
    Component,
    Init,
    Atom,
    Not,
    StringConstraint,
    Compare,
    Or,
    Var,
    Wildcard,
    Int,
    Str,
    Float,
    Bool,
    BinOp,
    Call,
    Tuple,
    Construct,
    Cons,
    Nil,
    Cast,
    Aggregate
  ]

  @shape :crypto.hash(
           :sha256,
           :erlang.term_to_binary(
             for struct <- @structs do
               {struct, struct.__struct__() |> Map.keys() |> Enum.sort()}
             end
           )
         )

  @doc """
  A digest of the fields of every struct of the IR, as this build of
  Herbrand declares them.

  A rule module keeps its statements as these structs, made when it was
  compiled, and keeps this digest with them (`__herbrand__(:shape)`). A
  module whose digest is another's was compiled against another IR: a
  struct of it may lack a field this build reads, so the linker refuses
  it and says to recompile (`Herbrand.Link.Error`, `:stale`) where the
  first pass to read the field would raise a `KeyError`.
  """
  @spec shape() :: binary()
  def shape, do: @shape

  @doc "The struct modules `shape/0` is of."
  @spec structs() :: [module(), ...]
  def structs, do: @structs

  @doc """
  The relation references of a body's literals, in order, with how each is
  read: every atom, negated or not, including those inside disjunctions and
  aggregates.
  """
  @spec body_references([literal()]) :: [{:positive | :negative | :aggregate, String.t()}]
  def body_references(literals) do
    literals |> Enum.reduce([], &literal_references(&1, :positive, &2)) |> Enum.reverse()
  end

  defp literal_references(%Atom{relation: relation, args: args}, how, acc) do
    args |> values() |> Enum.reduce([{how, relation} | acc], &expr_references/2)
  end

  defp literal_references(%Not{literal: %Atom{} = atom}, :positive, acc),
    do: literal_references(atom, :negative, acc)

  defp literal_references(%Not{literal: literal}, how, acc),
    do: literal_references(literal, how, acc)

  defp literal_references(%StringConstraint{left: left, right: right}, _how, acc),
    do: expr_references(right, expr_references(left, acc))

  defp literal_references(%Compare{left: left, right: right}, _how, acc),
    do: expr_references(right, expr_references(left, acc))

  defp literal_references(%Or{alternatives: alternatives}, how, acc) do
    Enum.reduce(alternatives, acc, fn literals, acc ->
      Enum.reduce(literals, acc, &literal_references(&1, how, &2))
    end)
  end

  @doc """
  The relation references of the aggregates that stand in heads'
  arguments, in order: `degree(x, count : { edge(x, _) })` reads `edge`,
  which no literal of the body does.
  """
  @spec head_references([Atom.t()]) :: [{:aggregate, String.t()}]
  def head_references(heads) do
    heads
    |> Enum.flat_map(fn %Atom{args: args} -> values(args) end)
    |> Enum.reduce([], &expr_references/2)
    |> Enum.reverse()
  end

  @doc """
  Whether an expression is a value term: a union value, a list cell or
  the empty list, at its top.
  """
  @spec term?(expr()) :: boolean()
  def term?(%Construct{}), do: true
  def term?(%Cons{}), do: true
  def term?(%Nil{}), do: true
  def term?(_other), do: false

  @doc """
  An expression's immediate parts that are expressions themselves, in
  the order written: an operator's operands, a call's arguments, a
  tuple's or a term's components. An aggregate has none here: its body
  is literals.
  """
  @spec parts(expr()) :: [expr()]
  def parts(%BinOp{left: left, right: right}), do: [left, right]
  def parts(%Call{args: args}), do: args
  def parts(%Tuple{elements: elements}), do: elements
  def parts(%Construct{args: args}), do: args
  def parts(%Cons{head: head, tail: tail}), do: [head, tail]
  def parts(%Cast{expr: inner}), do: [inner]
  def parts(_leaf), do: []

  @doc """
  The expression with each of its immediate parts (`parts/1`) replaced
  by what `fun` makes of it.
  """
  @spec map_parts(expr(), (expr() -> expr())) :: expr()
  def map_parts(%BinOp{left: left, right: right} = op, fun),
    do: %{op | left: fun.(left), right: fun.(right)}

  def map_parts(%Call{args: args} = call, fun), do: %{call | args: Enum.map(args, fun)}

  def map_parts(%Tuple{elements: elements} = tuple, fun),
    do: %{tuple | elements: Enum.map(elements, fun)}

  def map_parts(%Construct{args: args} = term, fun), do: %{term | args: Enum.map(args, fun)}

  def map_parts(%Cons{head: head, tail: tail} = cell, fun),
    do: %{cell | head: fun.(head), tail: fun.(tail)}

  def map_parts(%Cast{expr: inner} = cast, fun), do: %{cast | expr: fun.(inner)}
  def map_parts(leaf, _fun), do: leaf

  @doc "A value with `parts` in the place of its own (`parts/1`), in their order."
  @spec put_parts(expr(), [expr()]) :: expr()
  def put_parts(%BinOp{} = op, [left, right]), do: %{op | left: left, right: right}
  def put_parts(%Call{} = call, args), do: %{call | args: args}
  def put_parts(%Tuple{} = tuple, elements), do: %{tuple | elements: elements}
  def put_parts(%Construct{} = term, args), do: %{term | args: args}
  def put_parts(%Cons{} = cell, [head, tail]), do: %{cell | head: head, tail: tail}
  def put_parts(%Cast{} = cast, [inner]), do: %{cast | expr: inner}
  def put_parts(leaf, []), do: leaf

  @doc """
  Every variable a value, a literal, an atom or a list of them names,
  each as often as it is named and in the order written, an
  aggregate's own among them.
  """
  @spec variables(expr() | literal() | Atom.t() | [expr() | literal() | Atom.t()]) ::
          [String.t()]
  def variables(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &variables/1)
  def variables(%Var{name: name}), do: [name]

  def variables(%Aggregate{target: target, body: body}),
    do: if(target, do: variables(target), else: []) ++ variables(body)

  def variables(node), do: node |> inner() |> variables()

  @doc """
  The variables a value, a literal, an atom or a list of them names
  outside any aggregate (`variables/1`, less what an aggregate names
  for itself).
  """
  @spec outer_variables(expr() | literal() | Atom.t() | [expr() | literal() | Atom.t()]) ::
          [String.t()]
  def outer_variables(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &outer_variables/1)
  def outer_variables(%Var{name: name}), do: [name]
  def outer_variables(%Aggregate{}), do: []
  def outer_variables(node), do: node |> inner() |> outer_variables()

  # What a literal or a value holds that may name a variable.
  defp inner(%Atom{args: args}), do: values(args)
  defp inner(%Not{literal: literal}), do: [literal]
  defp inner(%Or{alternatives: alternatives}), do: Enum.concat(alternatives)

  defp inner(%struct{left: left, right: right}) when struct in [Compare, StringConstraint],
    do: [left, right]

  defp inner(value), do: parts(value)

  @doc """
  The type a column holds: a lattice or witness column's is the type it
  merges or carries.
  """
  @spec column_type(type() | {:min | :max | :witness, type()}) :: type()
  def column_type({kind, type}) when kind in [:min, :max, :witness], do: type
  def column_type(type), do: type

  @doc "Whether a value term stands anywhere in an expression, aggregates' bodies apart."
  @spec holds_term?(expr()) :: boolean()
  def holds_term?(expr), do: term?(expr) or Enum.any?(parts(expr), &holds_term?/1)

  @doc "The argument expressions of an atom or a fact, named or not, in the order written."
  @spec values(arguments()) :: [expr()]
  def values({:named, named}), do: Enum.map(named, &elem(&1, 1))
  def values(args) when is_list(args), do: args

  defp expr_references(%Aggregate{target: target, body: body}, acc) do
    acc = if target, do: expr_references(target, acc), else: acc
    Enum.reduce(body, acc, &literal_references(&1, :aggregate, &2))
  end

  defp expr_references(%BinOp{left: left, right: right}, acc),
    do: expr_references(right, expr_references(left, acc))

  defp expr_references(%Call{args: args}, acc), do: Enum.reduce(args, acc, &expr_references/2)

  defp expr_references(%Tuple{elements: elements}, acc),
    do: Enum.reduce(elements, acc, &expr_references/2)

  defp expr_references(%Construct{args: args}, acc),
    do: Enum.reduce(args, acc, &expr_references/2)

  defp expr_references(%Cons{head: head, tail: tail}, acc),
    do: expr_references(tail, expr_references(head, acc))

  defp expr_references(%Nil{}, acc), do: acc
  defp expr_references(%Cast{expr: expr}, acc), do: expr_references(expr, acc)
  defp expr_references(%Var{}, acc), do: acc
  defp expr_references(%Wildcard{}, acc), do: acc
  defp expr_references(%Int{}, acc), do: acc
  defp expr_references(%Str{}, acc), do: acc
  defp expr_references(%Float{}, acc), do: acc
  defp expr_references(%Bool{}, acc), do: acc
end
