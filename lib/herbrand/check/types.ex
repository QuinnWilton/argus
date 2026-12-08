defmodule Herbrand.Check.Types do
  @moduledoc false

  # The type check of one rewritten rule (`Herbrand.Check.Normal`) or one
  # fact against the program's declarations, as FlowLog makes it.
  #
  # A value's type is a primitive, a tuple of types, or the kind of a
  # constant no context has given a width yet (`:int_lit`, `:float_lit`).
  # An integer constant fits any integer type, and takes the width of the
  # column, comparison or argument it is written in, which it must fit.
  #
  # Two integer types meet at the narrowest type that holds every value
  # of both (`holding/2`), where a rule computes with them or compares
  # them: the operands of an arithmetic operator, the sides of a
  # comparison, the values `min` and `max` choose among. A value of an
  # integer type fills a head's column of a type that holds all of its
  # type's values, and `as` names it one. No value is lost in any of
  # them, so none is asked for; the elaboration writes each out
  # (`Herbrand.Elaborate`). Nothing else converts: an atom's column
  # binds or tests a variable at its own type, a function takes what
  # its table says, an integer and a float do not mix, and a narrower
  # type is reached by a function that may have no value (`to_int8`).
  #
  # The check runs twice over a rule, as FlowLog's does:
  #
  #   * by structure, where a named tuple type is the tuple it names;
  #   * by name, where two named tuple types of one structure are two
  #     types, and a subtype is its parent's but not the reverse.
  #
  # ## Nominal subtypes
  #
  # `type func_id :: subtype(symbol)` is a `symbol` to the first pass and a
  # type of its own to the second, which holds FlowLog's rules:
  #
  #   * a variable's type is the most specific of the columns its positive
  #     atoms put it in, so a `func_id` column joins a `symbol` column and
  #     the variable is a `func_id`; two subtypes neither of which is the
  #     other's ancestor do not meet (`H0501`), in a positive atom, a
  #     negated one, or a comparison of two variables (`H0502`);
  #   * a head column takes its own type or a subtype of it, never its
  #     parent's (`H0503`);
  #   * a constant, arithmetic and a function's value have no nominal
  #     type, and fill any column of their representation;
  #   * `as(value, type)` gives a value the type named, between types of
  #     one representation only (`H0504`).
  #
  # ## Sealed subtypes
  #
  # `type name :: subtype(symbol), made_by: [spelled]` is a subtype
  # whose values a rule cannot make from its parent's by saying so. A
  # value of it is given, stated or made: given in an input's rows,
  # stated by a fact of any relation, or made by a rule of a relation
  # named, where `as(value, name)` or a constant stands. A fact needs no
  # licence: it is a row the author wrote out, with the standing a row
  # of an input has, and it derives nothing. A rule derives, so in any
  # rule but a maker's the cast is `H0507` (`sealed_casts/2`, over the
  # rule as written: a cast an inline relation's rule wrote is that
  # rule's), and so is a constant written where the type is held in a
  # head's column (`sealed_constants/2`): there it is a value the
  # program gives a row under a condition, which is what a maker is
  # for. A computed value has no nominal type and fills any other
  # column of its representation; where a sealed type is held it is
  # `H0507` too, in a head's column or a field of a term built there. A
  # cast to a type that holds a sealed type (a record with a component
  # of it) is a cast to the sealed type of what stands in that place.
  # With those and `H0503`, the columns of the type hold what the
  # inputs, the facts and the makers' rules gave and nothing else.
  #
  # ## Closed types
  #
  # `type restart :: one_of("permanent", "transient")` is a subtype of
  # `symbol` that lists its members. A constant has no nominal type and
  # fills any column of its representation, so a misspelt one would be a
  # rule that never fires: the second pass holds every string written
  # where a closed type (or a subtype of one) is held to the members
  # (`H0505`). A variable is held to the type as to any subtype, and more
  # strictly: one that is a plain `symbol` reaches a column of the type
  # by no cast and no computation (`H0508`), only from a column of the
  # type or as a member written out.
  #
  # ## Union values and lists
  #
  # A union or a list type is known by its declared name, to both passes:
  # two list types of one element type are two types. A term is checked
  # against the type its place asks for: a head's or an atom's column,
  # the field of the term around it, or the other side of its `=`.
  #
  #   * `H1107`, `H1108` a term that names no constructor, or gives one the wrong
  #     number of fields;
  #   * `H1109` a term where another type is asked: a constructor of
  #     another union, a list where no list is held, a field or an
  #     element of the wrong type, or a list compared with nothing that
  #     says which list type it is;
  #   * `H1111` a term whose constructor two unions declare, where no
  #     place says which union it is of (`Herbrand.Values.Resolve`);
  #   * `H1110` an order, arithmetic, a string function or an aggregate
  #     over a union value or a list, and a term compared inside an
  #     aggregate otherwise than as an atom's argument.
  #
  # A rule's first fault ends its check, and is returned as a
  # `t:fault/0`, a diagnostic still in the rule's own terms: places are
  # paths below the rule, and the caller knows where the rule is.

  alias Herbrand.Check.Normal
  alias Herbrand.IR

  @typedoc "A type by structure; a union or a list type is its declared name."
  @type data :: IR.primitive() | {:tuple, [data()]} | {:union, String.t()} | {:list, String.t()}

  @typedoc "A type by structure, or the kind of an unpinned constant."
  @type kind :: data() | :int_lit | :float_lit

  @typedoc "A type by name: a primitive, a declared tuple type or subtype, or a tuple written in place."
  @type tid :: IR.primitive() | {:type, String.t()} | {:inline, [tid()]}

  @type column :: %{name: String.t(), data: data(), tid: tid()}

  @typedoc "A constructor: its union's type, its name as declared, and its fields."
  @type constructor :: %{name: String.t(), type: data(), tid: tid(), fields: [column()]}

  @typedoc """
  What a rule is checked against: each relation's columns by its key,
  each named tuple type's component types, each subtype's parent, each
  name's constructors by the name in lower case (one for each union
  that declares it), and each list type's element.
  """
  @type env :: %{
          required(:relations) => %{String.t() => %{name: String.t(), columns: [column()]}},
          required(:tuples) => %{tid() => [tid()]},
          required(:parents) => %{tid() => tid()},
          optional(:members) => %{tid() => [String.t()]},
          optional(:sealed) => %{tid() => [String.t()]},
          optional(:names) => %{String.t() => %{name: String.t(), data: data(), tid: tid()}},
          optional(:constructors) => %{String.t() => [constructor()]},
          optional(:lists) => %{data() => %{data: data(), tid: tid()}}
        }

  @typedoc "A place in a rule: a path below it, and the text at fault there."
  @type at :: {Normal.path(), String.t() | nil}

  @type fault :: %{
          required(:code) => atom(),
          required(:message) => String.t(),
          required(:at) => at(),
          optional(:label) => String.t(),
          optional(:labels) => [{at(), String.t()}],
          optional(:notes) => [String.t()],
          optional(:help) => String.t()
        }

  @integers %{
    int8: -0x80..0x7F,
    int16: -0x8000..0x7FFF,
    int32: -0x8000_0000..0x7FFF_FFFF,
    int64: -0x8000_0000_0000_0000..0x7FFF_FFFF_FFFF_FFFF,
    uint8: 0..0xFF,
    uint16: 0..0xFFFF,
    uint32: 0..0xFFFF_FFFF,
    uint64: 0..0xFFFF_FFFF_FFFF_FFFF
  }

  # The integer types from the narrowest, a signed type before the
  # unsigned one of its width.
  @by_width [:int8, :uint8, :int16, :uint16, :int32, :uint32, :int64, :uint64]

  # An id is no number: it is compared with `=` and `!=` and joined, and
  # an integer constant spells one.
  @id_range 0..0xFFFF_FFFF_FFFF_FFFF_FFFF_FFFF_FFFF_FFFF

  # Each built-in function, with the types each argument may have and
  # the type of its value, and the functions whose value has their
  # arguments' one type: the language's table (`Herbrand.Vocabulary`).
  @builtins Herbrand.Vocabulary.functions()
  @own_type Herbrand.Vocabulary.own_type_functions()

  @doc """
  Whether a function's value has its arguments' one type (`min`, `max`,
  `range`), which is the type an integer constant among them takes.
  """
  @spec own_type?(String.t()) :: boolean()
  def own_type?(name), do: is_map_key(@own_type, name)

  @doc "The name a type is written by."
  @spec name(kind() | tid()) :: String.t()
  def name(:symbol), do: "symbol"
  def name(:int32), do: "number"
  def name(:int_lit), do: "an integer"
  def name(:float_lit), do: "a float"
  def name({:union, name}), do: name
  def name({:list, name}), do: name
  def name({:tuple, types}), do: "{" <> Enum.map_join(types, ", ", &name/1) <> "}"
  def name({:inline, types}), do: "{" <> Enum.map_join(types, ", ", &name/1) <> "}"
  def name({:type, name}), do: name
  def name(primitive) when is_atom(primitive), do: Atom.to_string(primitive)

  @doc "Whether a type is an integer type."
  @spec integer?(kind()) :: boolean()
  def integer?(type), do: is_map_key(@integers, type)

  @doc "Whether a type is a union or a list type, or a tuple that holds one."
  @spec value?(kind()) :: boolean()
  def value?({:union, _name}), do: true
  def value?({:list, _name}), do: true
  def value?({:tuple, types}), do: Enum.any?(types, &value?/1)
  def value?(_other), do: false

  # The code of a fault about an operation a type does not have: values
  # have their own.
  defp code(kind, default), do: if(value?(kind), do: :value_operation, else: default)

  @doc "Whether a type is a number type."
  @spec numeric?(kind()) :: boolean()
  def numeric?(type), do: integer?(type) or type in [:f32, :f64]

  # ---------------------------------------------------------------------------
  # Facts
  # ---------------------------------------------------------------------------

  @doc "Checks a fact: constants only, one per column, each of its column's type and width."
  @spec check_fact(IR.Fact.t(), env()) :: :ok | {:error, fault()}
  def check_fact(%IR.Fact{relation: relation, args: args}, env) do
    key = Herbrand.Name.key(relation)
    %{name: name, columns: columns} = Map.fetch!(env.relations, key)

    with :ok <- plain_constants(args, name) do
      catch_fault(fn ->
        arity!(name, columns, args, [], "the fact")

        for {arg, column} <- Enum.zip(args, columns) do
          if IR.term?(arg) do
            value!(arg, column.data, %{env: env}, [], "`#{name}.#{column.name}`")
          else
            constant!(arg, column, name, [])
            pin_column!(arg, column, name, %{env: env}, [])
          end

          member!(arg, column.tid, env, %{}, [])
        end

        # A fact states its constants, of a sealed type too: a row the
        # author wrote stands as a row an input was given does, and a
        # seal holds what rules derive (`sealed_constants/2`).
        :ok
      end)
    end
  end

  # FlowLog reads a fact's arguments as constants and nothing else, a
  # tuple of constants included. A union value or a list of constants is
  # a constant of the language, whatever it holds.
  defp plain_constants(args, name) do
    case Enum.find(args, &(not (constant?(&1) or (IR.term?(&1) and Normal.ground?(&1))))) do
      nil ->
        :ok

      _value ->
        {:error,
         %{
           code: :fact_not_constant,
           message: "a fact of `#{name}` holds a value that is not a plain constant",
           at: {[], name},
           notes: [
             "a fact's arguments are strings, numbers, booleans, union values and lists of " <>
               "them; a rule can build a tuple"
           ]
         }}
    end
  end

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  @doc """
  Checks a rewritten rule by structure, then by name.

  `head: :given` says the rule is an inline relation's, checked where it
  is written: a variable of its head that no atom of its body binds is
  given by the rule that reads the relation, and has its column's type.
  """
  @spec check_rule(Normal.rule(), env(), head: :given) :: :ok | {:error, fault()}
  def check_rule(rule, env, opts \\ []) do
    catch_fault(fn ->
      %{name: name, columns: columns} = columns!(rule.relation, env)
      arity!(name, columns, rule.args, rule.head, "the head")
      rule = resolve_casts(Map.merge(rule, %{name: name, columns: columns}), env)

      bindings =
        bind_atoms(rule.body, env, %{env: env, arguments: Map.get(rule, :arguments, %{})})

      bindings = if opts[:head] == :given, do: bind_head(rule, bindings), else: bindings
      bindings = bind_matches(rule.body, bindings)
      bindings = bind_aggregates(rule.body, rule, env, bindings)
      ranges!(rule)
      bindings = bind_ranges(rule.body, rule, bindings)
      check_body(rule.body, env, bindings, false)
      # A value given to a variable that nothing reads stands in no
      # literal of the body, and is a value of its type all the same.
      check_body(Map.get(rule, :idle, []), env, bindings, false)
      if opts[:head] == :given, do: given!(rule, bindings)
      check_head(rule, bindings)
      by_name(rule, env, given(rule, opts))
    end)
  end

  # A variable of an inline rule's head that no atom binds is its
  # reader's to give, or the rule's: where the reader leaves it, an
  # equality that holds it to a value gives it that value. So the value
  # is one the variable's column holds, as a head's value is, though the
  # rule as it stands only compares the two: a `number` held equal to
  # the variable of an `int8` column is a `number` derived there once a
  # reader reads the column, and the cast that would let the two meet
  # stands round a variable nothing has given a value.
  defp given!(%{head: head, name: relation, body: body, args: args, columns: columns}, bindings) do
    # One variable in two columns is each column's value, given or not.
    for {%IR.Var{name: var}, column} <- Enum.zip(args, columns),
        %{^var => %{path: ^head, type: type} = first} <- [bindings],
        integer?(type) and integer?(column.data) and type != column.data do
      disagree!(var, first, %{
        type: column.data,
        path: head,
        relation: relation,
        column: column.name
      })
    end

    for {:compare, :eq, left, right, path} <- body,
        {%IR.Var{name: var}, value} <- [{left, right}, {right, left}],
        %{^var => %{path: ^head, type: type, column: column}} <- [bindings],
        integer?(type),
        kind = infer(value, bindings, path),
        integer?(kind) and kind != type and not widens_to?(kind, type) do
      fault(%{
        code: :head_type,
        message:
          "a `#{name(kind)}` is derived where `#{relation}.#{column}` holds a `#{name(type)}`",
        at: {path, var},
        label: "`#{var}` is of `#{relation}.#{column}`, a `#{name(type)}`",
        notes: [
          "a rule of an inline relation gives a variable of its head that its reader " <>
            "leaves to it the value an equality holds it to, which is then a value of " <>
            "the variable's column"
        ],
        help: given_help(var, value, kind, type)
      })
    end

    :ok
  end

  # What to write where an inline rule's equality holds a head's
  # variable to a value its column does not hold: the variable named
  # the type the two meet at, which only compares, or the conversion,
  # which gives the variable the value where its column holds it.
  defp given_help(var, value, kind, type) do
    written =
      case value do
        %IR.Var{name: name} -> if(Normal.made?(name), do: "x", else: name)
        _computed -> "x"
      end

    converted =
      "`#{var} = to_#{type}(#{written})` gives `#{var}` the value where a " <>
        "`#{name(type)}` holds it"

    case holding(kind, type) do
      nil ->
        converted

      wide ->
        "`as(#{var}, #{name(wide)})` compares `#{var}`, which its reader then gives; " <>
          converted
    end
  end

  # The variables an inline relation's reader gives its rule.
  defp given(%{args: args}, opts) do
    if opts[:head] == :given,
      do: for(%IR.Var{name: name} <- args, into: %{}, do: {name, true}),
      else: %{}
  end

  @doc """
  The casts of a rule, as written, to a sealed type that the rule's
  relation does not make: each an `H0507`.
  """
  @spec sealed_casts(Normal.rule(), env()) :: [fault()]
  def sealed_casts(%{relation: relation, args: args, head: head, body: body}, env) do
    sealed = guarded(env)

    # What the rule's atoms say of its variables: a value that is of the
    # sealed type already is made by no cast. A rule whose atoms do not
    # agree is at fault for that, and says nothing here.
    bindings =
      try do
        name_atoms(body, env, %{})
      catch
        {:fault, _fault} -> %{}
      end

    for {value, path} <- Enum.map(args, &{&1, head}) ++ places(body),
        %IR.Cast{expr: inner, type: type} <- casts(value),
        {:ok, %{tid: tid}} <- [named(type, env)],
        {type, makers, made} <- made(inner, tid, env, sealed, bindings),
        relation not in makers,
        # A member written out is a closed type's own value, and is held
        # to the type's members where it stands (`closed_member`).
        not (closed_only?(type, env) and member_written?(made || inner)),
        uniq: true do
      if closed_only?(type, env) do
        %{
          code: :closed_value,
          message: "`as` makes a `#{name(type)}` of a value, and `#{name(type)}` is closed",
          at: {path, spelled(made) || spelled(inner) || "as"},
          label: "read as a `#{name(tid)}` here",
          notes: [closed_note(type, env)],
          help:
            "read the value from a column of `#{name(type)}`, or write the member meant " <>
              "where each case is told apart"
        }
      else
        %{
          code: :sealed_value,
          message: "`as` makes a `#{name(type)}` of a value, and `#{name(type)}` is sealed",
          at: {path, spelled(made) || spelled(inner) || "as"},
          label: "read as a `#{name(tid)}` here",
          notes: sealed_notes(type, makers, env),
          help:
            case makers do
              [] ->
                "read the value from a column of `#{name(type)}`"

              _some ->
                "read the value from a column of `#{name(type)}`, or through #{makers(makers, env)}"
            end
        }
      end
    end
  end

  # The types whose values no rule but a maker's makes: the sealed
  # types, each with its makers, and the closed types, which have none.
  # A closed type's values are its members, so a cast of a value and a
  # computed string are held out of it as they are out of a seal; a
  # member written out is not, in any rule.
  defp guarded(env) do
    closed = for {tid, _members} <- Map.get(env, :members, %{}), into: %{}, do: {tid, []}
    Map.merge(closed, Map.get(env, :sealed, %{}))
  end

  # A closed type that no `made_by:` seals.
  defp closed_only?(tid, env),
    do:
      is_map_key(Map.get(env, :members, %{}), tid) and
        not is_map_key(Map.get(env, :sealed, %{}), tid)

  defp member_written?(%IR.Str{}), do: true
  defp member_written?(%IR.Cast{expr: inner}), do: member_written?(inner)
  defp member_written?(_other), do: false

  defp closed_note(type, env) do
    members = env |> Map.get(:members, %{}) |> Map.get(type, [])

    "a `#{name(type)}` is one of #{Enum.map_join(members, ", ", &inspect/1)}: a value of it " <>
      "is read from a column of the type or written as a member, and nothing computes one"
  end

  @doc """
  The constants a rule writes where a sealed type is held, in a column
  of its head or a field of a term or a record written there, that its
  relation does not make: each an `H0507`. A fact's constants are not
  asked about: a fact states them. `args` are the
  head's as the rule is written, with the values its own equalities
  give its variables written in (`Herbrand.Check.Normal.substitute/1`),
  and no inline relation's: a constant an inline maker's rule wrote is
  that rule's.
  """
  @spec sealed_constants(
          %{
            required(:relation) => String.t(),
            required(:args) => [Normal.value()],
            required(:head) => Normal.path(),
            optional(atom()) => term()
          },
          env()
        ) :: [fault()]
  def sealed_constants(%{relation: relation, args: args, head: head}, env) do
    sealed = Map.get(env, :sealed, %{})

    case env.relations do
      %{^relation => %{name: name, columns: columns}} when map_size(sealed) > 0 ->
        for {arg, column} <- Enum.zip(args, columns),
            {constant, tid} <- constants(arg, column.tid, env),
            {type, makers} <- sealing(tid, env, sealed),
            relation not in makers,
            uniq: true do
          %{
            code: :sealed_value,
            message:
              "a constant is written where `#{name}.#{column.name}` holds `#{name(tid)}`, " <>
                "and `#{name(type)}` is sealed",
            at: {head, spelled(constant)},
            label: "`#{name}` is no maker of `#{name(type)}`",
            notes: sealed_notes(type, makers, env),
            help:
              case makers do
                [] ->
                  "state the constant in a fact and read it from that column, or name the " <>
                    "relation whose rules write it in the type's `made_by:`"

                _some ->
                  "state the constant in a fact and read it from that column, or write it " <>
                    "in a rule of #{makers(makers, env)}"
              end
          }
        end

      _undeclared_or_nothing_sealed ->
        []
    end
  end

  # Every constant written in a value where the type `tid` is held, with
  # the named type its own place holds: the value itself, or the
  # constants of a record's components, a term's fields and a list's
  # elements. A cast says its own type, and is `sealed_casts/2`'s.
  defp constants(%struct{} = constant, tid, _env)
       when struct in [IR.Str, IR.Int, IR.Float, IR.Bool],
       do: if(tid, do: [{constant, tid}], else: [])

  defp constants(%IR.Tuple{elements: elements}, tid, env) do
    case env.tuples do
      %{^tid => components} when length(components) == length(elements) ->
        elements
        |> Enum.zip(components)
        |> Enum.flat_map(fn {element, component} -> constants(element, component, env) end)

      _unknown ->
        []
    end
  end

  defp constants(%IR.Construct{args: args} = term, tid, env) do
    case tid && constructor(env, term, held(tid, env)) do
      {:ok, %{fields: fields}} when length(fields) == length(args) ->
        args
        |> Enum.zip(fields)
        |> Enum.flat_map(fn {arg, field} -> constants(arg, field.tid, env) end)

      _unknown ->
        []
    end
  end

  defp constants(%IR.Cons{head: head, tail: tail}, {:type, name} = tid, env) do
    case Map.get(env, :lists, %{}) do
      %{{:list, ^name} => element} ->
        constants(head, element.tid, env) ++ constants(tail, tid, env)

      _unknown ->
        []
    end
  end

  defp constants(_other, _tid, _env), do: []

  # The sealed types a cast of `inner` to the type `tid` makes values
  # of, each with its makers and the value it is made of. A cast to a
  # sealed type makes one of its operand, unless the operand is of the
  # type already. A cast to a type that holds a sealed type (a record
  # with a component of it, a list of it) makes one of what stands in
  # that place: of each part of a record or a list written in the cast,
  # and of the whole operand where it is of another type than the
  # cast's, since nothing then says its parts were ever of the sealed
  # type.
  defp made(inner, tid, env, sealed, bindings) do
    case sealing(tid, env, sealed) do
      [_ | _] = seals ->
        for {type, makers} <- seals,
            not held?(inner, type, env, bindings),
            do: {type, makers, inner}

      [] ->
        case sealed_within(tid, env, sealed, %{}) do
          [] -> []
          within -> made_within(inner, tid, within, env, sealed, bindings)
        end
    end
  end

  defp made_within(%IR.Tuple{elements: elements} = tuple, tid, within, env, sealed, bindings) do
    case components(tid, env) do
      components when is_list(components) and length(components) == length(elements) ->
        elements
        |> Enum.zip(components)
        |> Enum.flat_map(fn {element, component} ->
          made(element, component, env, sealed, bindings)
        end)

      _other_shape ->
        for {type, makers} <- within, do: {type, makers, tuple}
    end
  end

  defp made_within(%IR.Cons{head: head, tail: tail} = cell, tid, within, env, sealed, bindings) do
    case element(tid, env) do
      nil ->
        for {type, makers} <- within, do: {type, makers, cell}

      element ->
        made(head, element, env, sealed, bindings) ++ made(tail, tid, env, sealed, bindings)
    end
  end

  defp made_within(%IR.Nil{}, _tid, _within, _env, _sealed, _bindings), do: []

  defp made_within(inner, tid, within, env, _sealed, bindings) do
    if held?(inner, tid, env, bindings),
      do: [],
      else: for({type, makers} <- within, do: {type, makers, inner})
  end

  # The sealed types a value of the type `tid` holds at any depth below
  # itself, each with its makers: in a record's components, a union's
  # constructors' fields and a list's elements.
  defp sealed_within(tid, _env, _sealed, seen) when is_map_key(seen, tid), do: []

  defp sealed_within(tid, env, sealed, seen) do
    seen = Map.put(seen, tid, true)

    parts =
      case {components(tid, env), held(tid, env)} do
        {components, _data} when is_list(components) ->
          components

        {nil, {:union, _name}} ->
          for {_name, declared} <- Map.get(env, :constructors, %{}),
              %{tid: ^tid, fields: fields} <- declared,
              field <- fields,
              do: field.tid

        {nil, {:list, _name}} ->
          List.wrap(element(tid, env))

        {nil, _scalar} ->
          []
      end

    Enum.uniq(
      Enum.flat_map(parts, fn part ->
        sealing(part, env, sealed) ++ sealed_within(part, env, sealed, seen)
      end)
    )
  end

  # The types of a record type's components, or `nil` for any other type.
  defp components({:inline, components}, _env), do: components

  defp components(tid, env) do
    case env.tuples do
      %{^tid => components} -> components
      _not_a_record -> nil
    end
  end

  # The type of a list type's elements, or `nil` for any other type.
  defp element(tid, env) do
    with {:list, _name} = data <- held(tid, env),
         %{tid: element} <- Map.get(Map.get(env, :lists, %{}), data) do
      element
    else
      _not_a_list -> nil
    end
  end

  # Whether a cast's operand is of the sealed type already.
  defp held?(%IR.Cast{type: type}, sealed, env, _bindings) do
    case named(type, env) do
      {:ok, %{tid: tid}} -> widens?(tid, sealed, env)
      {:error, _unknown} -> false
    end
  end

  defp held?(%IR.Var{name: name}, sealed, env, bindings) do
    case bindings do
      %{^name => %{type: type}} -> widens?(type, sealed, env)
      _unbound -> false
    end
  end

  defp held?(_other, _sealed, _env, _bindings), do: false

  # Every value a body writes, with the place it is written at.
  defp places(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, _relation, args, path} ->
        Enum.map(args, &{&1, path})

      {:compare, _op, left, right, path} ->
        [{left, path}, {right, path}]

      {:aggregate, _var, _op, target, inner, path} ->
        if(target, do: [{target, path}], else: []) ++ places(inner)
    end)
  end

  defp casts(%IR.Cast{expr: inner} = cast), do: [cast | casts(inner)]
  defp casts({:proj, inner, _index}), do: casts(inner)
  defp casts(%IR.Aggregate{}), do: []
  defp casts(%_struct{} = value), do: value |> IR.parts() |> Enum.flat_map(&casts/1)
  defp casts(_other), do: []

  # The sealed types a value of the type `tid` is a value of, each with
  # its makers: the type itself and every ancestor that is sealed.
  defp sealing(tid, env, sealed) do
    here =
      case sealed do
        %{^tid => makers} -> [{tid, makers}]
        _open -> []
      end

    case env.parents do
      %{^tid => parent} -> here ++ sealing(parent, env, sealed)
      _root -> here
    end
  end

  # What a fault of a sealed type says of the type: where its values
  # come from, and, for each maker its declaration names that is no
  # relation of the program, that it is none. A type declared in a
  # module several programs include may name a maker only some of them
  # hold, which is no fault of its own; a name misspelt seals the type
  # against the very rules meant to make it, and this is where that is
  # said.
  defp sealed_notes(type, makers, env) do
    declared = for {_key, %{name: name}} <- env.relations, do: name

    [made_by(type, makers, env)] ++
      for maker <- makers, not is_map_key(env.relations, maker) do
        "`made_by:` of `#{name(type)}` names `#{maker}`, and no relation of the program is " <>
          "named so" <>
          case nearest(maker, declared) do
            nil -> ""
            suggestion -> ": " <> suggestion
          end
      end
  end

  defp made_by(type, [], _env),
    do:
      "a `#{name(type)}` is read from a column of the type, which an input or a fact fills: " <>
        "no relation's rules make one"

  defp made_by(type, makers, env),
    do:
      "a `#{name(type)}` is read from a column of the type, which an input or a fact fills, " <>
        "or made by a rule of #{makers(makers, env)}, where alone a cast or a constant " <>
        "gives one"

  defp makers(makers, env) do
    makers
    |> Enum.map(fn key ->
      case env.relations do
        %{^key => %{name: name}} -> "`#{name}`"
        _undeclared -> "`#{key}`"
      end
    end)
    |> case do
      [one] -> one
      several -> listed_names(several)
    end
  end

  defp listed_names(names) do
    {last, first} = List.pop_at(names, -1)
    Enum.join(first, ", ") <> " or " <> last
  end

  # ---------------------------------------------------------------------------
  # Casts name their types
  # ---------------------------------------------------------------------------

  # Every cast of a rule with its type looked up, so that a value's type
  # can be read without the declarations: `{:resolved, type}` in place of
  # the type as written.
  defp resolve_casts(%{args: args, body: body, head: head} = rule, env) do
    rule = %{
      rule
      | args: Enum.map(args, &resolve_cast(&1, env, head)),
        body: resolve_body(body, env)
    }

    case rule do
      %{idle: idle} -> %{rule | idle: resolve_body(idle, env)}
      _none -> rule
    end
  end

  defp resolve_body(body, env) do
    Enum.map(body, fn
      {:compare, op, left, right, path} ->
        {:compare, op, resolve_cast(left, env, path), resolve_cast(right, env, path), path}

      {:aggregate, var, op, target, inner, path} ->
        target = target && resolve_cast(target, env, path)
        {:aggregate, var, op, target, resolve_body(inner, env), path}

      atom ->
        atom
    end)
  end

  defp resolve_cast(%IR.Cast{expr: inner, type: type}, env, path) do
    case named(type, env) do
      {:ok, resolved} ->
        %IR.Cast{expr: resolve_cast(inner, env, path), type: {:resolved, resolved}}

      {:error, unknown} ->
        fault(%{
          code: :unknown_type,
          message: "no type is named `#{unknown}`",
          at: {path, "as"},
          label: "the type this cast gives",
          help: nearest(unknown, declared_types(env))
        })
    end
  end

  defp resolve_cast(%IR.BinOp{left: left, right: right} = op, env, path),
    do: %{op | left: resolve_cast(left, env, path), right: resolve_cast(right, env, path)}

  defp resolve_cast(%IR.Call{args: args} = call, env, path),
    do: %{call | args: Enum.map(args, &resolve_cast(&1, env, path))}

  defp resolve_cast(%IR.Tuple{elements: elements} = tuple, env, path),
    do: %{tuple | elements: Enum.map(elements, &resolve_cast(&1, env, path))}

  defp resolve_cast(%struct{} = term, env, path) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &resolve_cast(&1, env, path))

  defp resolve_cast({:proj, tuple, index}, env, path),
    do: {:proj, resolve_cast(tuple, env, path), index}

  defp resolve_cast(other, _env, _path), do: other

  defp declared_types(env),
    do: for({_key, %{name: name}} <- Map.get(env, :names, %{}), do: name)

  # A type as a cast names it, by structure and by name.
  defp named({:named, name}, env) do
    with :error <- Map.fetch(Map.get(env, :names, %{}), Herbrand.Name.key(name)),
         do: {:error, name}
  end

  defp named({:tuple, fields}, env) do
    fields
    |> Enum.reduce_while({:ok, []}, fn {_field, type}, {:ok, acc} ->
      case named(type, env) do
        {:ok, resolved} -> {:cont, {:ok, [resolved | acc]}}
        {:error, _unknown} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, resolved} ->
        resolved = Enum.reverse(resolved)
        data = {:tuple, Enum.map(resolved, & &1.data)}
        tid = {:inline, Enum.map(resolved, & &1.tid)}
        {:ok, %{name: name(tid), data: data, tid: tid}}

      error ->
        error
    end
  end

  defp named(primitive, _env) when is_atom(primitive),
    do: {:ok, %{name: name(primitive), data: primitive, tid: primitive}}

  defp catch_fault(check) do
    check.()
    :ok
  catch
    {:fault, fault} -> {:error, fault}
  end

  @spec fault(map()) :: no_return()
  defp fault(fault), do: throw({:fault, fault})

  defp columns!(relation, env), do: Map.fetch!(env.relations, Herbrand.Name.key(relation))

  defp arity!(name, columns, args, path, what) do
    if length(args) != length(columns) do
      fault(%{
        code: :arity,
        message:
          "#{what} `#{name}` gives #{count(length(args), "argument")} and the relation has #{count(length(columns), "column")}",
        at: {path, name},
        label: "its columns are #{Enum.map_join(columns, ", ", &"`#{&1.name}`")}"
      })
    end
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  # Positive atoms bind: a variable takes the type of the first column it
  # fills, and every other column it fills has that type.
  defp bind_atoms(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:atom, :positive, relation, args, path}, bindings ->
        %{name: name, columns: columns} = columns!(relation, env)
        arity!(name, columns, args, path, "the atom")

        args
        |> Enum.zip(columns)
        |> Enum.reduce(bindings, &bind_arg(&1, name, path, &2))

      {:aggregate, _var, _op, _target, inner, _path}, bindings ->
        bind_atoms(inner, env, bindings)

      _other, bindings ->
        bindings
    end)
  end

  # What an inline relation's reader gives its rule: each variable of the
  # head that the body's atoms left unbound, at its column's type, and at
  # its field's type where the head holds a term (a variable the body
  # holds equal to a term is written as that term by now).
  defp bind_head(%{args: args, columns: columns, name: name, head: path}, bindings) do
    args
    |> Enum.zip(columns)
    |> Enum.reduce(bindings, fn {arg, column}, bindings ->
      bind_pattern(arg, column.data, bindings, path, name, column.name)
    end)
  end

  defp bind_arg({%IR.Var{name: var}, column}, relation, path, bindings) do
    use = %{type: column.data, path: path, relation: relation, column: column.name}

    case bindings do
      %{^var => %{type: type} = first} when type != column.data -> disagree!(var, first, use)
      %{^var => _same} -> bindings
      _unbound -> Map.put(bindings, var, use)
    end
  end

  defp bind_arg({arg, column}, relation, path, bindings) do
    constant!(arg, column, relation, path)
    bindings
  end

  @spec disagree!(String.t(), map(), map()) :: no_return()
  defp disagree!(var, first, later) do
    fault(%{
      code: :type_conflict,
      message: "field types disagree",
      at: {later.path, var},
      label: "`#{var}` is #{article(later.type)} here (`#{later.relation}.#{later.column}`)",
      labels: [
        {{first.path, var},
         "`#{var}` is #{article(first.type)} here (`#{first.relation}.#{first.column}`)"}
      ],
      notes: [
        "a variable has one type in a rule: a `#{name(first.type)}` is never a `#{name(later.type)}`"
      ],
      help: if(integer?(first.type) and integer?(later.type), do: two_columns(var, first, later))
    })
  end

  # How two columns of two integer types are read by one rule: an atom
  # takes a variable at its column's own type, and a comparison and a
  # cast are where two types meet.
  defp two_columns(var, first, later) do
    compared =
      "name the two columns by two variables and compare them (`a == b`), which is of " <>
        "the two at the type that holds both"

    case holding(first.type, later.type) do
      wide when wide in [first.type, later.type] ->
        "#{compared}; or, where `#{var}` is written as a value, name it the wider type: " <>
          "`as(#{var}, #{name(wide)})`"

      _neither_holds_the_other ->
        compared
    end
  end

  defp article(type), do: "a `#{name(type)}`"

  # A constant in an atom or a fact: of the column's kind. A term there
  # is checked with the atom (`value!/5`).
  defp constant!(%IR.Wildcard{}, _column, _relation, _path), do: :ok

  defp constant!(%struct{}, _column, _relation, _path)
       when struct in [IR.Construct, IR.Cons, IR.Nil],
       do: :ok

  defp constant!(arg, column, relation, path) do
    kind = literal_kind(arg)

    if kind != nil and not fits?(kind, column.data) do
      fault(%{
        code: :constant_kind,
        message:
          "a #{written(kind)} is given where `#{relation}.#{column.name}` holds a `#{name(column.data)}`",
        at: {path, spelled(arg)},
        label: "`#{relation}.#{column.name}` is a `#{name(column.data)}`"
      })
    end
  end

  defp written(:symbol), do: "string"
  defp written(:int_lit), do: "number"
  defp written(:float_lit), do: "float"
  defp written(:bool), do: "boolean"

  defp literal_kind(%IR.Int{}), do: :int_lit
  defp literal_kind(%IR.Float{}), do: :float_lit
  defp literal_kind(%IR.Str{}), do: :symbol
  defp literal_kind(%IR.Bool{}), do: :bool
  defp literal_kind(_other), do: nil

  defp constant?(value), do: literal_kind(value) != nil

  @doc "A constant as a rule module spells it, for finding it in the source."
  @spec spelled(Normal.value()) :: String.t() | nil
  def spelled(%IR.Int{value: value}), do: Integer.to_string(value)
  def spelled(%IR.Str{value: value}), do: inspect(value)
  def spelled(%IR.Bool{value: value}), do: to_string(value)
  def spelled(%IR.Float{text: text}), do: text
  def spelled(%IR.Var{name: name}), do: if(Normal.made?(name), do: nil, else: name)
  def spelled(%IR.Call{name: "cat"}), do: "<>"
  def spelled(%IR.Call{name: name}), do: name
  def spelled(%IR.Cast{}), do: "as"
  def spelled(%IR.Construct{constructor: name}), do: ":" <> name
  def spelled(%IR.Cons{}), do: "["
  def spelled(%IR.Nil{}), do: "[]"
  def spelled(_other), do: nil

  # ---------------------------------------------------------------------------
  # Aggregates
  # ---------------------------------------------------------------------------

  # An aggregate's variable has the type of its value: a count's is an
  # integer of the width its first use asks, `number` when none does.
  defp bind_aggregates(body, rule, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:aggregate, var, op, target, inner, path}, bindings ->
        bindings = bind_aggregates(inner, nil, env, bindings)

        case aggregate_kind(op, target, bindings, path) do
          nil ->
            bindings

          kind when kind in [:int_lit, :float_lit] ->
            literal = Map.put(bindings, var, %{type: kind, path: path})
            asked = first_use(rule, body, var, kind, literal)
            type = asked || if(rule, do: default(op, kind), else: kind)
            Map.put(bindings, var, %{type: type, path: path})

          kind ->
            Map.put(bindings, var, %{type: kind, path: path})
        end

      _other, bindings ->
        bindings
    end)
  end

  # A range gives its variable its bounds' type, where nothing else
  # has: bounds that are constants take the width the variable's first
  # use asks, as a count does.
  defp bind_ranges(body, rule, bindings) do
    Enum.reduce(body, bindings, fn
      {:compare, :range, %IR.Var{name: var}, range, path}, bindings
      when not is_map_key(bindings, var) ->
        case infer(range, bindings, path) do
          nil ->
            bindings

          :int_lit ->
            literal = Map.put(bindings, var, %{type: :int_lit, path: path})
            asked = first_use(rule, body, var, :int_lit, literal)
            Map.put(bindings, var, %{type: asked || :int32, path: path})

          kind ->
            Map.put(bindings, var, %{type: kind, path: path})
        end

      _other, bindings ->
        bindings
    end)
  end

  # `range` gives many values, so it stands only where a rule can take
  # one row for each: alone on one side of `=`, in a rule's own body
  # (`H0905`).
  defp ranges!(%{args: args, head: head, body: body}) do
    if Enum.any?(args, &Normal.holds_range?/1), do: misplaced_range!(head, "a head")
    Enum.each(body, &range!(&1, false))
  end

  defp range!({:compare, :range, value, %IR.Call{args: bounds}, path}, counted?) do
    if counted?, do: misplaced_range!(path, "an aggregate's body")

    if Normal.holds_range?(value) or Enum.any?(bounds, &Normal.holds_range?/1),
      do: misplaced_range!(path, "another `range`")
  end

  defp range!({:compare, _op, left, right, path}, _counted?) do
    if Normal.holds_range?(left) or Normal.holds_range?(right),
      do: misplaced_range!(path, "a comparison")
  end

  defp range!({:atom, _sign, _relation, args, path}, _counted?) do
    if Enum.any?(args, &Normal.holds_range?/1), do: misplaced_range!(path, "an atom")
  end

  defp range!({:aggregate, _var, _op, target, inner, path}, _counted?) do
    if Normal.holds_range?(target), do: misplaced_range!(path, "an aggregate's target")
    Enum.each(inner, &range!(&1, true))
  end

  @spec misplaced_range!(Normal.path(), String.t()) :: no_return()
  defp misplaced_range!(path, place) do
    fault(%{
      code: :range_place,
      message: "`range` stands in #{place}",
      at: {path, "range"},
      notes: [
        "`range(a, b)` is every whole number from `a` up to `b`, or down to it, and not " <>
          "`b` itself: a rule takes one row for each, where it says `x = range(a, b)` in " <>
          "its body"
      ],
      help: "bind a variable first: `x = range(a, b)`, then use `x`"
    })
  end

  defp aggregate_kind(:count, _target, _bindings, _path), do: :int_lit

  defp aggregate_kind(op, target, bindings, path) do
    case infer(target, bindings, path) do
      nil ->
        nil

      kind ->
        if not numeric?(defaulted(kind)) do
          fault(%{
            code: code(kind, :aggregate_type),
            message: "`#{op}` is taken of a `#{name(defaulted(kind))}`, which is not a number",
            at: {path, Atom.to_string(op)},
            help: string_extreme(op, kind)
          })
        end

        if op == :mean, do: :float_lit, else: kind
    end
  end

  # What keeps the least or greatest string of a group: an engine's
  # `min` and `max` over a body are of numbers, and a lattice column
  # orders strings.
  defp string_extreme(op, :symbol) when op in [:min, :max] do
    "an aggregate orders numbers only; a lattice column keeps the #{extreme(op)} string of " <>
      "each group, by the strings' bytes: derive the strings into a relation with a " <>
      "`#{op}(symbol)` column, and read that"
  end

  defp string_extreme(_op, _kind), do: nil

  defp extreme(:min), do: "least"
  defp extreme(:max), do: "greatest"

  defp default(:mean, _kind), do: :f64
  defp default(_op, kind), do: defaulted(kind)

  # The first width a use of `var` asks: a head column it fills, then a
  # comparison it takes part in.
  defp first_use(rule, body, var, kind, bindings) do
    from_head(rule, var, kind, bindings) || from_body(body, var, kind, bindings)
  end

  defp from_head(nil, _var, _kind, _bindings), do: nil

  defp from_head(%{args: args, head: path, columns: columns}, var, kind, b) do
    args
    |> Enum.zip(columns)
    |> Enum.find_value(fn
      {%IR.Var{name: ^var}, column} ->
        fitting(kind, column.data)

      {%IR.Var{}, _column} ->
        nil

      {arg, column} ->
        if var in Normal.vars(arg) do
          case cast_use(arg, var, b, path) do
            nil ->
              found = infer(arg, b, path)

              fitting(
                kind,
                if(found in [nil, :int_lit, :float_lit], do: column.data, else: found)
              )

            asked ->
              fitting(kind, asked)
          end
        end
    end)
  end

  # The width the first cast in a value that takes the type of `var`
  # asks of it: the width another term of the cast's operand fixes, else
  # the cast's own. A cast takes the type of `var` when `var` is a term
  # of its operand, and is found anywhere in the value, inside calls and
  # tuples too. Within a use, such a cast asks first.
  defp cast_use(%IR.Cast{expr: inner, type: {:resolved, target}}, var, bindings, path) do
    if takes_type_of?(inner, var) do
      case infer(inner, bindings, path) do
        fixed when fixed not in [nil, :int_lit, :float_lit] -> fixed
        _literal -> target.data
      end
    else
      cast_use(inner, var, bindings, path)
    end
  end

  defp cast_use({:proj, inner, _index}, var, bindings, path),
    do: cast_use(inner, var, bindings, path)

  defp cast_use(%struct{} = value, var, bindings, path)
       when struct in [IR.BinOp, IR.Call, IR.Tuple, IR.Construct, IR.Cons],
       do: value |> IR.parts() |> Enum.find_value(&cast_use(&1, var, bindings, path))

  defp cast_use(_other, _var, _bindings, _path), do: nil

  # Arithmetic gives all its terms one type; a call, a cast and a tuple
  # have a type of their own.
  defp takes_type_of?(%IR.Var{name: name}, var), do: name == var

  defp takes_type_of?(%IR.BinOp{left: left, right: right}, var),
    do: takes_type_of?(left, var) or takes_type_of?(right, var)

  defp takes_type_of?(_other, _var), do: false

  defp from_body(body, var, kind, bindings) do
    Enum.find_value(body, fn
      {:compare, op, left, right, path} when is_atom(op) ->
        if var in Normal.vars(left) or var in Normal.vars(right) do
          asked =
            cast_use(left, var, bindings, path) || cast_use(right, var, bindings, path) ||
              merged(infer(left, bindings, path), infer(right, bindings, path))

          concrete(kind, asked)
        end

      {:aggregate, _var, _op, target, inner, path} ->
        from_target =
          if target && var in Normal.vars(target),
            do: cast_use(target, var, bindings, path) || infer(target, bindings, path)

        concrete(kind, from_target) || from_body(inner, var, kind, bindings)

      _other ->
        nil
    end)
  end

  defp merged(nil, right), do: right
  defp merged(left, nil), do: left
  defp merged(left, right), do: meeting(left, right)

  defp concrete(_kind, asked) when asked in [nil, :int_lit, :float_lit], do: nil
  defp concrete(kind, asked), do: fitting(kind, asked)

  defp fitting(kind, asked), do: if(fits?(kind, asked), do: asked)

  # ---------------------------------------------------------------------------
  # The body, literal by literal
  # ---------------------------------------------------------------------------

  # `counted?` says the body is an aggregate's: its atoms only test.
  defp check_body(body, env, bindings, counted?),
    do: Enum.each(body, &check_literal(&1, env, bindings, counted?))

  defp check_literal({:atom, :positive, relation, args, path}, env, bindings, counted?) do
    if counted?, do: Enum.each(args, &whole_record!(&1, bindings, path))
    pin_atom(relation, args, path, env, bindings)
  end

  defp check_literal({:atom, :negative, relation, args, path}, env, bindings, _counted?) do
    %{name: name, columns: columns} = columns!(relation, env)
    arity!(name, columns, args, path, "the atom")
    Enum.each(args, &whole_record!(&1, bindings, path))

    for {arg, column} <- Enum.zip(args, columns),
        do: negated_arg(arg, column, name, path, bindings)

    pin_atom(relation, args, path, env, bindings)
  end

  defp check_literal({:compare, :unify, value, pattern, path}, _env, bindings, counted?) do
    if counted? do
      counted_term!(value, pattern, path)
      whole_record!(pattern, bindings, path, pattern)
    end

    case infer(value, bindings, path) do
      nil -> :ok
      type -> value!(pattern, type, bindings, path, "the value it is matched with")
    end
  end

  defp check_literal({:compare, op, left, right, path}, _env, bindings, counted?) do
    if counted? and (IR.holds_term?(left) or IR.holds_term?(right)),
      do: counted_term!(left, right, path)

    if is_atom(op) and (holds_term?(left) or holds_term?(right)),
      do: compare_terms(op, left, right, path, bindings),
      else: compare(op, left, right, path, bindings)
  end

  defp check_literal({:aggregate, var, op, target, inner, path}, env, bindings, _counted?) do
    with %{type: type} <- bindings[var], target when target != nil <- target do
      wanted =
        if op == :mean, do: defaulted(infer(target, bindings, path) || type), else: type

      pin!(target, wanted, bindings, path)
    end

    check_body(inner, env, bindings, true)
  end

  # A term, or a record written in place that holds one: a value typed
  # by the other side of its comparison, part by part.
  defp holds_term?(%IR.Tuple{} = tuple), do: IR.holds_term?(tuple)
  defp holds_term?(value), do: IR.term?(value)

  # A record that a term holds is laid in the columns of the term's
  # constructor (`Herbrand.Values.Schema`), so a variable that a term
  # gives a whole record is computed from them, and an atom that only
  # tests holds no computed value.
  defp whole_record!(arg, bindings, path, own \\ nil) do
    for name <- Normal.vars(arg),
        %{matched: term, type: {:tuple, _}} <- [Map.get(bindings, name)],
        term != own do
      fault(%{
        code: :record_in_test,
        message: "`#{name}` is a record that a term holds, and stands in an atom that only tests",
        at: {path, name},
        notes: [
          "a negated atom and an atom of a count take variables and constants that a " <>
            "positive atom gives; a record inside a union value or a list is its fields"
        ],
        help: "take the record apart where the term holds it: `{a, b}` for `#{name}`"
      })
    end

    :ok
  end

  # Inside an aggregate a term stands as an atom's argument, which a
  # rewrite made the equality of a variable of its own; a term compared
  # there in any other way has no lowering.
  defp counted_term!(%IR.Var{name: "@term_" <> _}, _term, _path), do: :ok

  defp counted_term!(left, right, path) do
    fault(%{
      code: :value_operation,
      message: "a union value or a list is compared inside an aggregate",
      at: {path, spelled(left) || spelled(right)},
      notes: [
        "an aggregate's atoms may hold terms; a comparison of one there is not counted over"
      ],
      help: "write the term as the atom's argument"
    })
  end

  defp pin_atom(relation, args, path, env, bindings) do
    %{name: name, columns: columns} = columns!(relation, env)

    for {arg, column} <- Enum.zip(args, columns) do
      if IR.term?(arg),
        do: value!(arg, column.data, bindings, path, "`#{name}.#{column.name}`"),
        else: pin_column!(arg, column, name, bindings, path)
    end
  end

  # ---------------------------------------------------------------------------
  # Union values and lists
  # ---------------------------------------------------------------------------

  @doc """
  The constructor a term names where a `held` type is asked (`nil`
  where nothing asks). A term that says its union is that union's
  (`Herbrand.Values.Resolve` wrote it, of a name two unions declare);
  any other is the constructor of the one union that declares its name,
  or of the union held. `{:shared, constructors}` is a name several
  unions declare, none of them the term's own or the one held.
  """
  @spec constructor(map(), IR.Construct.t(), kind() | nil) ::
          {:ok, constructor()} | {:shared, [constructor(), ...]} | :error
  def constructor(env, %IR.Construct{constructor: name, type: said}, held \\ nil) do
    declared = Map.get(Map.get(env, :constructors, %{}), Herbrand.Name.key(name), [])

    of = fn union ->
      Enum.find(declared, &match?({:union, ^union}, lowered(&1.type)))
    end

    cond do
      declared == [] ->
        :error

      is_binary(said) ->
        with %{} = found <- of.(Herbrand.Name.key(said)) || :error, do: {:ok, found}

      match?([_only], declared) ->
        {:ok, hd(declared)}

      found = match?({:union, _}, held) && of.(Herbrand.Name.key(elem(held, 1))) ->
        {:ok, found}

      true ->
        {:shared, declared}
    end
  end

  defp lowered({:union, name}), do: {:union, Herbrand.Name.key(name)}

  # The type a name stands for, as a place holds it.
  defp held({:type, name}, env) do
    case Map.get(env, :names, %{}) do
      %{^name => %{data: data}} -> data
      names -> with %{data: data} <- Map.get(names, Herbrand.Name.key(name)), do: data
    end
  end

  defp held(_other, _env), do: nil

  defp constructor!(%IR.Construct{constructor: name, args: args} = term, bindings, path, held) do
    constructors = Map.get(bindings.env, :constructors, %{})

    case constructor(bindings.env, term, held) do
      {:ok, %{fields: fields} = constructor} when length(fields) == length(args) ->
        constructor

      {:shared, declared} ->
        unions = Enum.map_join(declared, " and of ", &"`#{name(&1.type)}`")

        fault(%{
          code: if(held == nil, do: :ambiguous_constructor, else: :term_type),
          message:
            if(held == nil,
              do:
                "`:#{name}` is a constructor of #{unions}, and nothing says which this term is of",
              else: "`:#{name}` is a constructor of #{unions}, and a `#{name(held)}` is held here"
            ),
          at: {path, ":" <> name},
          notes: [
            "a term is of the union its place asks for: the column it stands in, the field " <>
              "of the term around it, or the other side of its comparison"
          ]
        })

      {:ok, %{fields: fields, name: declared, type: union}} ->
        fault(%{
          code: :constructor_arity,
          message:
            "`:#{name}` is given #{count(length(args), "field")} and `#{name(union)}`'s " <>
              "`#{declared}` has #{length(fields)}",
          at: {path, ":" <> name},
          label:
            if(fields == [],
              do: "it has no field",
              else: "its fields are #{Enum.map_join(fields, ", ", &"`#{&1.name}`")}"
            )
        })

      :error ->
        fault(unnamed(name, constructors, path, held))
    end
  end

  # A term whose name no union declares. Where its place asks for a
  # union, the fault names it and what a value of it is made with, and
  # the nearest name is looked for among those first.
  defp unnamed(name, constructors, path, held) do
    every = for {_key, declared} <- constructors, %{name: declared} <- declared, do: declared
    note = "a tuple that opens with an atom is a union value: the constructor, then its fields"

    of =
      for {_key, declared} <- constructors,
          %{name: declared, type: type} <- declared,
          match?({:union, _}, held) and lowered(type) == lowered(held),
          do: declared

    case {held, Enum.sort(of)} do
      {{:union, _}, [_ | _] = of} ->
        %{
          code: :unknown_constructor,
          message: "no constructor of `#{name(held)}` is named `#{name}`",
          at: {path, ":" <> name},
          label: "a `#{name(held)}` is held here",
          help: nearest(name, of) || nearest(name, every),
          notes: [
            "a `#{name(held)}` is made with #{Enum.map_join(of, ", ", &"`#{&1}`")}",
            note
          ]
        }

      {nil, _none} ->
        %{
          code: :unknown_constructor,
          message: "no constructor is named `#{name}`",
          at: {path, ":" <> name},
          help: nearest(name, every),
          notes: [note]
        }

      {held, _none} ->
        %{
          code: :unknown_constructor,
          message: "no constructor is named `#{name}`, and a `#{name(held)}` is held here",
          at: {path, ":" <> name},
          help: nearest(name, every),
          notes: [note]
        }
    end
  end

  # A match gives the variables of its term the types of the fields
  # they stand in. Matches are read in the order they were found, so a
  # value one of them binds is typed before the next takes it apart.
  #
  # An equality of a variable and a term is a match too where the
  # variable has a type and no atom binds it: a variable of an inline
  # relation's head, which the relation's reader gives (`bind_head/2`).
  defp bind_matches(body, bindings) do
    Enum.reduce(body, bindings, fn
      {:compare, op, value, pattern, path}, bindings
      when op == :unify or
             (op == :eq and is_struct(value, IR.Var) and
                (is_struct(pattern, IR.Construct) or is_struct(pattern, IR.Cons) or
                   is_struct(pattern, IR.Tuple))) ->
        case infer(value, bindings, path) do
          nil ->
            bindings

          type ->
            # Each variable the match binds remembers the term that
            # gave it its value.
            bound = bind_pattern(pattern, type, bindings, path, "a term", "value")

            for {name, use} <- bound, into: bound do
              if is_map_key(bindings, name),
                do: {name, use},
                else: {name, Map.put(use, :matched, pattern)}
            end
        end

      {:aggregate, _var, _op, _target, inner, _path}, bindings ->
        bind_matches(inner, bindings)

      _other, bindings ->
        bindings
    end)
  end

  defp bind_pattern(%IR.Var{name: var}, type, bindings, path, held, field) do
    if is_map_key(bindings, var) do
      bindings
    else
      Map.put(bindings, var, %{type: type, path: path, relation: held, column: field})
    end
  end

  defp bind_pattern(%IR.Construct{args: args} = term, type, bindings, path, _held, _field) do
    constructor = constructor!(term, bindings, path, type)

    args
    |> Enum.zip(constructor.fields)
    |> Enum.reduce(bindings, fn {arg, field}, bindings ->
      bind_pattern(arg, field.data, bindings, path, ":" <> constructor.name, field.name)
    end)
  end

  defp bind_pattern(%IR.Cons{head: head, tail: tail}, {:list, name} = type, b, path, _held, _f) do
    case Map.get(b.env, :lists, %{}) do
      %{^type => element} ->
        b = bind_pattern(head, element.data, b, path, name, "head")
        bind_pattern(tail, type, b, path, name, "tail")

      _unknown ->
        b
    end
  end

  defp bind_pattern(%IR.Tuple{elements: elements}, {:tuple, types}, bindings, path, held, field)
       when length(elements) == length(types) do
    elements
    |> Enum.zip(types)
    |> Enum.reduce(bindings, fn {element, type}, bindings ->
      bind_pattern(element, type, bindings, path, held, field)
    end)
  end

  defp bind_pattern(_other, _type, bindings, _path, _held, _field), do: bindings

  # A value written where `expected` is held: a term of that type, field
  # by field, or any other value of it. `held` says what holds it.
  defp value!(%IR.Construct{args: args} = term, expected, bindings, path, held) do
    constructor = constructor!(term, bindings, path, expected)

    if expected != constructor.type do
      fault(%{
        code: :term_type,
        message:
          "`:#{constructor.name}` makes a `#{name(constructor.type)}`, and #{held} holds " <>
            "a `#{name(expected)}`",
        at: {path, spelled(term)},
        label: "a constructor of `#{name(constructor.type)}`"
      })
    end

    for {arg, field} <- Enum.zip(args, constructor.fields) do
      value!(arg, field.data, bindings, path, "`:#{constructor.name}`'s field `#{field.name}`")
    end

    :ok
  end

  defp value!(%IR.Cons{head: head, tail: tail} = cell, {:list, name} = expected, b, path, held) do
    case Map.get(b.env, :lists, %{}) do
      %{^expected => element} ->
        value!(head, element.data, b, path, "an element of `#{name}`")
        value!(tail, expected, b, path, "the rest of a `#{name}`")

      _unknown ->
        mismatch!(cell, "a list", expected, path, held)
    end
  end

  defp value!(%IR.Nil{}, {:list, _name}, _bindings, _path, _held), do: :ok

  defp value!(%struct{} = list, expected, _bindings, path, held) when struct in [IR.Cons, IR.Nil],
    do: mismatch!(list, "a list", expected, path, held)

  defp value!(%IR.Tuple{elements: elements} = tuple, expected, bindings, path, held) do
    case expected do
      {:tuple, types} when length(types) == length(elements) ->
        for {element, type} <- Enum.zip(elements, types),
            do: value!(element, type, bindings, path, "a component of #{held}")

        :ok

      _other ->
        mismatch!(tuple, "a tuple of #{count(length(elements), "value")}", expected, path, held)
    end
  end

  defp value!(%IR.Wildcard{}, _expected, _bindings, _path, _held), do: :ok

  defp value!(value, expected, bindings, path, held) do
    kind = infer(value, bindings, path)

    if kind != nil and not fits?(kind, expected),
      do: mismatch!(value, "a `#{name(defaulted(kind))}`", expected, path, held)

    pin!(value, expected, bindings, path)
  end

  @spec mismatch!(Normal.value(), String.t(), kind(), Normal.path(), String.t()) :: no_return()
  defp mismatch!(value, given, expected, path, held) do
    fault(%{
      code: :term_type,
      message: "#{given} is given where #{held} holds a `#{name(expected)}`",
      at: {path, spelled(value)}
    })
  end

  # A constant too wide for a column is said to be too wide for that column.
  defp pin_column!(arg, column, relation, bindings, path) do
    pin!(arg, column.data, bindings, path)
  catch
    {:fault, %{code: :integer_width, label: label} = fault} ->
      fault(%{fault | label: "`#{relation}.#{column.name}` is #{label}"})
  end

  # A negated atom binds nothing: a variable something else bound has the
  # column's type, and one nothing bound is the safety check's.
  defp negated_arg(%IR.Var{name: var}, column, relation, path, bindings) do
    use = %{type: column.data, path: path, relation: relation, column: column.name}

    case bindings do
      %{^var => %{type: type} = first} when type != column.data ->
        disagree!(var, with_place(first, var), use)

      _same_or_unbound ->
        :ok
    end
  end

  defp negated_arg(arg, column, relation, path, _bindings),
    do: constant!(arg, column, relation, path)

  # An aggregate's variable was bound by no column.
  defp with_place(%{relation: _relation} = first, _var), do: first
  defp with_place(first, _var), do: Map.merge(first, %{relation: "count", column: "value"})

  # A comparison with a term on a side: the other side, or the term's
  # own constructor, says which type both are of.
  defp compare_terms(op, left, right, path, bindings) do
    case infer(left, bindings, path) || infer(right, bindings, path) do
      nil ->
        fault(%{
          code: :term_type,
          message: "a list is compared, and nothing says which list type it is of",
          at: {path, spelled(left) || spelled(right)},
          notes: ["a list type is known by its name: two of one element type are two types"],
          help: "compare it with a variable that a column of the list's type binds"
        })

      type ->
        if op not in [:eq, :ne], do: unordered!(type, left, right, path)
        value!(left, type, bindings, path, "the other side of the comparison")
        value!(right, type, bindings, path, "the other side of the comparison")
    end
  end

  @spec unordered!(kind(), Normal.value(), Normal.value(), Normal.path()) :: no_return()
  defp unordered!(kind, left, right, path) do
    fault(%{
      code: code(kind, :unordered_compare),
      message: "a `#{name(defaulted(kind))}` has no order to compare by",
      at: {path, spelled(left) || spelled(right)},
      notes:
        if(value?(kind),
          do: ["union values and lists compare with `=` and `!=` only"],
          else: []
        )
    })
  end

  defp compare({constraint, _negated}, left, right, path, bindings) do
    for side <- [left, right], kind = infer(side, bindings, path), kind != :symbol do
      fault(%{
        code: code(kind, :string_test_type),
        message: "`#{constraint}` tests strings, and is given a `#{name(defaulted(kind))}`",
        at: {path, spelled(side) || Atom.to_string(constraint)}
      })
    end

    pin!(left, :symbol, bindings, path)
    pin!(right, :symbol, bindings, path)
  end

  defp compare(op, left, right, path, bindings) do
    l = infer(left, bindings, path)
    r = infer(right, bindings, path)

    if l != nil and r != nil and meeting(l, r) == nil do
      computed_argument!(left, r, path, bindings)

      fault(
        with_help(
          %{
            code: :compare_types,
            message: "a `#{name(defaulted(l))}` is compared with a `#{name(defaulted(r))}`",
            at: {path, spelled(left) || spelled(right)},
            label: "this is a `#{name(defaulted(l))}`",
            labels:
              if(spelled(right) && spelled(left),
                do: [{{path, spelled(right)}, "and this a `#{name(defaulted(r))}`"}],
                else: []
              ),
            notes: [mixed_note(l, r)]
          },
          conversion({left, l}, {right, r}, bindings)
        )
      )
    end

    kind = l || r

    if op not in [:eq, :ne] and kind != nil and not ordered?(defaulted(kind)),
      do: unordered!(kind, left, right, path)

    case merged(l, r) do
      nil ->
        :ok

      target ->
        pin!(left, defaulted(target), bindings, path)
        pin!(right, defaulted(target), bindings, path)
    end
  end

  defp ordered?(type), do: numeric?(type) or type == :symbol

  # An atom's computed argument is written out as a variable in the atom
  # and an equality (`Herbrand.IR.Compare`). Its author wrote a value in
  # a column and no comparison, so a value of another type is the
  # argument's fault, as a constant's there is.
  defp computed_argument!(%IR.Var{name: var}, kind, path, bindings) do
    with %{^var => written} <- Map.get(bindings, :arguments, %{}),
         %{^var => %{relation: relation, column: column, type: type}} <- bindings do
      fault(%{
        code: :constant_kind,
        message: "#{given(kind)} is given where `#{relation}.#{column}` holds a `#{name(type)}`",
        # The argument as written is where the source holds it.
        at: {path, written},
        label: "`#{relation}.#{column}` is a `#{name(type)}`"
      })
    end
  end

  defp computed_argument!(_value, _kind, _path, _bindings), do: :ok

  defp given(kind) when kind in [:symbol, :int_lit, :float_lit, :bool], do: "a #{written(kind)}"
  defp given(kind), do: article(kind)

  # ---------------------------------------------------------------------------
  # The head
  # ---------------------------------------------------------------------------

  defp check_head(%{args: args, head: path, columns: columns, name: relation}, b) do
    for {arg, column} <- Enum.zip(args, columns), do: head_arg(arg, column, relation, path, b)
  end

  defp head_arg(%IR.Var{name: var}, column, relation, path, bindings) do
    case bindings do
      %{^var => %{type: type}} when type != column.data ->
        if not widens_to?(type, column.data), do: head_fault(var, type, column, relation, path)

      _same_or_unbound ->
        :ok
    end
  end

  defp head_arg(
         %IR.Tuple{elements: elements},
         %{data: {:tuple, types}} = column,
         relation,
         path,
         b
       ) do
    tuple!(elements, types, "`#{relation}.#{column.name}`", path, b)
  end

  # A record where the column holds none: no value of the column's type.
  defp head_arg(%IR.Tuple{} = tuple, column, relation, path, bindings),
    do: value!(tuple, column.data, bindings, path, "`#{relation}.#{column.name}`")

  defp head_arg(%struct{} = term, column, relation, path, bindings)
       when struct in [IR.Construct, IR.Cons, IR.Nil],
       do: value!(term, column.data, bindings, path, "`#{relation}.#{column.name}`")

  defp head_arg(arg, column, relation, path, bindings) do
    kind = infer(arg, bindings, path)

    cond do
      kind == nil or fits?(kind, column.data) or widens_to?(kind, column.data) ->
        pin_column!(arg, column, relation, bindings, path)

      constant?(arg) ->
        constant!(arg, column, relation, path)

      true ->
        head_fault(spelled(arg), defaulted(kind), column, relation, path)
    end
  end

  @spec head_fault(String.t() | nil, kind(), column(), String.t(), Normal.path()) :: no_return()
  defp head_fault(token, type, column, relation, path) do
    fault(%{
      code: :head_type,
      message:
        "a `#{name(type)}` is derived where `#{relation}.#{column.name}` holds a `#{name(column.data)}`",
      at: {path, token},
      label: "this is a `#{name(type)}`",
      help: if(integer?(type) and integer?(column.data), do: narrowing_help(type, column.data))
    })
  end

  # What to write for an integer where a type that does not hold every
  # value of its own is held.
  defp narrowing_help(from, target) do
    "a `#{name(target)}` does not hold every `#{name(from)}`: `to_#{target}(x)` is the " <>
      "same number as a `#{name(target)}`, and has no value where a `#{name(target)}` " <>
      "does not hold it"
  end

  # A tuple written in a head, component by component, so that a constant
  # takes the width of its own component.
  defp tuple!(elements, types, what, path, bindings) do
    if length(elements) != length(types) do
      fault(%{
        code: :tuple_shape,
        message:
          "a tuple of #{count(length(elements), "value")} is given where #{what} holds #{count(length(types), "component")}",
        at: {path, nil}
      })
    end

    for {element, type} <- Enum.zip(elements, types) do
      case {element, type} do
        {%IR.Tuple{elements: inner}, {:tuple, inner_types}} ->
          tuple!(inner, inner_types, "a component of #{what}", path, bindings)

        {%IR.Tuple{}, _scalar} ->
          fault(%{
            code: :tuple_shape,
            message: "a tuple is given where a component of #{what} holds a `#{name(type)}`",
            at: {path, nil}
          })

        {%struct{} = term, _type} when struct in [IR.Construct, IR.Cons, IR.Nil] ->
          value!(term, type, bindings, path, "a component of #{what}")

        _value ->
          kind = infer(element, bindings, path)

          if kind != nil and not (fits?(kind, type) or widens_to?(kind, type)) do
            fault(%{
              code: :tuple_shape,
              message:
                "a `#{name(defaulted(kind))}` is given where a component of #{what} holds a `#{name(type)}`",
              at: {path, spelled(element)}
            })
          end

          pin!(element, type, bindings, path)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Values
  # ---------------------------------------------------------------------------

  @doc "The kind two kinds make together, or `nil` when they do not mix."
  @spec merge(kind(), kind()) :: kind() | nil
  def merge(same, same), do: same
  def merge(:int_lit, other), do: if(spelled_by_integers?(other), do: other)
  def merge(other, :int_lit), do: if(spelled_by_integers?(other), do: other)
  def merge(:float_lit, other) when other in [:f32, :f64], do: other
  def merge(other, :float_lit) when other in [:f32, :f64], do: other
  def merge(_one, _other), do: nil

  # The kind two kinds meet at where a rule computes with both or
  # compares them: the one they make together, or, for two integer
  # types, the narrowest that holds every value of both. `nil` where
  # they do not meet.
  defp meeting(left, right) do
    merge(left, right) || if(integer?(left) and integer?(right), do: holding(left, right))
  end

  # Whether every value of the integer type `kind` is one of `expected`,
  # so that a value of the first stands where the second is held.
  defp widens_to?(kind, expected),
    do: integer?(kind) and integer?(expected) and holding(kind, expected) == expected

  defp float?(kind), do: kind in [:f32, :f64, :float_lit]

  defp with_help(fault, nil), do: fault
  defp with_help(fault, help), do: Map.put(fault, :help, help)

  @doc """
  The narrowest integer type that holds every value of two integer
  types, or `nil` where none does (`uint64` and a signed type): the
  type two integers meet at where a rule computes with both or
  compares them, since no value of either is lost in it.
  """
  @spec holding(IR.primitive(), IR.primitive()) :: IR.primitive() | nil
  def holding(a, b) do
    %{^a => first, ^b => second} = @integers
    low = min(first.first, second.first)
    high = max(first.last, second.last)

    Enum.find(@by_width, fn type ->
      range = Map.fetch!(@integers, type)
      range.first <= low and range.last >= high
    end)
  end

  # What to write where two number types that do not meet are computed
  # with or compared: the conversion there is, by the sides' own names.
  # `nil` where a side is no number, which is another fault.
  defp conversion({left, l}, {right, r}, _bindings) do
    sides = [%{value: left, kind: l}, %{value: right, kind: r}]
    literal = Enum.find(sides, &(&1.kind in [:int_lit, :float_lit]))
    float = Enum.find(sides, &(&1.kind in [:f32, :f64]))
    integers = Enum.filter(sides, &integer?(&1.kind))

    case {literal, float, integers} do
      # A whole number written out beside a float.
      {%{kind: :int_lit, value: value}, %{}, []} ->
        written = if is_struct(value, IR.Int), do: "#{value.value}.0", else: "2.0"
        "write the whole number as a float, with its point: `#{written}`"

      # A float written out beside an integer.
      {%{kind: :float_lit}, nil, [integer]} ->
        "convert the `#{name(integer.kind)}`: `to_float(#{said(integer)})` is an `f64`"

      {nil, %{kind: :f64} = float, [integer]} ->
        "convert the `#{name(integer.kind)}`: `to_float(#{said(integer)})` is an `f64`" <>
          truncated(integer, float)

      {nil, %{kind: :f32} = float, [integer]} ->
        "`to_float` answers an `f64`, so convert both sides: `to_float(#{said(integer)})` " <>
          "and `to_float(#{said(float)})`" <> truncated(integer, float)

      {nil, %{}, []} ->
        narrow = Enum.find(sides, &(&1.kind == :f32))
        "convert the `f32`: `to_float(#{said(narrow)})` is an `f64`"

      {nil, nil, [one, other]} ->
        integers_help(one.kind, other.kind)

      _not_two_numbers ->
        nil
    end
  end

  # `trunc` answers an `int32`, so it converts a float beside one.
  defp truncated(%{kind: :int32}, float),
    do: ", or drop the float's fraction: `trunc(#{said(float)})` is a `number`"

  defp truncated(_integer, _float), do: ""

  # Two integer types that meet where a rule computes or compares do so
  # at the type that holds both, with nothing written. The two that are
  # left have none: `uint64` and a signed type.
  defp integers_help(one, other) do
    [signed, unsigned] = Enum.sort_by([one, other], &(Map.fetch!(@integers, &1).first == 0))

    "no integer type holds every `#{name(signed)}` and every `#{name(unsigned)}`, so say " <>
      "which the values are: `to_#{unsigned}(x)` of the `#{name(signed)}`, which has no " <>
      "value for a negative number, or `to_int64(x)` of the `#{name(unsigned)}`, which has " <>
      "none past an `int64`"
  end

  # What a fault of two types that do not meet says of meeting.
  defp mixed_note(left, right) do
    cond do
      integer?(defaulted(left)) and integer?(defaulted(right)) ->
        "two integer types meet at the narrowest type that holds every value of both, and " <>
          "none holds these two's"

      numeric?(defaulted(left)) and numeric?(defaulted(right)) ->
        "integers of two types meet at the type that holds both; nothing else is converted " <>
          "without being asked: an integer and a float do not mix, nor do the two floats"

      true ->
        "values of different types are never equal, and have no order"
    end
  end

  # A side as its author wrote it, where it is a variable.
  defp said(%{value: %IR.Var{} = var}), do: spelled(var) || "..."
  defp said(_computed), do: "..."

  # The types an integer constant writes a value of: the integer types,
  # and `id128`, whose values are written as the numbers their bits make.
  defp spelled_by_integers?(type), do: integer?(type) or type == :id128

  @doc "Whether a value of `kind` can stand where `expected` is held."
  @spec fits?(kind(), data()) :: boolean()
  def fits?(:int_lit, expected), do: spelled_by_integers?(expected)
  def fits?(:float_lit, expected), do: expected in [:f32, :f64]
  def fits?(kind, expected), do: kind == expected

  defp defaulted(:int_lit), do: :int32
  defp defaulted(:float_lit), do: :f32
  defp defaulted(kind), do: kind

  # The kind of a value, or `nil` when nothing it reads is bound (which
  # the safety check reports).
  defp infer(%IR.Var{name: name}, bindings, _path) do
    case bindings do
      %{^name => %{type: type}} -> type
      _unbound -> nil
    end
  end

  defp infer(%IR.BinOp{op: op, left: left, right: right} = whole, bindings, path) do
    l = infer(left, bindings, path)
    r = infer(right, bindings, path)

    # `-w` is read as `0 - w` (`Herbrand.Rules`), and of a float that zero
    # is the float's: the negation is of the type of what is negated
    # (`Herbrand.Elaborate` writes the zero out).
    l = if op == :sub and match?(%IR.Int{value: 0}, left) and float?(r), do: r, else: l

    if l != nil and r != nil and meeting(l, r) == nil do
      fault(
        with_help(
          %{
            code: :arithmetic_mixed,
            message: "arithmetic mixes a `#{name(defaulted(l))}` and a `#{name(defaulted(r))}`",
            at: {path, spelled(left) || spelled(right)},
            notes: [mixed_note(l, r)]
          },
          conversion({left, l}, {right, r}, bindings)
        )
      )
    end

    kind = merged(l, r)

    if kind != nil and not arithmetic?(op, defaulted(kind)) do
      fault(%{
        code: code(kind, :arithmetic_operand),
        message: "`#{operator(op)}` is applied to a `#{name(defaulted(kind))}`",
        at: {path, spelled(left) || spelled(whole)},
        help: if(kind == :symbol, do: "`a <> b` joins two strings")
      })
    end

    kind
  end

  defp infer(%IR.Call{name: name, args: args} = call, bindings, path)
       when is_map_key(@own_type, name) do
    {allowed, arity} = Map.fetch!(@own_type, name)

    if (arity == nil and length(args) < 2) or (arity != nil and length(args) != arity) do
      takes = if arity, do: count(arity, "argument"), else: "two arguments or more"

      fault(%{
        code: :function_arity,
        message: "`#{name}` takes #{takes} and is given #{length(args)}",
        at: {path, name}
      })
    end

    args
    |> Enum.map(fn arg ->
      argument!(arg, allowed, name, bindings, path)
      {arg, infer(arg, bindings, path)}
    end)
    |> Enum.reduce(nil, fn
      {_arg, nil}, kind ->
        kind

      {_arg, kind}, nil ->
        kind

      {arg, kind}, held ->
        # A `range` is of one type as written: its numbers are made by
        # a relation of that type (`Herbrand.Pass.Range`).
        if(name == "range", do: merge(held, kind), else: meeting(held, kind)) ||
          fault(%{
            code: :function_types,
            message:
              "`#{name}` is given a `#{name(defaulted(held))}` and a " <>
                "`#{name(defaulted(kind))}`",
            at: {path, spelled(arg) || spelled(call)},
            notes: ["the values `#{name}` takes are of one type, which is its own"],
            help:
              if(integer?(held) and integer?(kind),
                do: integers_help(held, kind),
                else:
                  "`to_float(n)` makes a float of a number, and `trunc(x)` a number of a float"
              )
          })
    end)
  end

  defp infer(%IR.Call{name: name, args: args}, bindings, path) do
    case @builtins do
      %{^name => {:variadic, allowed, result}} when args != [] ->
        Enum.each(args, &argument!(&1, allowed, name, bindings, path))
        result

      %{^name => {params, result}} when is_list(params) and length(params) == length(args) ->
        for {arg, allowed} <- Enum.zip(args, params),
            do: argument!(arg, allowed, name, bindings, path)

        result

      %{^name => signature} ->
        takes =
          case signature do
            {:variadic, _allowed, _result} -> "one argument or more"
            {params, _result} -> count(length(params), "argument")
          end

        fault(%{
          code: :function_arity,
          message: "`#{name}` takes #{takes} and is given #{length(args)}",
          at: {path, name}
        })

      _unknown ->
        fault(%{
          code: :unknown_function,
          message: "no function is named `#{name}`",
          at: {path, name},
          help: nearest(name, Map.keys(@builtins))
        })
    end
  end

  # A union value is of its constructor's type. A list is of whichever
  # list type its place asks, which it does not say itself.
  defp infer(%IR.Construct{} = term, bindings, path),
    do: constructor!(term, bindings, path, nil).type

  defp infer(%IR.Cons{}, _bindings, _path), do: nil
  defp infer(%IR.Nil{}, _bindings, _path), do: nil

  defp infer(%IR.Tuple{elements: elements}, bindings, path) do
    kinds = Enum.map(elements, &infer(&1, bindings, path))
    if nil in kinds, do: nil, else: {:tuple, Enum.map(kinds, &defaulted/1)}
  end

  defp infer({:proj, tuple, index}, bindings, path) do
    case infer(tuple, bindings, path) do
      nil ->
        nil

      {:tuple, types} when index < length(types) ->
        Enum.at(types, index)

      {:tuple, types} ->
        fault(%{
          code: :tuple_shape,
          message: "a tuple of #{count(length(types), "component")} is taken apart into more",
          at: {path, spelled(tuple)}
        })

      other ->
        fault(%{
          code: :tuple_shape,
          message: "a `#{name(defaulted(other))}` is taken apart as a tuple",
          at: {path, spelled(tuple)}
        })
    end
  end

  # A cast names a value's type and changes no value, so its operand is
  # of the type's representation already, or an integer of a type whose
  # every value the cast's type holds. A constant takes the width the
  # cast names.
  defp infer(%IR.Cast{expr: inner, type: {:resolved, target}} = cast, bindings, path) do
    case infer(inner, bindings, path) do
      nil ->
        nil

      {:tuple, _components} = kind ->
        # FlowLog compares a tuple's representation only when the operand
        # is a variable or a cast: a tuple written in place is checked
        # where it is used.
        given =
          case inner do
            %IR.Var{} -> kind
            %IR.Cast{type: {:resolved, %{data: data}}} -> data
            _built -> target.data
          end

        if given != target.data, do: cast_fault(cast, given, target, path)
        kind

      kind ->
        if not (fits?(kind, target.data) or widens_to?(kind, target.data)),
          do: cast_fault(cast, defaulted(kind), target, path)

        target.data
    end
  end

  # A cast whose type was never looked up is a value outside a rule.
  defp infer(%IR.Cast{expr: inner}, bindings, path), do: infer(inner, bindings, path)
  defp infer(%IR.Wildcard{}, _bindings, _path), do: nil
  defp infer(constant, _bindings, _path), do: literal_kind(constant)

  @spec cast_fault(IR.Cast.t(), kind(), map(), Normal.path()) :: no_return()
  defp cast_fault(%IR.Cast{expr: inner}, given, target, path) do
    held =
      if name(target.data) == target.name,
        do: "`#{target.name}`",
        else: "`#{target.name}`, which is a `#{name(target.data)}`"

    fault(%{
      code: :cast_representation,
      message: "`as` reads a `#{name(given)}` as #{held}",
      at: {path, spelled(inner) || "as"},
      label: "this is a `#{name(given)}`",
      notes: [
        "a cast names a value's type and changes no value: it is between types of one " <>
          "representation, or from an integer type to one that holds its every value"
      ],
      help:
        cond do
          target.data == :symbol and numeric?(given) ->
            "`to_string(n)` makes a string of a number"

          integer?(given) and integer?(target.data) ->
            narrowing_help(given, target.data)

          true ->
            nil
        end
    })
  end

  defp argument!(arg, allowed, function, bindings, path) do
    kind = infer(arg, bindings, path)

    if kind != nil and not Enum.any?(allowed, &fits?(kind, &1)) do
      fault(%{
        code: code(kind, :function_types),
        message:
          "`#{shown(function)}` is given a `#{name(defaulted(kind))}` and takes #{one_of(allowed)}",
        at: {path, spelled(arg) || shown(function)},
        label: "this is a `#{name(defaulted(kind))}`",
        help:
          if(function == "cat" and numeric?(defaulted(kind)),
            do: "`to_string(n)` makes a string of a number"
          )
      })
    end
  end

  defp shown("cat"), do: "<>"
  defp shown(function), do: function

  defp one_of([type]), do: "a `#{name(type)}`"

  defp one_of(types) do
    cond do
      types == [:f32, :f64] -> "a float"
      :id128 in types -> "a string, a number, a boolean or an id"
      :symbol in types and :bool in types -> "a string, a number or a boolean"
      :symbol in types -> "a string or a number"
      :bool in types -> "a number or a boolean"
      Enum.all?(types, &integer?/1) -> "an integer"
      true -> "a number"
    end
  end

  defp arithmetic?(op, type) when op in [:band, :bor, :bxor, :bshl, :bshr, :bshru],
    do: integer?(type)

  defp arithmetic?(_op, type), do: numeric?(type)

  defp operator(:add), do: "+"
  defp operator(:sub), do: "-"
  defp operator(:mul), do: "*"
  defp operator(:div), do: "/"
  defp operator(:mod), do: "%"
  defp operator(:pow), do: "^"
  defp operator(op), do: Atom.to_string(op)

  # What to say of a constant its place cannot hold: the type that does
  # hold it, only where one does. A constant past every integer type is
  # told so, where the code's own advice would send it to `int64`.
  defp wider(value, target) do
    cond do
      Enum.all?(@integers, fn {_type, range} -> value not in range end) ->
        "no integer type holds it: write a number the column's type holds"

      target == :int32 and value in @integers.int64 ->
        "an `int64` column holds it"

      true ->
        nil
    end
  end

  # Gives every integer constant of a value the width `target` asks, which
  # it must fit. A function's arguments take their own types' widths.
  defp pin!(%IR.Int{value: value} = constant, target, _bindings, path) do
    case Map.put(@integers, :id128, @id_range) do
      %{^target => range} ->
        if value not in range do
          first..last//_ = range

          fault(%{
            code: :integer_width,
            message: "#{value} does not fit a `#{name(target)}`",
            at: {path, spelled(constant)},
            label: "a `#{name(target)}`, which holds #{first} to #{last}",
            help: wider(value, target)
          })
        end

      _not_an_integer_type ->
        :ok
    end
  end

  # Arithmetic is at the type its operands meet at, which is the width
  # of its constants: an operand of a narrower type is widened to it,
  # and keeps its own constants at its own width. Arithmetic of
  # constants alone is at the width its place asks.
  defp pin!(%IR.BinOp{left: left, right: right} = whole, target, bindings, path) do
    own = own(whole, target, bindings, path)
    pin!(left, own, bindings, path)
    pin!(right, own, bindings, path)
  end

  # The arguments of `min`, `max` and `range` have the call's own type.
  defp pin!(%IR.Call{name: name, args: args} = call, target, bindings, path)
       when is_map_key(@own_type, name) do
    own = own(call, target, bindings, path)
    for arg <- args, do: pin!(arg, own, bindings, path)
    :ok
  end

  defp pin!(%IR.Call{args: args}, _target, bindings, path) do
    for arg <- args,
        kind = infer(arg, bindings, path),
        do: pin!(arg, defaulted(kind), bindings, path)

    :ok
  end

  defp pin!(%IR.Tuple{elements: elements}, {:tuple, types}, bindings, path) do
    for {element, type} <- Enum.zip(elements, types), do: pin!(element, type, bindings, path)
    :ok
  end

  defp pin!(%IR.Cast{expr: inner}, target, bindings, path),
    do: pin!(inner, target, bindings, path)

  defp pin!(_other, _target, _bindings, _path), do: :ok

  # The type a value computes at: its own where its operands say one,
  # and its place's where they are constants.
  defp own(value, target, bindings, path) do
    case infer(value, bindings, path) do
      kind when kind in [nil, :int_lit, :float_lit] -> target
      kind -> kind
    end
  end

  # ---------------------------------------------------------------------------
  # By name
  # ---------------------------------------------------------------------------

  # Structure has been checked: what is left is two names for one
  # structure meeting at a variable, a comparison or a head column.
  defp by_name(rule, env, given) do
    bindings = name_atoms(rule.body, env, %{})
    bindings = name_matches(rule.body, env, bindings)
    bindings = name_extremes(rule.body, env, bindings)
    name_body(rule.body, env, bindings)
    members_body(rule.body, env, bindings)

    for {arg, column} <- Enum.zip(rule.args, rule.columns) do
      member!(arg, column.tid, env, bindings, rule.head)

      # A variable the reader gives is the reader's to answer for.
      case widening(arg, column.tid, Map.put(env, :given, given), bindings) do
        nil ->
          :ok

        {:computed, value, expected} ->
          computed!(value, expected, rule, column, env)

        {found, expected} ->
          if nominal?(found, env) or nominal?(expected, env),
            do: narrowing!(arg, found, expected, rule, column, env)

          fault(%{
            code: :head_type,
            message:
              "a `#{name(found)}` is derived where `#{rule.name}.#{column.name}` holds a `#{name(expected)}`",
            at: {rule.head, spelled(arg)},
            notes: ["two named types are two types, even when they hold the same fields"]
          })
      end
    end
  end

  defp name_atoms(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:atom, :positive, relation, args, path}, bindings ->
        %{name: name, columns: columns} = columns!(relation, env)

        args
        |> Enum.zip(columns)
        |> Enum.reduce(bindings, &name_arg(&1, name, path, env, true, &2))

      {:aggregate, _var, _op, _target, inner, _path}, bindings ->
        name_atoms(inner, env, bindings)

      _other, bindings ->
        bindings
    end)
  end

  # A match names the variables of its term by the fields they stand in.
  defp name_matches(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:compare, :unify, value, pattern, path}, bindings ->
        tid = single(value, env, bindings)
        pattern |> name_pattern(tid, env, path, bindings) |> refined(pattern, tid, env)

      # A term whose variables are all bound is compared with the value
      # that holds it, which is the same join.
      {:compare, :eq, %IR.Var{} = value, %struct{} = pattern, _path}, bindings
      when struct in [IR.Construct, IR.Tuple] ->
        refined(bindings, pattern, single(value, env, bindings), env)

      {:compare, :eq, %struct{} = pattern, %IR.Var{} = value, _path}, bindings
      when struct in [IR.Construct, IR.Tuple] ->
        refined(bindings, pattern, single(value, env, bindings), env)

      {:aggregate, _var, _op, _target, inner, _path}, bindings ->
        name_matches(inner, env, bindings)

      _other, bindings ->
        bindings
    end)
  end

  # A match of a value some column holds is a join: a variable an atom
  # put in a column of the parent type, standing in a field of a subtype,
  # is of the subtype, as where two columns join.
  defp refined(bindings, _pattern, nil, _env), do: bindings

  defp refined(bindings, %IR.Var{name: var}, tid, env) do
    case bindings do
      %{^var => %{type: type} = first} when type != tid ->
        if nominal?(tid, env) and widens?(tid, type, env),
          do: Map.put(bindings, var, %{first | type: tid}),
          else: bindings

      _named ->
        bindings
    end
  end

  defp refined(bindings, %IR.Construct{args: args} = term, tid, env) do
    case constructor(env, term, held(tid, env)) do
      {:ok, %{fields: fields}} when length(fields) == length(args) ->
        args
        |> Enum.zip(fields)
        |> Enum.reduce(bindings, fn {arg, field}, bindings ->
          refined(bindings, arg, field.tid, env)
        end)

      _unknown ->
        bindings
    end
  end

  defp refined(bindings, %IR.Tuple{elements: elements}, tid, env) do
    case env.tuples do
      %{^tid => components} when length(components) == length(elements) ->
        elements
        |> Enum.zip(components)
        |> Enum.reduce(bindings, fn {element, component}, bindings ->
          refined(bindings, element, component, env)
        end)

      _unknown ->
        bindings
    end
  end

  defp refined(bindings, _other, _tid, _env), do: bindings

  defp name_pattern(%IR.Var{name: var}, tid, _env, path, bindings) when tid != nil,
    do: Map.put_new(bindings, var, %{type: tid, path: path, relation: "a term", column: "value"})

  defp name_pattern(%IR.Construct{args: args} = term, tid, env, path, bindings) do
    case constructor(env, term, held(tid, env)) do
      {:ok, %{fields: fields}} when length(fields) == length(args) ->
        args
        |> Enum.zip(fields)
        |> Enum.reduce(bindings, fn {arg, field}, bindings ->
          name_pattern(arg, field.tid, env, path, bindings)
        end)

      _unknown ->
        bindings
    end
  end

  defp name_pattern(%IR.Cons{head: head, tail: tail}, {:type, name} = tid, env, path, bindings) do
    case Map.get(env, :lists, %{}) do
      %{{:list, ^name} => element} ->
        bindings = name_pattern(head, element.tid, env, path, bindings)
        name_pattern(tail, tid, env, path, bindings)

      _unknown ->
        bindings
    end
  end

  defp name_pattern(%IR.Tuple{elements: elements}, tid, env, path, bindings) do
    case env.tuples do
      %{^tid => components} when length(components) == length(elements) ->
        elements
        |> Enum.zip(components)
        |> Enum.reduce(bindings, fn {element, component}, bindings ->
          name_pattern(element, component, env, path, bindings)
        end)

      _unknown ->
        bindings
    end
  end

  defp name_pattern(_other, _tid, _env, _path, bindings), do: bindings

  defp name_arg({%IR.Var{name: var}, column}, relation, path, env, bind?, bindings) do
    use = %{type: column.tid, path: path, relation: relation, column: column.name}

    case bindings do
      %{^var => first} ->
        case meet(first.type, column.tid, env) do
          nil ->
            if nominal?(first.type, env) or nominal?(column.tid, env),
              do: siblings!(var, first, use, env),
              else: disagree!(var, first, use)

          type when bind? ->
            Map.put(bindings, var, %{first | type: type})

          _type ->
            bindings
        end

      _unbound when bind? ->
        Map.put(bindings, var, use)

      _unbound ->
        bindings
    end
  end

  defp name_arg(_constant, _relation, _path, _env, _bind?, bindings), do: bindings

  defp name_body(body, env, bindings) do
    Enum.each(body, fn
      {:atom, :negative, relation, args, path} ->
        %{name: name, columns: columns} = columns!(relation, env)

        args
        |> Enum.zip(columns)
        |> Enum.reduce(bindings, &name_arg(&1, name, path, env, false, &2))

      {:compare, _op, left, right, path} ->
        l = single(left, env, bindings)
        r = single(right, env, bindings)

        if l != nil and r != nil and meet(l, r, env) == nil and not widened?(l, r, env) do
          if nominal?(l, env) or nominal?(r, env), do: compared!(left, right, l, r, path, env)

          fault(%{
            code: :compare_types,
            message: "a `#{name(l)}` is compared with a `#{name(r)}`",
            at: {path, spelled(left) || spelled(right)},
            notes: ["two named types are two types, even when they hold the same fields"]
          })
        end

      {:aggregate, _var, _op, _target, inner, _path} ->
        name_body(inner, env, bindings)

      _positive_atom ->
        :ok
    end)
  end

  # ---------------------------------------------------------------------------
  # Closed types
  # ---------------------------------------------------------------------------

  # Every string a body writes where a closed type is held: as an atom's
  # argument, in a term or a record there, beside a value of the type in
  # a comparison or a match, and under a cast to the type.
  defp members_body(body, env, bindings) do
    if map_size(Map.get(env, :members, %{})) > 0 do
      Enum.each(body, fn
        {:atom, _sign, relation, args, path} ->
          %{columns: columns} = columns!(relation, env)

          for {arg, column} <- Enum.zip(args, columns),
              do: member!(arg, column.tid, env, bindings, path)

        {:compare, op, left, right, path} when is_atom(op) ->
          member!(right, single(left, env, bindings), env, bindings, path)
          member!(left, single(right, env, bindings), env, bindings, path)

        {:compare, _string_test, left, right, path} ->
          member!(left, nil, env, bindings, path)
          member!(right, nil, env, bindings, path)

        {:aggregate, _var, _op, target, inner, path} ->
          if target, do: member!(target, nil, env, bindings, path)
          members_body(inner, env, bindings)
      end)
    end
  end

  # A value written where the type `tid` is held (`nil` where no named
  # type is known): each string of it that stands where a closed type is
  # held is one of the type's members. A cast says its own type.
  defp member!(%IR.Str{value: value} = constant, tid, env, _bindings, path) do
    with {type, members} <- closed_type(tid, env), false <- value in members do
      fault(%{
        code: :closed_member,
        message: "#{inspect(value)} is no member of the closed type `#{name(type)}`",
        at: {path, spelled(constant)},
        label: "a `#{name(type)}` is held here",
        notes: ["`#{name(type)}` is one of " <> Enum.map_join(members, ", ", &inspect/1)],
        help: nearest(value, members)
      })
    else
      _member_or_open -> :ok
    end
  end

  defp member!(%IR.Cast{expr: inner, type: {:resolved, %{tid: tid}}}, _tid, env, bindings, path),
    do: member!(inner, tid, env, bindings, path)

  defp member!(%IR.Tuple{elements: elements}, tid, env, bindings, path) do
    components =
      case env.tuples do
        %{^tid => components} when length(components) == length(elements) -> components
        _unknown -> Enum.map(elements, fn _ -> nil end)
      end

    for {element, component} <- Enum.zip(elements, components),
        do: member!(element, component, env, bindings, path)

    :ok
  end

  defp member!(%IR.Construct{args: args} = term, tid, env, bindings, path) do
    fields =
      case constructor(env, term, held(tid, env)) do
        {:ok, %{fields: fields}} when length(fields) == length(args) -> Enum.map(fields, & &1.tid)
        _unknown -> Enum.map(args, fn _ -> nil end)
      end

    for {arg, field} <- Enum.zip(args, fields), do: member!(arg, field, env, bindings, path)
    :ok
  end

  defp member!(%IR.Cons{head: head, tail: tail}, tid, env, bindings, path) do
    element =
      with {:type, name} <- tid,
           %{tid: element} <- Map.get(Map.get(env, :lists, %{}), {:list, name}) do
        element
      else
        _unknown -> nil
      end

    member!(head, element, env, bindings, path)
    member!(tail, tid, env, bindings, path)
  end

  # Anything else holds its strings in places of no named type; a cast
  # inside it still says its own.
  defp member!(%struct{} = value, _tid, env, bindings, path)
       when struct in [IR.BinOp, IR.Call] do
    for part <- IR.parts(value), do: member!(part, nil, env, bindings, path)
    :ok
  end

  defp member!({:proj, _inner, _index}, _tid, _env, _bindings, _path), do: :ok
  defp member!(_other, _tid, _env, _bindings, _path), do: :ok

  # The closed type a named type is or descends from, with its members.
  defp closed_type(nil, _env), do: nil

  defp closed_type(tid, env) do
    case Map.get(env, :members, %{}) do
      %{^tid => members} ->
        {tid, members}

      _open ->
        case env.parents do
          %{^tid => parent} -> closed_type(parent, env)
          _root -> nil
        end
    end
  end

  # The least or greatest of one value is one of the values, and has its
  # type; a count or a sum is a new number, of no nominal type. An
  # aggregate inside another is named first, since a target may read it.
  defp name_extremes(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:aggregate, var, op, target, inner, path}, bindings ->
        bindings = name_extremes(inner, env, bindings)

        with true <- op in [:min, :max] and target != nil,
             type when type != nil <- single(target, env, bindings) do
          Map.put(bindings, var, %{type: type, path: path, relation: "#{op}", column: "value"})
        else
          _no_identity -> bindings
        end

      _other, bindings ->
        bindings
    end)
  end

  # ---------------------------------------------------------------------------
  # Nominal subtypes
  # ---------------------------------------------------------------------------

  defp nominal?(tid, env), do: is_map_key(env.parents, tid)

  defp root(tid, env) do
    case env.parents do
      %{^tid => parent} -> root(parent, env)
      _root -> tid
    end
  end

  @spec siblings!(String.t(), map(), map(), env()) :: no_return()
  defp siblings!(var, first, later, env) do
    fault(%{
      code: :nominal_meet,
      message:
        "two nominal types meet in `#{var}`: `#{name(first.type)}` and `#{name(later.type)}`",
      at: {later.path, var},
      label: "`#{var}` is `#{name(later.type)}` here (`#{later.relation}.#{later.column}`)",
      labels: [
        {{first.path, var},
         "`#{var}` is `#{name(first.type)}` here (`#{first.relation}.#{first.column}`)"}
      ],
      notes: [same_representation(first.type, later.type, env)],
      help: relate(first.type, later.type, var, env)
    })
  end

  @spec compared!(Normal.value(), Normal.value(), tid(), tid(), Normal.path(), env()) ::
          no_return()
  defp compared!(left, right, l, r, path, env) do
    fault(%{
      code: :nominal_compare,
      message: "`#{name(l)}` is compared with `#{name(r)}`",
      at: {path, spelled(left) || spelled(right)},
      label: "this is `#{name(l)}`",
      labels:
        if(spelled(left) && spelled(right),
          do: [{{path, spelled(right)}, "and this `#{name(r)}`"}],
          else: []
        ),
      notes: [same_representation(l, r, env)],
      help: relate(l, r, spelled(left) || "x", env)
    })
  end

  @spec narrowing!(Normal.value(), tid(), tid(), map(), column(), env()) :: no_return()
  defp narrowing!(arg, found, expected, rule, column, env) do
    token = spelled(arg)
    value = if is_struct(arg, IR.Var), do: token, else: "x"

    {notes, help} =
      if widens?(expected, found, env) do
        every =
          "every `#{name(expected)}` is a `#{name(found)}`, and not every `#{name(found)}` is a `#{name(expected)}`"

        # A cast to a sealed type is `H0507` and one to a closed type
        # `H0508`: the way to one is a relation that holds it.
        case sealing(expected, env, guarded(env)) do
          [] ->
            {[every],
             "read `#{value}` from a column that is `#{name(expected)}`, or write " <>
               "`as(#{value}, #{name(expected)})` if it is one"}

          [{type, makers} | _] ->
            {notes, kind} =
              if closed_only?(type, env),
                do: {[closed_note(type, env)], "closed"},
                else: {sealed_notes(type, makers, env), "sealed"}

            {[every | notes],
             "read `#{value}` from a column that is `#{name(expected)}`: " <>
               "`as(#{value}, #{name(expected)})` is refused, since `#{name(type)}` is #{kind}"}
        end
      else
        {[same_representation(found, expected, env)], relate(found, expected, value, env)}
      end

    fault(%{
      code: :nominal_head,
      message:
        "`#{name(found)}` is derived where `#{rule.name}.#{column.name}` holds `#{name(expected)}`",
      at: {rule.head, token},
      label: "this is `#{name(found)}`",
      notes: notes,
      help: help
    })
  end

  defp same_representation(a, b, env) do
    case {root(a, env), root(b, env)} do
      {same, same} ->
        "`#{name(a)}` and `#{name(b)}` are both `#{name(same)}` values and are different " <>
          "types: a column of one never joins a column of the other"

      {_one, _other} ->
        "`#{name(a)}` and `#{name(b)}` are different types"
    end
  end

  # How to go from one nominal type to the other: through a relation the
  # program declares with a column of each, when there is one (which of
  # them is meant is the author's to say), or by a cast.
  defp relate(a, b, value, env) do
    cast = "or, if the one value is meant as both, write `as(#{value}, #{name(b)})`"
    both = "a column of `#{name(a)}` and a column of `#{name(b)}`"

    case relating(a, b, env) do
      [] ->
        "join through a relation that has #{both} to go from one to the other; #{cast}"

      [relation] ->
        "`#{relation}` has #{both}: join through it to go from one to the other; #{cast}"

      relations ->
        "#{listed(relations)} each have #{both}: join through the one that relates them " <>
          "as you mean; #{cast}"
    end
  end

  defp listed(relations) do
    {last, first} = List.pop_at(Enum.map(relations, &"`#{&1}`"), -1)
    Enum.join(first, ", ") <> " and " <> last
  end

  # A few relations holding both types, the narrowest first: a small
  # relation is the likelier to say how the two relate.
  defp relating(a, b, env) do
    candidates =
      for {_key, %{name: relation, columns: columns}} <- env.relations,
          Enum.any?(columns, &(&1.tid == a)) and Enum.any?(columns, &(&1.tid == b)),
          do: {length(columns), relation}

    candidates |> Enum.sort() |> Enum.take(3) |> Enum.map(&elem(&1, 1))
  end

  # The named type of a value that is one variable, cast or component.
  defp single(%IR.Cast{type: {:resolved, %{tid: tid}}}, _env, _bindings), do: tid

  defp single(%IR.Var{name: name}, _env, bindings) do
    case bindings do
      %{^name => %{type: type}} -> type
      _unbound -> nil
    end
  end

  defp single({:proj, tuple, index}, env, bindings) do
    with type when type != nil <- single(tuple, env, bindings),
         %{^type => components} <- env.tuples do
      Enum.at(components, index)
    else
      _no_components -> nil
    end
  end

  defp single(_other, _env, _bindings), do: nil

  # `{found, expected}` when a head value's named type is not the
  # column's nor a subtype of it.
  defp widening(%IR.Tuple{elements: elements} = tuple, expected, env, bindings) do
    case env.tuples do
      %{^expected => components} ->
        elements
        |> Enum.zip(components)
        |> Enum.find_value(fn {element, component} ->
          widening(element, component, env, bindings)
        end)

      _not_a_tuple ->
        widening_single(tuple, expected, env, bindings)
    end
  end

  # A term's fields are head values of the fields' types.
  defp widening(%IR.Construct{args: args} = term, expected, env, bindings) do
    case constructor(env, term, held(expected, env)) do
      {:ok, %{fields: fields}} ->
        args
        |> Enum.zip(fields)
        |> Enum.find_value(fn {arg, field} -> widening(arg, field.tid, env, bindings) end)

      _unknown ->
        nil
    end
  end

  defp widening(%IR.Cons{head: head, tail: tail}, {:type, name} = expected, env, bindings) do
    case Map.get(env, :lists, %{}) do
      %{{:list, ^name} => element} ->
        widening(head, element.tid, env, bindings) || widening(tail, expected, env, bindings)

      _unknown ->
        nil
    end
  end

  defp widening(%struct{}, _expected, _env, _bindings) when struct in [IR.Cons, IR.Nil], do: nil
  defp widening(arg, expected, env, bindings), do: widening_single(arg, expected, env, bindings)

  defp widening_single(arg, expected, env, bindings) do
    case single(arg, env, bindings) do
      nil ->
        if computed?(arg, env) and sealed?(expected, env), do: {:computed, arg, expected}

      found ->
        cond do
          widens?(found, expected, env) ->
            nil

          # An integer widened into the column is a number of the
          # column's representation that no column of its type gave.
          wider?(found, expected, env) ->
            if sealed?(expected, env), do: {:computed, arg, expected}

          true ->
            {found, expected}
        end
    end
  end

  # Whether the two are integer types of two representations, which the
  # check by structure has let meet at the type that holds both. One
  # that is a plain integer type says nothing of what its numbers are,
  # and is compared with any; two nominal types are two kinds of thing
  # whatever their widths.
  defp widened?(left, right, env) do
    wider?(left, right, env) and not (nominal?(left, env) and nominal?(right, env))
  end

  defp wider?(found, expected, env) do
    from = root(found, env)
    to = root(expected, env)
    from != to and integer?(from) and integer?(to)
  end

  # A value no column vouches for: arithmetic, a function's value, or a
  # variable that only an aggregate or a range gives a value. A constant
  # is the author's own word, and a variable an inline relation's reader
  # gives is checked where the reader is.
  defp computed?(%struct{}, _env) when struct in [IR.BinOp, IR.Call], do: true
  defp computed?({:proj, _tuple, _index}, _env), do: true
  defp computed?(%IR.Var{name: name}, env), do: not is_map_key(Map.get(env, :given, %{}), name)
  defp computed?(_other, _env), do: false

  defp sealed?(tid, env), do: sealing(tid, env, guarded(env)) != []

  @spec computed!(Normal.value(), tid(), map(), column(), env()) :: no_return()
  defp computed!(value, expected, rule, column, env) do
    [{type, makers} | _] = sealing(expected, env, guarded(env))

    if closed_only?(type, env) do
      fault(%{
        code: :closed_value,
        message:
          "a computed value is derived where `#{rule.name}.#{column.name}` holds " <>
            "`#{name(expected)}`, and `#{name(type)}` is closed",
        at: {rule.head, spelled(value)},
        label: "no column of `#{name(type)}` gave this",
        notes: [closed_note(type, env)]
      })
    else
      fault(%{
        code: :sealed_value,
        message:
          "a computed value is derived where `#{rule.name}.#{column.name}` holds " <>
            "`#{name(expected)}`, and `#{name(type)}` is sealed",
        at: {rule.head, spelled(value)},
        label: "no column of `#{name(type)}` gave this",
        notes: sealed_notes(type, makers, env)
      })
    end
  end

  defp widens?(same, same, _env), do: true

  defp widens?(sub, sup, env) do
    case env.parents do
      %{^sub => parent} -> widens?(parent, sup, env)
      _root -> false
    end
  end

  defp meet(a, b, env) do
    cond do
      widens?(a, b, env) -> a
      widens?(b, a, env) -> b
      true -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Suggestions
  # ---------------------------------------------------------------------------

  @doc """
  A `help` line naming the candidate nearest to `name` by edit distance,
  or `nil` when none is near enough to be what was meant.
  """
  @spec nearest(String.t(), [String.t()]) :: String.t() | nil
  def nearest(name, candidates) do
    length = String.length(name)
    limit = if length <= 3, do: 1, else: max(2, div(length, 3))

    candidates
    |> Enum.uniq()
    |> Enum.map(&{distance(name, &1), &1})
    |> Enum.filter(fn {distance, candidate} -> distance <= limit and candidate != name end)
    |> Enum.min(fn -> nil end)
    |> case do
      nil -> nil
      {_distance, candidate} -> "did you mean `#{candidate}`?"
    end
  end

  # Levenshtein's distance, a row at a time.
  defp distance(a, b) do
    b = String.graphemes(b)

    a
    |> String.graphemes()
    |> Enum.reduce(Enum.to_list(0..length(b)), fn char, [first | _] = row ->
      {next, _diagonal} =
        b
        |> Enum.zip(Enum.zip(row, tl(row)))
        |> Enum.reduce({[first + 1], nil}, fn {other, {diagonal, above}}, {[left | _] = acc, _} ->
          cost = if char == other, do: 0, else: 1
          {[Enum.min([left + 1, above + 1, diagonal + cost]) | acc], nil}
        end)

      Enum.reverse(next)
    end)
    |> List.last()
  end
end
