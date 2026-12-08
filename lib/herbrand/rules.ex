defmodule Herbrand.Rules do
  @moduledoc """
  Datalog rules written as an Elixir module.

      defmodule Atlas.Reach do
        use Herbrand.Rules

        include Atlas.Edges

        @doc "Every node `to` that `from` reaches."
        relation reaches(from: symbol, to: symbol)

        rule reaches(f, t), do: edge(f, t)

        rule reaches(f, t) do
          reaches(f, m)
          edge(from: m, to: t)
        end

        output reaches, file: "reaches.csv"
      end

  The module's statements, in source order, become `Herbrand.IR`, which the
  module answers as data:

    * `__herbrand__(:ir)` — a `Herbrand.IR.Program` holding the statements,
      includes unresolved and atoms as written (by position or by field);
    * `__herbrand__(:spans)` — the line each statement, rule head and body
      literal starts on, by node id (`t:Herbrand.IR.id/0`);
    * `__herbrand__(:docs)` — each relation's `@doc`, by statement id;
    * `__herbrand__(:file)` — the module's source file, relative to the
      directory it was compiled from (a linked program names it as it
      is found from the directory the program is linked in);
    * `__herbrand__(:includes)` — the modules it includes, in order;
    * `__herbrand__(:digest)` — a digest of all of the above, which
      changes when a statement or the line of one does;
    * `__herbrand__(:shape)` — the IR's structs as they were when the
      module was compiled (`Herbrand.IR.shape/0`), by which the linker
      tells a module of a stale build.

  A module stands alone. The macros read nothing but their own arguments
  and the module's own attributes, so `include Other.Module` records a
  name and creates no compile-time dependency, and an atom is not checked against its relation's
  declaration here. `Herbrand.Link` joins modules into a whole program and
  does that.

  ## Statements

  A module holds these, in any order. Each feature named here has a
  section of its own below.

    * `include Some.Module` — that module's statements, in this place.
      The name is taken as written: aliases are not expanded.
    * `relation name(field: type, ...)` — a relation that rules and
      facts derive. An `@doc` just before it is the relation's, not a
      function's. Its options:

        * `library: true` — the relation is vocabulary for programs
          outside the project (tests, a user's own program): the
          project's check does not report that no output depends on
          it, and its columns keep the types they are declared with
          (`Herbrand.Nominal`);
        * `shared: true` — one program derives it and others read what
          that one wrote ("A shared relation");
        * `prefer: [by: [:field, ...]]` — a preference among its rules'
          tiers ("Preference");
        * `inline: true` — it is written into the rules that read it
          ("Inline relations");
        * `demand: [:key, ...]` — it is derived only for the keys asked
          of it, and declares the relation `name_asked` of those keys
          ("Demand");
        * `private: true` — only this module names it ("A private
          relation").

    * `input name(field: type, ...)` — a relation read from outside the
      program, declared where it is said to be an input. No rule derives
      it, and it takes `library: true` as a relation does.
    * `output name`, `output name, file: "rows.csv"` — a relation a
      solve writes. `limit name, rows` stops a solve as the relation
      outgrows that many rows.
    * `type name :: ...` — a named type, written as the program
      declares it (`EtsTable`, or `ets_table`):

        * `record(field: type, ...)` — a record, built and taken apart
          as a tuple;
        * `subtype(symbol)` — a nominal subtype: the same values as its
          parent's, and a type of its own. A column of one subtype
          never joins a column of another, and takes a value of its
          parent only through `as/2`;
        * `one_of("permanent", "transient")` — a closed type: a subtype
          of `symbol` whose values are the members it lists. A string
          written where the type is held and misspelt is an error
          (`H0505`) and not a rule that never fires, no rule makes
          a value of it by a cast of a value or by a computation
          (`H0508`), and an input's rows are refused where they are
          given for a string there that is no member;
        * `subtype(symbol), made_by: [relation, ...]` — a sealed
          subtype: a value of it is given by an input, stated by a
          fact, or made by a rule of a relation named, which alone may
          write `as(value, name)` or a constant where its head holds
          the type (`H0507`). `made_by: []` leaves its values to the
          inputs and the facts;
        * `circle(r: number) | square(side: number)` — a union, and
          `list(symbol)` a list ("Union values and lists"), either with
          `bound: n` for how many values of it a solve may build.

    * `rule head do ... end` — one body literal per line. `rule head, do:
      literal` for a one-line body, `rule [head, head] do ... end` for
      several heads. `rule head, derives_input: true do ... end` says the
      rule adds rows to an input relation on purpose, which is otherwise
      a warning; say why in a comment above it. `rule head, tier: 1 do
      ... end` puts the rule in a later tier of its relation's
      preference.
    * `fact name(args)`, and `facts name: [{...}, {...}]` for consecutive
      rows of one relation. Both are the same facts in the same order.
    * `component Name do ... end` holds relations, types, rules, facts
      and instances. `instance walk = Name` instantiates one, and its
      relations are `walk.reaches(f, t)`, nested
      `runs.walk.reaches(e, h)`. A component leaves two kinds of thing
      to its instance. A relation: `instance walk = Name, edge: calls`
      gives the component's `edge` the rows of `calls` ("Giving an
      instance its relations"). And a type: `type node` in a component
      is a type parameter, which `instance walk = Name[node: func_id]`
      gives a type, and `type node, default: symbol` one an instance
      may leave out. `component Name, extends: Parent do ... end` is
      `Parent` with more members: the parent's statements, then its
      own.

  A column's type is `symbol`, `number`, `int64` or another of FlowLog's
  primitives, a declared type's name, or `record(field: type, ...)`; a
  lattice column is `min(type)` or `max(type)`, and a column typed
  `witness(type)` is carried with the relation's lattice value
  ("Witnesses").

  `number` is a 32-bit integer (`int32`), from -2,147,483,648 to
  2,147,483,647: wide enough for a count or a level, and not for an
  amount in thousandths, a time in milliseconds or a size in bytes,
  which are `int64`. The other integers are `int8`, `int16`, `uint8`,
  `uint16`, `uint32` (`unsigned`) and `uint64`; `f64` and `f32`
  (`float`) are the floats. A column holds its type's values and no
  others: an input's row with a number outside its column's type is
  refused where the rows are given, with the type to declare for it,
  and arithmetic whose result leaves its type has no value, so the rule
  derives no row from it.

  Arithmetic and comparisons are of values of one type. Integers of
  two types meet with nothing written, wherever no value can be lost:
  the operands of an operator, the sides of a comparison and the
  values of `min` and `max` are at the narrowest type that holds every
  value of both (a `number` and an `int64` at `int64`, a `number` and
  a `uint32` at `int64`), and an integer fills a head's column of a
  type that holds every value of its own. An integer constant takes
  the type of what it meets.

  Each operator meets its own two operands. `1000 * q * p`, with `q` a
  `number` and `p` an `int64`, multiplies `1000 * q` as `number`s and
  the product by `p` as `int64`s, so where `1000 * q` may leave a
  `number`, name `q` the wider type first: `1000 * as(q, int64) * p`.
  `as(x, type)` of an integer names it a type that holds every value
  of its own, and changes no value.

  Nothing else is converted without being asked (`H0407`, `H0404`,
  `H0414`). A type that may not hold the number is reached by a
  function named for it, `to_int8(x)`, `to_int16`, `to_int32`,
  `to_int64`, `to_uint8`, `to_uint16`, `to_uint32` and `to_uint64`:
  the same number at that type, and no value where the type does not
  hold it, so the rule derives no row there, as it derives none from
  arithmetic that leaves its type. `uint64` and a signed type have no
  type that holds both, and one side is converted. An atom's column
  binds or tests a variable at the column's own type (`H0401`): two
  columns of two integer types are two variables, compared. An
  integer and a float do not meet either: `to_float(x)` is the `f64`
  of any number and `trunc(x)` the `number` of a float.

  ## Atoms

  `spawn_call(caller: f, kind: "spawn_link")` names its fields; a field
  left out is a wildcard, and `ready()` reads no field at all.
  `reaches(f, t)` gives every field by position, which the linker allows
  for relations of at most three columns. An atom never mixes the two.

  An argument that is not read is `_`, or `_` with a word for what is
  skipped (`_owner`), as Elixir names a value it leaves unread. Either
  stands as an atom's argument or a tuple's component and nowhere a
  value is read, and a rule writes each such name once: two `_owner`
  would be two arguments that join nothing, where Elixir would hold
  them equal, so the rule is refused and says to write `owner`.

  An argument of an atom that binds may be an expression: `level_xp(l +
  1, next)` reads the rows of `level_xp` whose first column is `l + 1`,
  and `own_gap("Equip/" <> item, gap)` those whose first is the item's
  name after `Equip/`. It is `level_xp(value, next)` and `value = l +
  1`, the variable named for the field where the argument names one:
  the atom binds the column, and the equality holds it to the
  expression's value. The expression reads its variables and the atom
  binds none of them, so each has its value from another literal, as a
  comparison's do, and a rule that leaves one unbound is refused at the
  expression. An expression of a type the column does not hold is
  refused at the argument, as a constant there is (`H0402`): `held(id:
  i, pos: "a" <> i)` gives a string where `held.pos` holds a `number`.

  The atoms that bind are a rule's positive atoms and the atoms of an
  aggregate's body, which takes an expression the same way: the
  equality of `count(level_xp(l + 1, _))` is in the aggregate's body,
  where it counts nothing more, since the column's value follows from
  `l`. A negated atom binds nothing, and has no column to hold to a
  computed value (`H0610`): the value is read from a relation that
  holds it as a column, and the negation stands beside that atom.

      relation next_level(level: number, next: number)
      rule next_level(l, l + 1), do: level_xp(l, _)

      rule top_level(l) do
        next_level(l, next)
        not level_xp(next, _)
      end

  ## Literals

    * an atom, or `not atom`;
    * `a or b`, and `a and b` inside a group, with parentheses as needed
      (Elixir's `=` binds more loosely than `or`, so an equality in a
      group is written `(x = y) or ...`);
    * comparisons `!= < <= > >=`, and equality as `=` or `==`: both are
      the one equality, which binds as well as tests;
    * `matches?(text, "regex")` (the whole of `text` matches the regular
      expression, not a part of it) and `contains?(text, part)`, and
      `not` of either. Both take the text first, as `String.contains?/2`
      does.

  ## Expressions

  Variables, integers, floats (`1.5`, written out by the macro with no
  exponent), strings, `true` and `false`; `+ - * /` and `**`, with
  `div(a, b)` the same division as `/` and `rem(a, b)` its remainder
  (on integers `/` truncates toward zero and `rem` has the sign of `a`,
  as Elixir's do); `band(a, b)`, `bor`, `bxor`, `bshl`, `bshr`, `bshru`
  and `bnot(a)` on integers, with Elixir's `&&&`, `|||`, `<<<`, `>>>`,
  `bsl` and `bsr` as other spellings of the same; `-x` is `0 - x`, of a float `0.0 - x`;
  `a <> b` concatenates (`cat(a, b)` is the same); `to_string(x)`,
  `strlen(x)` (a count of characters), `min(a, b)`, `max(a, b)`,
  `to_float(x)`, `trunc(x)` (a float's whole part), and the language's
  other functions, each called by its name: `to_number(s)` (text read
  as a `number`), `substr(s, start, length)`, the conversion to each
  integer type above (`to_int64(n)`), `hash(a, ...)`, and the ids'
  `hash128(a, ...)`, `id_with(id, n, m)` and `id_low(id)`. Those are
  all of them, and a rule module declares no function of its own: any
  other name called is refused (`H0412`), with the nearest that is one.
  `Herbrand.Vocabulary.functions/0` holds each with the types it takes
  and answers, `docs/herbrand/reference.md` ("Expressions") says what
  each is, and `Herbrand.explain/1` lists them under `H0412`;
  `x = range(a, b)` gives `x` each whole
  number from `a` toward `b`, and not `b`; `{a, b}` builds a tuple or
  takes one apart, where `_` skips a component, and as an argument of
  a positive atom it takes apart the record the column holds
  (`row({table, _, key})` is `row(record)` and `record = {table, _,
  key}`, the variable named for the field where the argument names
  one, and a record inside it taken apart by an equality of its own);
  any other expression there holds the column to its value (see
  "Atoms");
  `{:name, a, b}` is a
  union value and `[a | rest]` a list (see "Union values and lists"
  below); `count(atom(...))` counts an atom's matches, as in `n =
  count(edge(from: f))`, and `sum`, `mean`, `min` and `max` take `over:` (see
  "Aggregates" below); `as(x, type)` is `x` read
  as another type of the same representation, which a nominal subtype
  needs where two of them meet on purpose (`v = as(f, instr_id)`), or
  an integer as a wider integer type (`as(n, int64)`).

  A module attribute is the constant it holds. `@quest_cost` in a rule
  or a fact is the value the attribute has at that place in the module,
  as it is in the module's own Elixir, so a number that a rule and the
  host's code both need is written once:

      @quest_cost 3

      rule earned(who, points) do
        player(who)
        points = @quest_cost * count(done(who, quest))
      end

  The value is one the language writes as a constant: an integer, a
  float, a string or a boolean. An attribute that holds anything else (a
  list, an atom, a map), or that is not set above the statement, is
  refused there, by its name and by what it holds. A rule has no test
  of membership, so a list of values is a relation's facts, read as an
  atom.

  A statement's own constants read an attribute the same way: a limit's
  rows, an output's file, a rule's tier, a type's `bound:`, a list's
  `max:` and a closed type's members. A budget that several relations
  are held to is then written once, with what it protects:

      # Past this the closure does not finish in the time a solve has.
      @closure_rows 500_000

      limit reaches, @closure_rows
      limit calls, @closure_rows

  ## Aggregates

  An aggregate is a value over the matches of a body of its own: atoms,
  comparisons and string tests joined by `and`.

      n = count(edge(from: f, to: t))
      total = sum(w, over: employee(dept: d, wage: w) and w > 0)
      usual = mean(v, over: employee(dept: d, wage: v))
      first = min(rank, over: breaks(site, kind, other) and type_order(other, rank))
      last = max(l, over: joined(site: s, last: l))

  A variable the body shares with the rest of the rule picks the group
  that is counted. Every other variable the body names is one of the
  things counted: two matches are two only where they give those
  variables different values, and `_` is no variable. So `count(edge(f,
  _))` is 0 or 1, and `count(edge(f, t))` counts the edges. A variable
  two aggregates of one rule both name is shared with the rule too, and
  an atom outside them binds it (`H0607`): aggregates that each range
  over their own name it apart.

  A `sum` is of integers or of floats, and is exact either way: the
  targets are added as the numbers they are, and the total is then held
  to its type, once. An integer total outside its type has no value; a
  float total is the float nearest it. So a sum does not depend on the
  order its matches are met in, on any engine's rounding on the way, or
  on a partial sum that leaves the type and comes back:

      relation value(of: symbol, coins: f64)

      rule value(o, v) do
        recipe(o)
        v = sum(to_float(q) * p, over: ingredient(o, i, q) and sells(i, p))
      end

  A `mean` is of numbers of any type and is a float, whatever they
  are: their sum as the numbers they are, over how many they are,
  rounded once to the nearest float. It is an `f64`, or an `f32` where
  the column or the comparison it stands in is one, and like a `min`
  or a `max` it has no value over no match, where a `sum` is 0.

  `min(a, b)` and `max(a, b)` of two values or more are no aggregates:
  they are the least and the greatest of the values given.

  ## A shared relation

  One program's output is often another's input: a stage derives the
  call graph once and writes it to a file, and every later program reads
  that file. Such a relation is declared once, `shared: true`, in a
  module both programs include:

      defmodule Atlas.Shared do
        use Herbrand.Rules

        @doc "Every call from one function to another."
        relation call_edge(caller: symbol, callee: symbol), shared: true
      end

  It is not declared an `input`. What it is in a program is worked
  out as the program is linked (`Herbrand.Link`): where a rule or a fact
  derives it, it is a derived relation; where none does, it is an input
  of that program, read from outside exactly as though the module
  declared it `input call_edge(...)`. A rule marked `derives_input: true` adds
  rows to it and leaves it an input. Only a relation declared at the top
  level is shared, never a component's.

  A relation that is not shared and not an input, that some rule reads
  and nothing derives, is a fault in a program declared with
  `Herbrand.Program` (`H0312`): it would be empty in every solve, which
  is what a declaration left out of step looks like.

  ## A private relation

  A module that other modules include offers some of its relations and
  derives them from others that are its own working. `private: true`
  says which are its own:

      @doc "A call `f` makes itself, by where the call is."
      relation own_call(func: symbol, site: symbol), private: true

  A rule, a fact, a directive or an instance's binding of another
  module that names a private relation does not link (`H0110`), and the
  error is at the name. So the relation can be renamed, retyped or
  taken out by reading its own module and no other.

  The name is the module's own too. In a linked program a private
  relation is named with its module (`Herbrand.Link.private_name/2`:
  `my_app_rules_calls.own_call`, as an instance's relation is named
  with its instance), so a module that includes this one may declare a
  relation `own_call` of its own, private or not, and a module that
  adds a private relation takes no name from whoever includes it. The
  module's statements write `own_call`; inside one of its components
  the name is the private relation unless the component, or one it
  inherits, declares a member `own_call`. The longer name is what an
  engine's text and files have, what a solve's answer names the
  relation by where the module outputs it, and what a diagnostic of the
  linked program may say. Code that reads a program's relations back
  for an author asks for the name the module wrote
  (`Herbrand.Link.written_name/2`, and
  `Herbrand.Link.private_relation/2` for the module with it) and does
  not take the longer name apart itself.

  A demanded relation that is private keeps the relation of its keys
  private with it: only its own module asks for it, and another module
  asks through a relation this one offers. A private relation is
  declared at the top level, and is neither `library: true` nor
  `shared: true`, which each say who else reads it.

  Privacy is a property of rule modules, held where they are linked. A
  program built or extended as data (a probe that adds an output for
  every relation of a linked program, say) names any relation the
  program has, by the name it has there: that door is meant.

  ## A library module

  `use Herbrand.Rules, library: true` says the module is written for
  programs outside the project too, such as components a user's own
  program instantiates over its own relations. Every relation it
  declares is a library relation, as though each said `library: true`.

  ## Preference

  A relation often has a good way to find a row and a fallback for
  where the good way finds none: the call site a wait happens at, and
  an empty site where no call is in hand. `prefer:` says so once, on
  the relation, where a negation in each fallback rule would say it
  again:

      relation wait_site(func: symbol, mod: symbol, site: symbol),
        prefer: [by: [:func, :mod]]

      rule wait_site(f, m, id), do: sync_site(f, m, id)

      rule wait_site(f, m, ""), tier: 1 do
        waits_on(f, m)
      end

  `by:` names the columns that say which rows compete: the rows that
  agree on them are one group (`by: []` makes one group of every row).
  Each rule is in a tier, 0 unless it says `tier: n`, and facts are in
  tier 0. Of the rows the rules derive for a group, the relation holds
  those of the earliest tier that derives any: every site `sync_site`
  knows, and the empty one only for a pair it knows none for. Tiers
  are not a lattice and rows of one tier never compete, so a group may
  hold several rows.

  A relation with a preference has no lattice column, is no input and
  is derived inside no recursion (`Herbrand.Check`, `H0801` to `H0805`;
  `docs/herbrand/semantics.md`, "Preference"): inside one, the
  fallback's rule says what it falls back from, `not known(...)` of a
  relation below the recursion. `Herbrand.Pass.Prefer` lowers a
  preference to negations for an engine that does not hold
  preferences.

  ## Witnesses

  A lattice column keeps the least or greatest value of a group and
  forgets which row gave it. A column typed `witness(type)` remembers:

      relation nearest(root: symbol, func: symbol, depth: min(number), via: witness(symbol))

      rule nearest(root: r, func: r, depth: 0, via: r), do: root(r)

      rule nearest(root: r, func: h, depth: d + 1, via: g) do
        nearest(root: r, func: g, depth: d)
        call_edge(g, h)
      end

  The relation holds one row for each value of its other columns
  (`root` and `func` here), as any lattice relation does: of the rows
  derived for them, the one with the best lattice value, and among
  those with that value, the one whose witnesses are least, compared
  in the order the columns are declared. Which row is found first
  never matters. Witnesses are of numbers or strings.

  Inside the recursion that derives the relation a witness is not
  final, so a rule there may only carry it: every witness of an atom
  into the same witness of the head, with the head's lattice value the
  atom's, or that plus or minus a constant (`H0809`). A rule after the
  recursion reads witnesses as any column. `Herbrand.Pass.Witness`
  lowers them for an engine whose lattices are of one column.

  ## Union values and lists

  A union type names its constructors, each with named, typed fields,
  and a list type its element's type. Either may hold values of its own
  type:

      type context ::
             canonical(function: symbol)
             | called(site: symbol, caller: context)

      type factors :: list(symbol)
      type size :: record(coefficient: number, factors: factors)

  A constructor with no field is written `nothing()`. Both are declared
  at the top level, by name. A type is known by its name: two list
  types of one element are two types.

  Two unions may each declare a constructor of one name
  (`type where :: at(site: symbol) | nowhere()` beside `type place ::
  at(x: number, y: number) | nowhere()`). A term names its constructor
  and not its union, and is of the union its place asks for: the column
  of the atom, head or fact it stands in, the field of the term around
  it, or the other side of its comparison. Where no place says, `as`
  does (`as({:nowhere}, place)`), and a term that nothing gives a union
  is refused (`H1111`).

  A type that holds itself has values without end, and a recursion that
  builds a value around one it reads may never be done. Two bounds make
  such a solve answer that a bound was reached instead:

      type factors :: list(symbol, max: 6)        # at most six elements
      type context :: canonical(function: symbol) | called(site: symbol, caller: context),
           bound: 1_000_000                        # at most a million contexts in a solve

  No row is dropped at a bound: a solve that would pass one answers no
  rows at all, and names the type. The checker warns of a recursion
  that grows a value of a type with neither (`H1116`).

  In a rule a union value is a tuple that opens with its constructor's
  name, and a list is a list:

      {:called, site, caller}       # the constructor, then its fields in order
      {:canonical, "main"}
      []                            # the empty list
      [head | tail]                 # a cell
      [a, b]                        # two cells and the empty list
      [{size, name} | rest]         # a cell of a list of records

  Such a term stands in a head, where it is the value it spells; on
  either side of `=` or `!=`; and as an atom's argument, in a body too,
  where it matches the rows whose column holds a value of that spelling
  and gives its variables their values. `_` skips a field:

      rule depth({:called, site, caller}, d + 1) do
        active({:called, site, caller})
        depth(caller, d)
      end

      rule second(list, x), do: named(list, [_, x | _])

  A value held apart from a constructor's term with `_` in it is none
  the term spells, which is how a rule says "not of this constructor":

      rule moves(site, source) do
        reads(site, source)
        source != {:param, _}
      end

  Values compare with `=` and `!=` only, and the term of a negated atom
  names no variable of its own. A negated atom and a counted one take
  what a positive atom gives: no computed field in their terms, and no
  record that a term holds whole (take it apart where the term holds
  it, `[{size, name} | _]`). Decoded rows hold the same terms
  (`Herbrand.Values`), so a rule reads as its rows read in Elixir.

  Elixir reads a list of two-element tuples that each open with an atom
  as a keyword list, and a lone keyword list in an atom names fields.
  So `seen([{:opaque, ""}])` reads as `seen(opaque: "")`: name the
  field (`seen(values: [{:opaque, ""}])`) or write the tail
  (`seen([{:opaque, ""} | []])`).

  `Herbrand.Pass.Constructors` lowers both for an engine that holds a
  value as an id.

  ## Inline relations

  A relation declared `inline: true` is a name for a condition, and is
  never computed: a rule that reads it means what it would with the
  relation's rules written in its place.

      relation known(size: size, value: number), inline: true

      rule known(size, value) do
        size = {value, []}
        value > 0
      end

      rule fits(left, right) do
        demand(left, right)
        known(left, one)
        known(right, other)
        one <= other
      end

  Its rules may leave their heads' variables to the rule that reads
  them, as `known` leaves `size`: nothing in `known` could list every
  size, and nothing has to. A relation of several rules stands for
  either of them. It is a relation all the same: an atom of it gives
  each column a value of the column's type, as any atom does, and an
  integer of another type than the column's is refused (`H0401`),
  narrower or wider. So no inline relation is a condition of numbers
  of any width: name a value the column's type before the atom
  (`wide = as(x, int64)`), or declare a relation for each type. In its
  rule, a variable of the head that no atom binds is given the value
  an equality holds it to where a reader leaves it, so that value is
  one the variable's column holds (`H0414`): `as(v, number) = x`
  compares, and `v = to_int8(x)` converts. An inline relation is no input, no output and no
  lattice, reads itself through no chain of inline relations, and is
  read by `not` or inside an aggregate only where its rules stand alone
  (`Herbrand.Check`, `H0901` to `H0904`). `Herbrand.Pass.Inline` writes
  the rules in for an engine.

  ## Demand

  A relation that is costly to derive whole, and is read only for some
  keys, says so where it is declared:

      relation site_request(func: func_id, site: instr_id, mod: symbol),
        demand: [:func]

      rule site_request(f, s, m), do: call_site(f, s, m)

      rule site_request_asked(h), do: handler(h)

  `demand: [:func]` names the columns a reader asks by, and declares
  the relation of the keys asked for: `site_request_asked(func:
  func_id)`, a column for each key column, of its type, in the key's
  order. `site_request` is derived only for the functions that relation
  holds: each of its rules is read with `site_request_asked(f)` in its
  body, `f` what the rule's head has in the key column, and a fact of
  it holds where its key is asked for.

  The relation of the keys takes each key column's type as it is
  declared, a nominal type among them: `site_request_asked.func` is a
  `func_id`. A rule that asks with a value it holds as the parent type
  (a `symbol` read out of a wider column) derives a narrower type than
  it holds and is refused as any such rule is (`H0503`); it says the
  value is one with a cast, `rule site_request_asked(as(f, func_id)),
  do: named(f)`, where the type takes a cast (a sealed or closed type
  takes none: read the key from a column of the type).

  The demanded relation owns the relation of its keys. Nothing else
  declares it, so a `demand:` that is dropped leaves every rule that
  asked naming a relation that is not there, which is an error; and a
  demanded relation that is read and that nothing asks for is an error
  too (`H1001`), since it would hold no row in any solve.

  `site_request_asked` is otherwise a relation as any other. An
  analysis asks by a rule of it; a recursion asks for what it reads
  next by a rule that reads it; an instance of a component is asked
  through its own (`rule walk.reaches_asked(n), do: entry(n)`, or a
  binding). Nothing is asked for that no rule asks for.

  Several relations asked for by one question (an axes' sizes and its
  names, say) each have a relation of keys, and one of them is the
  question's: the others take its keys by a rule,

      rule names_spelled_asked(axes), do: sizes_spelled_asked(axes)

  The copy runs one way. Whoever asks `sizes_spelled_asked` asks for
  both; whoever asks `names_spelled_asked` asks for the names alone,
  and no check says so, since each relation is asked for by something.
  So the module that declares them says which relation's keys are the
  question (in the `@doc` of the relations, and by offering that one to
  other modules and keeping the rest private, which makes asking the
  wrong one `H0110`), and an asker asks that one. One relation of keys
  that several relations name is not built.

  A rule that reads a demanded relation at a key nothing asked for
  reads no row, so `not site_request(f, _, _)` holds there, and a count
  of `site_request` at `f` is 0. A rule that negates or counts a
  demanded relation at a key it brings therefore says in its own body
  that the key is asked for, and is warned of where it does not
  (`H1007`): beside the negation stands `site_request_asked(f)`, an
  atom of `site_request` at `f`, or the atom a rule of
  `site_request_asked` asks by. Reading `site_request_asked(f)` asks
  for nothing: it holds the rule to the functions something asked for.

  For a count the literal goes inside it, `count(site_request(f, s, _)
  and site_request_asked(f))`, which counts the same rows, since
  `site_request` holds none at any other `f`. Beside the count it would
  hold the whole rule to the keys asked for, and where the count ranges
  over the key it would also make the key the rule's, one row for each
  where there was one count of all: another rule. A count that ranges
  over the key (`count(handler(h) and site_request(h, _, _))`, `h`
  nowhere else in the rule) counts the rows there are, and is not
  warned of.

  A rule of the relation leaves the guard to the declaration (`H1008`
  warns of one that writes it beside other literals), and may leave a
  key's variable to it: the guard binds it, and where the head takes
  the key apart (a list's cell, a union's value, a record) it binds the
  variables of the parts:

      relation appended(left: names, right: names, whole: names),
        demand: [:left, :right]

      rule appended([name | rest], right, [name | whole]) do
        appended(rest, right, whole)
      end

  is read with `appended_asked([name | rest], right)` in its body,
  which gives `name`, `rest` and `right` their values. A variable
  inside a computation (`n + 1`) is the body's to bind, as anywhere. A
  rule has a body, so one that holds of every key asked for writes the
  guard alone (`rule site_request(f, "", "none"), do:
  site_request_asked(f)`). `Herbrand.Pass.Demand` writes the guards in
  for an engine.

  ## Giving an instance its relations

  A component reads relations it leaves to whoever instantiates it: the
  edges a walk follows, the nodes it starts from. An instance gives
  them where it is made:

      component Reach do
        relation edge(from: symbol, to: symbol)
        relation seed(node: symbol)
        relation reaches(node: symbol)
        rule reaches(n), do: seed(n)

        rule reaches(t) do
          reaches(f)
          edge(f, t)
        end
      end

      instance walk = Reach, edge: calls, seed: entry

  `edge: calls` means the rule `rule walk.edge(from, to), do:
  calls(from, to)`, column for column, and is checked as that rule: the
  two have as many columns, of types a rule could copy. The relation is
  one of the scope the instance is made in, another instance's
  (`seed: other.reaches`) or, inside a component, the component's own.
  A member takes rows from rules as well (`rule walk.seed(n), do: ...`),
  and a member that takes other columns, or only some rows, is given
  them by a rule. An instance gives relations only to members its
  component reads and does not derive (`Herbrand.Check`, `H0205` to
  `H0207`).

  A binding costs nothing where the program is lowered for an engine
  (`Herbrand.Pass`): a member that a binding alone fills is not kept,
  and the instance reads the relation itself.

  ## What is checked here

  Only what one rule shows: the shape of every statement and literal, an
  option a statement does not take (refused with the options it does,
  which are one table with the rest of the language's words,
  `Herbrand.Vocabulary`), an atom mixing positions and names, a head
  variable no body literal binds (unless the module declares the head's
  relation `inline: true`, when its reader may bind it), a variable of
  an expression that is an atom's argument and that no other literal
  binds, a module attribute that holds no constant, and a variable used once (a warning: write `_`, or `_name` to
  keep the word, or leave the field out). A failure is a `CompileError`
  at the statement's line.
  """

  alias Herbrand.IR

  # The macros below build the IR's structs as they expand, so a rule
  # module holds each struct in the shape it had when this module was
  # last built. A struct a function names is a dependency on the struct
  # alone, which Mix follows late: it builds this module again only once
  # it has seen the struct change, by which time it has already built
  # the rule modules again with the macros of the build before (they
  # depend on the IR's file through this module), and nothing builds
  # them a third time. They were left holding statements of the old
  # shape, which whatever reads them as it compiles (a host that embeds
  # its rules' text) fails on until a forced build.
  #
  # Asking the IR's module a question here, as this module compiles, is
  # a dependency Mix follows at once: a change to the IR's file builds
  # this module in the same pass, and the rule modules wait for it.
  IR = IR.module_info(:module)

  # The language's words are one table (`Herbrand.Vocabulary`), read
  # here as this module compiles: what a statement, an option, a
  # primitive type or an operator is, the macros below take from it.
  alias Herbrand.Vocabulary

  @locals_without_parens Vocabulary.locals_without_parens()
  @primitives Vocabulary.primitives()
  @compare_ops Vocabulary.comparisons()
  @arith_ops Vocabulary.arithmetic()
  @arith_calls Vocabulary.arithmetic_functions()
  @aggregates Vocabulary.aggregates()
  @string_constraints Vocabulary.string_tests()

  @doc """
  The statement macros, as the `locals_without_parens` a formatter needs
  to leave them without parentheses
  (`Herbrand.Vocabulary.locals_without_parens/0`).
  """
  @spec locals_without_parens() :: keyword(arity())
  def locals_without_parens, do: @locals_without_parens

  @doc "Whether `module` is a loaded rule module."
  @spec rules?(module()) :: boolean()
  def rules?(module) when is_atom(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__herbrand__, 1)
  end

  @doc """
  The facts a rule module states of `relation`, as rows: each fact's
  columns in the order the relation declares them, each a value as
  Elixir holds one (`t:Herbrand.Values.value/0`), in the order the
  module states them.

      defmodule MyApp.Rules.Options do
        use Herbrand.Rules

        relation option_key(function: symbol, key: symbol, position: number)

        facts option_key: [
                {"sum", "axes", 1},
                {"sum", "keep_axes", 1}
              ]
      end

      Herbrand.Rules.facts(MyApp.Rules.Options, :option_key)
      #=> [["sum", "axes", 1], ["sum", "keep_axes", 1]]

  A value is text for a `symbol`, an integer, a float or a boolean for
  a number or a `bool`, a tuple that starts with the constructor's name
  for a union's value (`{:mfa, "Mod", "name", 1}`), a list for a list's,
  and a tuple of the fields' values for a record's: what
  `Herbrand.Program.given/2` takes for a row, so a table read here can
  be given back.

  A fact written by field (`fact option_key(function: "sum", key:
  "axes", position: 1)`) is read in the same order, which its
  relation's declaration gives: the module's own, or that of a module
  it includes.

  It reads the module's own statements, outside its components: a table
  a module includes is asked of the module that states it. A relation
  the module states no fact of has no rows. Host code that words a
  message from the rules' own tables reads them here, and needs nothing
  of `Herbrand.IR`.

  Called in another module's body (a table read into a module
  attribute), it waits for the rule module to be compiled, in whatever
  order a build reaches the two.

  Raises `ArgumentError` for a module that is no rule module, and for
  a fact written by field of a relation nothing the module reaches
  declares.
  """
  @spec facts(module(), atom() | String.t()) :: [[Herbrand.Values.value()]]
  def facts(module, relation)
      when is_atom(module) and (is_atom(relation) or is_binary(relation)) do
    compiled_rules!(module)
    name = to_string(relation)

    for %IR.Fact{relation: ^name, args: args} <- module.__herbrand__(:ir).statements,
        do: args |> in_declared_order(module, name) |> Enum.map(&constant/1)
  end

  # A fact's arguments in the order its relation declares its columns. A
  # fact written by field (`fact edge(from: "a", to: "b")`) holds them as
  # written, so the declaration is read: the module's own, or that of a
  # module it includes.
  defp in_declared_order(args, _module, _relation) when is_list(args), do: args

  defp in_declared_order({:named, named}, module, relation) do
    fields = declared_fields(module, relation)
    given = Map.new(named)

    for field <- fields do
      case given do
        %{^field => value} ->
          value

        _left_out ->
          raise ArgumentError,
                "a fact of `#{relation}` in #{inspect(module)} gives no value for " <>
                  "`#{field}`, so it is no row: a fact names every column"
      end
    end
  end

  defp declared_fields(module, relation) do
    case declared_in([module], relation, %{}) do
      %IR.Relation{fields: fields} ->
        Enum.map(fields, & &1.name)

      nil ->
        raise ArgumentError,
              "#{inspect(module)} states a fact of `#{relation}` by field, and neither it " <>
                "nor a module it includes declares the relation, so the fact's columns " <>
                "have no order to be read in"
    end
  end

  defp declared_in([], _relation, _seen), do: nil

  defp declared_in([module | rest], relation, seen) do
    if is_map_key(seen, module) do
      declared_in(rest, relation, seen)
    else
      compiled_rules!(module)

      found =
        Enum.find(
          module.__herbrand__(:ir).statements,
          &match?(%IR.Relation{name: ^relation}, &1)
        )

      found ||
        declared_in(module.__herbrand__(:includes) ++ rest, relation, Map.put(seen, module, true))
    end
  end

  @doc """
  The relations a rule module declares, in the order it declares them:
  each one's name, its columns with their types, and whether the module
  names it an input or an output.

      Herbrand.Rules.relations(MyApp.Rules.Options)
      #=> [%{name: :option_key, input?: false, output?: false,
      #=>    columns: [function: :symbol, key: :symbol, position: :int32]}]

  A column's type is as `Herbrand.IR` holds one
  (`t:Herbrand.IR.column_type/0`): a primitive by its name (`:symbol`,
  `:int32` for `number`), a declared type as `{:named, "where"}`, a
  lattice column as `{:min, type}`. For host code that must agree with
  a relation's columns (a table of findings, a relation written to
  match another) and would otherwise repeat them.

  It reads the module's own statements, as `facts/2` does, and waits
  for the module's compilation as it does. Raises `ArgumentError` for a
  module that is no rule module.
  """
  @spec relations(module()) :: [
          %{
            name: atom(),
            columns: [{atom(), IR.column_type()}],
            input?: boolean(),
            output?: boolean()
          }
        ]
  def relations(module) when is_atom(module) do
    compiled_rules!(module)
    statements = module.__herbrand__(:ir).statements
    inputs = for %IR.Input{relation: name} <- statements, into: MapSet.new(), do: name
    outputs = for %IR.Output{relation: name} <- statements, into: MapSet.new(), do: name

    for %IR.Relation{name: name, fields: fields} <- statements do
      %{
        name: String.to_atom(name),
        columns:
          for(%IR.Field{name: field, type: type} <- fields, do: {String.to_atom(field), type}),
        input?: MapSet.member?(inputs, name),
        output?: MapSet.member?(outputs, name)
      }
    end
  end

  @doc """
  The relations a rule module or a module it includes names in an
  `input` statement, each once, in the order the modules are reached
  (the module itself, then what it includes, in the order written): the
  inputs a host may give rows to (`Herbrand.Program.given/2`) in the
  program the module links to.

      Herbrand.Rules.inputs(MyApp.Rules.Options)
      #=> [:threshold, :edge]

  It reads each module's own statements, as `relations/1` does, and
  links nothing, so a host can check the names of the rows it was
  handed before it runs anything: a row for a relation that is not
  here is a name misspelt. An input the linker adds for a shared
  relation another program derives (`Herbrand.Link`, "Computed
  inputs") is not written in any module and is not listed. Inputs
  declared inside a component are a member's, and are not listed
  either.

  Raises `ArgumentError` for a module that is no rule module, as for
  one it includes.
  """
  @spec inputs(module()) :: [atom()]
  def inputs(module) when is_atom(module) do
    {names, _seen} = inputs_of([module], [], %{})
    names |> Enum.reverse() |> Enum.uniq() |> Enum.map(&String.to_atom/1)
  end

  defp inputs_of([], names, seen), do: {names, seen}

  defp inputs_of([module | rest], names, seen) when is_map_key(seen, module),
    do: inputs_of(rest, names, seen)

  defp inputs_of([module | rest], names, seen) do
    compiled_rules!(module)

    own =
      for %IR.Input{relation: name} <- module.__herbrand__(:ir).statements, reduce: names do
        names -> [name | names]
      end

    {names, seen} =
      inputs_of(module.__herbrand__(:includes), own, Map.put(seen, module, true))

    inputs_of(rest, names, seen)
  end

  # A rule module, compiled: inside a compilation this waits for a
  # module the build has not reached yet (`Code.ensure_compiled/1`),
  # where `Code.ensure_loaded?/1` answers that there is none, so that a
  # body which read a rule module's tables compiled or failed by the
  # order of the build.
  defp compiled_rules!(module) do
    unless match?({:module, ^module}, Code.ensure_compiled(module)) and
             function_exported?(module, :__herbrand__, 1) do
      raise ArgumentError, "#{inspect(module)} is no rule module (`use Herbrand.Rules`)"
    end

    :ok
  end

  # A fact's argument as the value it is. A fact holds constants alone.
  defp constant(%IR.Int{value: value}), do: value
  defp constant(%IR.Str{value: value}), do: value
  defp constant(%IR.Bool{value: value}), do: value
  defp constant(%IR.Float{text: text}), do: text |> Float.parse() |> elem(0)
  defp constant(%IR.Nil{}), do: []
  defp constant(%IR.Cons{head: head, tail: tail}), do: [constant(head) | constant(tail)]

  defp constant(%IR.Tuple{elements: elements}),
    do: elements |> Enum.map(&constant/1) |> List.to_tuple()

  defp constant(%IR.Cast{expr: expr}), do: constant(expr)

  defp constant(%IR.Construct{constructor: constructor, args: args}),
    do: List.to_tuple([String.to_atom(constructor) | Enum.map(args, &constant/1)])

  defp constant(other) do
    raise ArgumentError, "a fact holds constants, and this is none: #{inspect(other)}"
  end

  defmacro __using__(opts) do
    library? =
      case options!(:use, "`use Herbrand.Rules`", opts, __CALLER__) do
        [] -> false
        [library: library?] when is_boolean(library?) -> library?
        other -> not_options(:use, "`use Herbrand.Rules`", other, __CALLER__)
      end

    quote do
      # `rule/1` is there to say what a rule with no body lacks.
      import Herbrand.Rules, only: unquote(@locals_without_parens ++ [rule: 1])
      Module.put_attribute(__MODULE__, :herbrand_frames, [[]])
      Module.put_attribute(__MODULE__, :herbrand_library, unquote(library?))
      @before_compile Herbrand.Rules
    end
  end

  defmacro __before_compile__(env) do
    statements =
      case Module.get_attribute(env.module, :herbrand_frames) do
        [top] -> Enum.reverse(top)
        _open -> fail(env, "a component is never closed")
      end

    Module.delete_attribute(env.module, :herbrand_frames)
    Module.delete_attribute(env.module, :herbrand_library)
    demanded = demanded(statements)
    inline = inline_relations(statements)
    own = own_relations(statements, Enum.any?(statements, &is_struct(&1.statement, IR.Include)))
    lone_heads(statements, {inline, demanded, own}, env)
    bound_heads!(statements, {inline, demanded, own}, env.file)
    {spans, docs} = tables(statements, [], {%{}, %{}})
    program = %IR.Program{statements: Enum.map(statements, & &1.statement)}
    file = Path.relative_to_cwd(env.file)
    includes = for %IR.Include{unit: unit} <- program.statements, do: unit
    digest = :crypto.hash(:sha256, :erlang.term_to_binary({program, spans, docs, file}))

    quote do
      @doc false
      @spec __herbrand__(:ir) :: Herbrand.IR.Program.t()
      @spec __herbrand__(:spans) :: %{Herbrand.IR.id() => pos_integer()}
      @spec __herbrand__(:docs) :: %{Herbrand.IR.id() => String.t()}
      @spec __herbrand__(:file) :: Path.t()
      @spec __herbrand__(:includes) :: [module()]
      @spec __herbrand__(:digest) :: binary()
      @spec __herbrand__(:shape) :: binary()
      def __herbrand__(:shape), do: unquote(IR.shape())
      def __herbrand__(:ir), do: :erlang.binary_to_term(unquote(pack(program)))
      def __herbrand__(:spans), do: :erlang.binary_to_term(unquote(pack(spans)))
      def __herbrand__(:docs), do: :erlang.binary_to_term(unquote(pack(docs)))
      def __herbrand__(:file), do: unquote(file)
      def __herbrand__(:includes), do: unquote(includes)
      def __herbrand__(:digest), do: unquote(digest)
    end
  end

  # One binary per table: as a literal term the IR of a large module is a
  # BEAM file several times the size, and slower to load.
  defp pack(term), do: :erlang.term_to_binary(term, [:compressed])

  defp tables(entries, prefix, tables) do
    entries
    |> Enum.with_index()
    |> Enum.reduce(tables, fn {entry, index}, {spans, docs} ->
      id = prefix ++ [index]

      spans =
        Enum.reduce(entry.lines, spans, fn {path, line}, spans ->
          Map.put(spans, id ++ path, line)
        end)

      docs = if entry.doc, do: Map.put(docs, id, entry.doc), else: docs
      tables(entry.members, id, {spans, docs})
    end)
  end

  # ---------------------------------------------------------------------------
  # Statements
  # ---------------------------------------------------------------------------

  @doc """
  Splices another rule module's statements in at this place. The module is
  named in full: an alias is not expanded, so nothing here depends on it.
  """
  defmacro include(module) do
    case module do
      {:__aliases__, _meta, [first | _] = parts} when is_atom(first) ->
        push(%IR.Include{unit: Module.concat(parts)}, __CALLER__)

      atom when is_atom(atom) and atom not in [nil, true, false] ->
        push(%IR.Include{unit: atom}, __CALLER__)

      other ->
        fail(__CALLER__, "`include` takes a module's name, not `#{Macro.to_string(other)}`")
    end
  end

  @doc """
  Declares a named type: `type Name :: record(field: type, ...)`, a
  nominal subtype (`type id :: subtype(symbol)`), a closed type (`type
  restart :: one_of("permanent", "transient", "temporary")`), a union
  of constructors (`type shape :: circle(r: number) | square(side:
  number)`) or a list (`type names :: list(symbol)`).

  A list may bound its length (`list(symbol, max: 6)`), and a union or
  a list may bound how many distinct values of it a solve builds
  (`type shape :: circle(r: number) | square(side: number), bound:
  1_000`).

  In a component, a name alone declares a type parameter, a type the
  component leaves to each instance (`type node`, given by `instance
  walk = Reach[node: func_id]`), and `type node, default: symbol` one
  an instance may leave out.
  """
  defmacro type(declaration, opts \\ [])

  @parameter_hint " (`type name, default: symbol` is the type an instance that gives none " <>
                    "holds it at; a declared type is written `type name :: type`)"

  # A type parameter: a name with no type of its own.
  defmacro type({name, _meta, context} = parameter, opts)
           when is_atom(name) and is_atom(context) do
    env = __CALLER__

    default =
      case options!(:type_parameter, "a type parameter", opts, env, @parameter_hint) do
        [] -> nil
        [default: type] -> type_ref(type, env)
      end

    push(%IR.TypeDecl{name: type_name(parameter, env), kind: :param, type: default}, env)
  end

  defmacro type(declaration, opts), do: state(:type, {declaration, opts}, __CALLER__)

  defp declared(declaration, opts, env) do
    opts = options!(:type, "a type", opts, env, limit_hint(opts))
    {made_by, opts} = type_makers(opts, env)
    bound = type_bound(opts, env)

    case declaration do
      {:"::", _meta, [name, {:subtype, _, [type]}]} ->
        [
          {%IR.TypeDecl{
             name: type_name(name, env),
             kind: :subtype,
             type: type_ref(type, env),
             bound: bound,
             made_by: made_by
           }, [{[], env.line}]}
        ]

      {:"::", _meta, [name, {:one_of, _, members}]} when is_list(members) ->
        [
          {%IR.TypeDecl{
             name: type_name(name, env),
             kind: :subtype,
             type: :symbol,
             bound: bound,
             members: members!(members, env),
             made_by: made_by
           }, [{[], env.line}]}
        ]

      {:"::", _meta, [_name, _type]} when made_by != nil ->
        fail(
          env,
          "`made_by:` seals a subtype (`type id :: subtype(symbol), made_by: [...]`); " <>
            "a record, a union and a list are built by their own terms"
        )

      {:"::", _meta, [name, type]} ->
        [
          {%IR.TypeDecl{
             name: type_name(name, env),
             kind: :alias,
             type: declared_type(type, env),
             bound: bound
           }, [{[], env.line}]}
        ]

      other ->
        fail(env, "a type is declared `type Name :: type`, not `#{Macro.to_string(other)}`")
    end
  end

  defp type_bound([], _env), do: nil
  defp type_bound([bound: bound], _env) when is_integer(bound), do: bound

  defp type_bound(other, env),
    do: not_options(:type, "a type", other, env, " (`bound:` takes a whole number of values)")

  # `limit:` is no option of a type: a limit is a relation's, of rows.
  defp limit_hint(opts) do
    if Keyword.keyword?(opts) and Keyword.has_key?(opts, :limit),
      do: "; `limit` is a relation's, of rows (`limit name, rows`)",
      else: ""
  end

  # The relations that make a sealed subtype's values, each by its name
  # (`made_by: [spelled, one.read]`), and the options left.
  defp type_makers(opts, env) do
    if Keyword.has_key?(opts, :made_by) do
      {makers, opts} = Keyword.pop(opts, :made_by)

      if not is_list(makers) do
        fail(
          env,
          "`made_by:` lists the relations that make the type's values, " <>
            "not `#{Macro.to_string(makers)}`"
        )
      end

      {Enum.map(makers, &maker_name(&1, env)), opts}
    else
      {nil, opts}
    end
  end

  defp maker_name(name, _env) when is_atom(name) and name not in [nil, true, false],
    do: Atom.to_string(name)

  defp maker_name(name, _env) when is_binary(name), do: name

  defp maker_name({name, _meta, context}, _env) when is_atom(name) and is_atom(context),
    do: Atom.to_string(name)

  # An instance's relation: `one.read`.
  defp maker_name({{:., _, [instance, name]}, _meta, []}, env) when is_atom(name),
    do: maker_name(instance, env) <> "." <> Atom.to_string(name)

  defp maker_name(other, env) do
    fail(
      env,
      "`made_by:` names relations (`made_by: [spelled]`), not `#{Macro.to_string(other)}`"
    )
  end

  @doc """
  Declares a relation: `relation name(field: type, ...)`, with `library:
  true` for one declared for programs outside the project to read,
  `shared: true` for one a program derives and other programs read as
  an input, `prefer: [by: [...]]` for a preference, `inline: true` for
  one written into its readers, `demand: [:column, ...]` for one
  derived only for the keys asked of it, which declares the relation
  `name_asked` of those keys, and `private: true` for one only this
  module names.

  A relation read from outside the program is declared with `input`.
  """
  defmacro relation(declaration, opts \\ []) do
    env = __CALLER__

    opts = options!(:relation, "a relation", opts, env, input_hint(opts))

    {library?, shared?, inline?, private?} =
      with library? when is_boolean(library?) <- Keyword.get(opts, :library, false),
           shared? when is_boolean(shared?) <- Keyword.get(opts, :shared, false),
           inline? when is_boolean(inline?) <- Keyword.get(opts, :inline, false),
           private? when is_boolean(private?) <- Keyword.get(opts, :private, false) do
        {library?, shared?, inline?, private?}
      else
        _other -> not_options(:relation, "a relation", opts, env)
      end

    prefer = relation_prefer(Keyword.fetch(opts, :prefer), env)
    {name, fields} = declaration(declaration, "relation", env)
    {demand, asked} = relation_demand(Keyword.fetch(opts, :demand), name, fields, env)

    # Each of the two says who else reads the relation.
    for {true, word} <- [{library?, "library"}, {shared?, "shared"}], private? do
      fail(
        env,
        "`#{name}` is declared `private: true` and `#{word}: true`: a private relation is " <>
          "named in its own module alone, and a #{word} one is declared for others to read"
      )
    end

    relation =
      push(
        %IR.Relation{
          name: name,
          fields: fields,
          library: library?,
          shared: shared?,
          prefer: prefer,
          inline: inline?,
          demand: demand,
          private: private?
        },
        env,
        doc: true
      )

    # A demanded relation declares the relation of the keys asked of it,
    # which whoever may read the relation may ask.
    case asked do
      nil ->
        relation

      asked ->
        {:__block__, [], [relation, push(%{asked | library: library?, private: private?}, env)]}
    end
  end

  # `mode:` is no option of a relation: one read from outside the program
  # is declared an input, and the refusal says so.
  defp input_hint(opts) do
    if Keyword.keyword?(opts) and Keyword.has_key?(opts, :mode),
      do: "; a relation read from outside the program is declared `input name(field: type, ...)`",
      else: ""
  end

  # A declaration's name and columns: `name(field: type, ...)`.
  defp declaration(declaration, word, env) do
    case declaration do
      {name, _meta, args} when is_atom(name) and is_list(args) ->
        name = relation_name(name, env)

        fields =
          case args do
            [] ->
              []

            [fields] when is_list(fields) ->
              named!(fields, env, "the columns of `#{name}`")

              for {field, type} <- fields,
                  do: %IR.Field{name: field_name(field, env), type: column_type(type, env)}

            _other ->
              fail(env, "the columns of `#{name}` are written `field: type`")
          end

        {name, fields}

      {name, _meta, context} when is_atom(name) and is_atom(context) and word == "input" ->
        fail(
          env,
          "an input is declared with its columns, `input #{name}(field: type, ...)`, and is " <>
            "declared nowhere else: write the columns here and drop `relation #{name}(...)`"
        )

      other ->
        fail(
          env,
          "#{if word == "input", do: "an input", else: "a relation"} is declared " <>
            "`#{word} name(field: type, ...)`, not `#{Macro.to_string(other)}`"
        )
    end
  end

  # A relation's `prefer:` as the columns it groups by, `nil` without one.
  defp relation_prefer(:error, _env), do: nil

  defp relation_prefer({:ok, [by: by]}, env) when is_list(by) do
    if not Enum.all?(by, &is_atom/1) do
      fail(env, "`by:` names columns, as `by: [:from, :to]`, not `#{Macro.to_string(by)}`")
    end

    Enum.map(by, &field_name(&1, env))
  end

  defp relation_prefer({:ok, other}, env) do
    fail(
      env,
      "a preference is written `prefer: [by: [:column, ...]]`, not " <>
        "`prefer: #{Macro.to_string(other)}`"
    )
  end

  @doc """
  The name of the relation that holds the keys asked of a demanded
  relation: `site_request_asked` for `site_request`.
  """
  @spec asked(String.t()) :: String.t()
  def asked(relation) when is_binary(relation), do: relation <> "_asked"

  # A relation's `demand:` as the IR holds it (the relation of the keys
  # asked for and the key columns), with that relation's declaration:
  # the demanded relation declares it, so that it cannot be left behind.
  defp relation_demand(:error, _name, _fields, _env), do: {nil, nil}

  defp relation_demand({:ok, columns}, name, fields, env) when is_list(columns) do
    if not Enum.all?(columns, &(is_atom(&1) and &1 not in [nil, true, false])) do
      fail(
        env,
        "a demand names the columns a reader asks by, as `demand: [:func, :site]`, not " <>
          "`demand: #{Macro.to_string(columns)}`"
      )
    end

    columns = Enum.map(columns, &field_name(&1, env))

    keys =
      for column <- columns do
        case Enum.find(fields, &(&1.name == column)) do
          nil ->
            fail(
              env,
              "`#{name}` is demanded by `#{column}`, which is no column of it: its columns " <>
                "are #{Enum.map_join(fields, ", ", &"`#{&1.name}`")}"
            )

          # A key is a plain value: the relation of the keys holds rows,
          # whatever the column keeps (a lattice key is the check's to refuse).
          field ->
            %{field | type: IR.column_type(field.type)}
        end
      end

    if columns != Enum.uniq(columns),
      do: fail(env, "`#{name}` is demanded by a column twice: a key names each column once")

    {{asked(name), columns}, %IR.Relation{name: asked(name), fields: keys}}
  end

  defp relation_demand({:ok, other}, name, _fields, env) do
    fail(
      env,
      "a demand is written `demand: [:column, ...]`, the columns a reader asks `#{name}` " <>
        "by, which declares the relation `#{asked(name)}` of the keys asked for; not " <>
        "`demand: #{Macro.to_string(other)}`"
    )
  end

  @doc """
  Declares a relation read from outside the program: `input name(field:
  type, ...)`. No rule derives it (one that adds rows to it says
  `derives_input: true`), and an engine is given its rows and their
  changes between solves. `library: true` is as on a relation.

  An `@doc` just before it is the relation's.
  """
  defmacro input(declaration, opts \\ []) do
    env = __CALLER__

    library? =
      case options!(:input, "an input", opts, env) do
        [] -> false
        [library: library?] when is_boolean(library?) -> library?
        other -> not_options(:input, "an input", other, env)
      end

    {name, fields} = declaration(declaration, "input", env)
    relation = %IR.Relation{name: name, fields: fields, mode: :mutable, library: library?}

    {:__block__, [], [push(relation, env, doc: true), push(%IR.Input{relation: name}, env)]}
  end

  @doc "Marks a relation as written by a solve, to `file:` when given."
  defmacro output(relation, opts \\ []), do: state(:output, {relation, opts}, __CALLER__)

  defp written(relation, opts, env) do
    params =
      case options!(:output, "an output", opts, env) do
        [] -> []
        [file: file] when is_binary(file) -> [{"filename", file}]
        other -> not_options(:output, "an output", other, env)
      end

    [{%IR.Output{relation: reference(relation, env), params: params}, [{[], env.line}]}]
  end

  @doc """
  Stops a solve as the relation outgrows `rows`: `limit reaches,
  100_000`, or `limit reaches, @rows` for a budget the module names.
  """
  defmacro limit(relation, rows), do: state(:limit, {relation, rows}, __CALLER__)

  defp limited(relation, rows, env) do
    if not (is_integer(rows) and rows >= 0),
      do:
        fail(
          env,
          "a limit is a number of rows that is not negative, not `#{Macro.to_string(rows)}`"
        )

    [{%IR.Limit{relation: reference(relation, env), rows: rows}, [{[], env.line}]}]
  end

  @doc """
  Instantiates a component: `instance walk = Reach`, or with members
  given to relations, `instance walk = Reach, edge: calls, seed: entry`.

  A component's type parameters (`type node`) are given in brackets
  after its name, `instance walk = Reach[node: func_id], edge: calls`:
  the instance's relations hold that type wherever the component names
  the parameter. A parameter declared with a default (`type node,
  default: symbol`) may be left out, and is then that type.
  """
  defmacro instance(binding, bindings \\ []) do
    env = __CALLER__

    case binding do
      {:=, _meta, [{name, _, context}, applied]} when is_atom(name) and is_atom(context) ->
        {component, types} = applied(applied, env)

        push(
          %IR.Init{
            name: identifier(name, env, "an instance"),
            component: component_name(component, env),
            bindings: bindings(bindings, env),
            types: types
          },
          env
        )

      other ->
        fail(
          env,
          "an instance is made `instance name = Component`, not `#{Macro.to_string(other)}`"
        )
    end
  end

  # A component as an instance names it, with the types it is given:
  # `Reach`, or `Reach[node: func_id, target: symbol]`.
  defp applied({{:., _, [Access, :get]}, _meta, [component, types]}, env) do
    if not (Keyword.keyword?(types) and types != []) do
      fail(
        env,
        "an instance gives its component's type parameters types as " <>
          "`Component[parameter: type]`, not `[#{Macro.to_string(types)}]`"
      )
    end

    for {parameter, [_, _ | _]} <- Enum.group_by(types, &elem(&1, 0)) do
      fail(env, "an instance gives the type parameter `#{parameter}` a type twice")
    end

    {component,
     for(
       {parameter, type} <- types,
       do: {type_name({parameter, [], nil}, env), type_ref(type, env)}
     )}
  end

  defp applied(component, _env), do: {component, []}

  # What an instance gives its members: `member: relation`, each member once.
  defp bindings(bindings, env) do
    if not Keyword.keyword?(bindings),
      do:
        fail(
          env,
          "an instance gives its members relations as `member: relation`, not " <>
            "`#{Macro.to_string(bindings)}`"
        )

    for {member, _relations} <-
          Enum.group_by(bindings, &elem(&1, 0)) |> Enum.filter(&match?({_, [_, _ | _]}, &1)) do
      fail(env, "an instance gives the member `#{member}` a relation twice")
    end

    for {member, relation} <- bindings,
        do: {identifier(member, env, "a member"), reference(relation, env)}
  end

  @doc "Defines a component: `component Name do ... end`."
  defmacro component(name, do: block), do: component(name, nil, block, __CALLER__)

  @doc "Defines a component that inherits another: `component Name, extends: Parent do ... end`."
  defmacro component(name, opts, do: block) do
    env = __CALLER__

    case options!(:component, "a component", opts, env) do
      [extends: parent] -> component(name, component_name(parent, env), block, env)
      other -> not_options(:component, "a component", other, env)
    end
  end

  defp component(name, parent, block, env) do
    component = %IR.Component{name: component_name(name, env), parent: parent, body: []}
    packed = :erlang.term_to_binary({component, env.file, env.line})

    quote do
      Herbrand.Rules.__open__(__MODULE__, unquote(packed))
      unquote(block)
      Herbrand.Rules.__close__(__MODULE__)
    end
  end

  @doc ~S|States one ground fact: `fact edge("a", "b")`.|
  defmacro fact(atom), do: state(:fact, atom, __CALLER__)

  @doc ~S|States consecutive facts of one relation: `facts edge: [{"a", "b"}, {"b", "c"}]`.|
  defmacro facts(rows), do: state(:facts, rows, __CALLER__)

  defp stated(:fact, atom, env) do
    {relation, args} = call(atom, env, "a fact")
    args = arguments(args, relation, env, &constant(&1, relation, env))
    [{%IR.Fact{relation: relation, args: args}, [{[], env.line}]}]
  end

  defp stated(:facts, rows, env) do
    if not (is_list(rows) and rows != [] and
              Enum.all?(rows, &match?({name, _} when is_atom(name), &1))),
       do: fail(env, "facts are written `facts relation: [{...}, {...}]`")

    for {name, rows} <- rows, row <- rows(rows, name, env) do
      relation = relation_name(name, env)
      fact = %IR.Fact{relation: relation, args: Enum.map(row, &constant(&1, relation, env))}
      {fact, [{[], env.line}]}
    end
  end

  # A statement's parts are held as quoted code is, in pairs, so that
  # they are walked as one (`attributes/1`).
  defp stated(:rule, {heads, {opts, body}}, env), do: [rule(heads, opts, body, env)]
  defp stated(:type, {declaration, opts}, env), do: declared(declaration, opts, env)
  defp stated(:output, {relation, opts}, env), do: written(relation, opts, env)
  defp stated(:limit, {relation, rows}, env), do: limited(relation, rows, env)

  defp rows(rows, name, env) do
    if not is_list(rows), do: fail(env, "the rows of `#{name}` are a list of tuples")

    Enum.map(rows, fn
      {:{}, _meta, elements} ->
        elements

      {left, right} ->
        [left, right]

      other ->
        fail(env, "a row of `#{name}` is a tuple of constants, not `#{Macro.to_string(other)}`")
    end)
  end

  @doc """
  States a rule: `rule head do ... end` with one body literal per line,
  `rule head, do: literal`, or `rule [head, head] do ... end`.
  """
  defmacro rule(heads, opts) do
    case Keyword.keyword?(opts) && Keyword.pop_first(opts, :do, :none) do
      {body, opts} when body != :none -> state(:rule, {heads, {opts, body}}, __CALLER__)
      _other -> not_a_rule(opts, __CALLER__)
    end
  end

  @doc false
  # A head alone: refused here, where the compiler would only say that
  # no `rule/1` is imported.
  @spec rule(Macro.t()) :: no_return()
  defmacro rule(head) do
    fail(
      __CALLER__,
      "a rule has a body: `rule #{Macro.to_string(head)} do ... end`. A row that holds " <>
        "with no condition is a `fact`; a rule of an inline relation says what its head's " <>
        "columns are in its body (`rule made_at(origin, call), do: origin = {:at, call}`)"
    )
  end

  @doc """
  States a rule with options: `rule head, derives_input: true do ... end`
  for one that derives rows of an input relation on purpose, `rule head,
  tier: 1 do ... end` for one in a later tier of its relation's
  preference. In one line: `rule head, tier: 1, do: literal`.
  """
  defmacro rule(heads, opts, do: body) do
    if Keyword.keyword?(opts),
      do: state(:rule, {heads, {opts, body}}, __CALLER__),
      else: not_a_rule(opts, __CALLER__)
  end

  @spec not_a_rule(term(), Macro.Env.t()) :: no_return()
  defp not_a_rule(other, env) do
    fail(env, "a rule is written `rule head do ... end`, not with `#{Macro.to_string(other)}`")
  end

  defp rule_options(opts, env) do
    opts = options!(:rule, "a rule", opts, env)

    with extends? when is_boolean(extends?) <- Keyword.get(opts, :derives_input, false),
         tier when is_integer(tier) and tier >= 0 <- Keyword.get(opts, :tier, 0) do
      {extends?, tier}
    else
      _other ->
        not_options(:rule, "a rule", opts, env, " (a tier is a whole number, 0 the earliest)")
    end
  end

  # ---------------------------------------------------------------------------
  # Options
  # ---------------------------------------------------------------------------

  # The options a statement is given, held to the ones it takes
  # (`Herbrand.Vocabulary.options/1`): a keyword list, each key an
  # option of `owner`, each once. An option misspelt would be left at
  # its default, and the statement read as another than its author
  # wrote, so the refusal names the option at fault and every option
  # there is.
  defp options!(owner, what, opts, env, hint \\ "") do
    if not Keyword.keyword?(opts), do: not_options(owner, what, opts, env, hint)

    case Vocabulary.unknown_options(owner, opts) do
      [] ->
        :ok

      unknown ->
        fail(
          env,
          "#{options_text(owner, what)}, not " <>
            Enum.map_join(unknown, ", ", &"`#{&1}:`") <>
            " (in `#{Macro.to_string(opts)}`)" <> hint
        )
    end

    case Keyword.keys(opts) -- Enum.uniq(Keyword.keys(opts)) do
      [] ->
        opts

      [twice | _] ->
        fail(
          env,
          "#{options_text(owner, what)}, each given once, not `#{twice}:` twice (in " <>
            "`#{Macro.to_string(opts)}`)"
        )
    end
  end

  # An option given a value it does not take, or what is no list of
  # options at all.
  @spec not_options(atom(), String.t(), term(), Macro.Env.t()) :: no_return()
  defp not_options(owner, what, given, env), do: not_options(owner, what, given, env, "")

  @spec not_options(atom(), String.t(), term(), Macro.Env.t(), String.t()) :: no_return()
  defp not_options(owner, what, given, env, hint) do
    fail(env, "#{options_text(owner, what)}, not `#{Macro.to_string(given)}`" <> hint)
  end

  # "a relation's options are `library: true`, ... and `demand: [...]`",
  # from the table.
  defp options_text(owner, what) do
    case for(option <- Vocabulary.options(owner), do: "`#{option.written}`") do
      [only] ->
        "#{what}'s only option is #{only}"

      several ->
        {last, rest} = List.pop_at(several, -1)
        "#{what}'s options are #{Enum.join(rest, ", ")} and #{last}"
    end
  end

  defp rule(heads, opts, body, env) do
    {derives_input?, tier} = rule_options(opts, env)
    line = env.line
    heads = if is_list(heads), do: heads, else: [heads]
    if heads == [], do: fail(env, "a rule has at least one head")
    blanks!({heads, body}, env)

    {heads, head_lines} =
      heads
      |> Enum.with_index()
      |> Enum.map(fn {ast, index} ->
        {relation, args} = call(ast, env, "a rule's head")
        args = arguments(args, relation, env, &head_value(&1, relation, env))
        {%IR.Atom{relation: relation, args: args}, {[{:head, index}], line_of(ast, line)}}
      end)
      |> Enum.unzip()

    literals =
      case body do
        {:__block__, _meta, []} -> fail(env, "a rule has at least one body literal")
        {:__block__, _meta, lines} -> Enum.flat_map(lines, &literals(&1, env, line))
        nil -> fail(env, "a rule has at least one body literal")
        literal -> literals(literal, env, line)
      end

    given!(heads, Enum.map(literals, &elem(&1, 0)), env)
    {heads, literals} = written_out(heads, literals)
    {body, trees} = Enum.unzip(literals)
    rule = %IR.Rule{heads: heads, body: body, derives_input: derives_input?, tier: tier}
    check_rule(rule, env)
    {rule, [{[], line} | head_lines] ++ literal_lines(trees, [])}
  end

  # A name that opens with `_` is read nowhere, so it is written once:
  # in Elixir two `_owner` are one value, and here they would be two
  # arguments that join nothing, which is not what the rule's text says.
  defp blanks!(ast, env) do
    {_ast, named} =
      Macro.prewalk(ast, [], fn node, named ->
        case node do
          {name, _meta, context} when is_atom(name) and is_atom(context) and name != :_ ->
            {node, if(blank?(node), do: [name | named], else: named)}

          _other ->
            {node, named}
        end
      end)

    case Enum.uniq(named -- Enum.uniq(named)) do
      [] ->
        :ok

      [twice | _] ->
        bare = twice |> Atom.to_string() |> String.trim_leading("_")

        fail(
          env,
          "`#{twice}` is written twice in the rule: a name that opens with `_` is an " <>
            "argument the rule does not read, and two of them join nothing. Write " <>
            "`#{bare}` to hold the two equal, or give each a name of its own"
        )
    end
  end

  # An atom that binds takes two arguments an engine's atom does not:
  # a record pattern (`row({table, _, key})`) and a computed value
  # (`level_xp(l + 1, next)`). Each is a variable there and an equality
  # after the atom, on its line: what an author would write, with a
  # name that nothing else in the rule has. The variable is named for
  # the field where the argument names one. A record's equality takes
  # the variable apart, and a record inside the record has a variable
  # and an equality of its own; a computed value's holds the column to
  # it. An atom of an aggregate's body binds too, and takes a computed
  # value, whose equality stands in that body.
  defp written_out(heads, literals) do
    body = Enum.map(literals, &elem(&1, 0))
    taken = named(heads) ++ named(body)

    {heads, taken} =
      Enum.map_reduce(heads, taken, fn %IR.Atom{args: args} = head, taken ->
        {args, taken} = map_arguments(args, taken, &expr_out/2)
        {%{head | args: args}, taken}
      end)

    {literals, _taken} = literals_out(literals, taken)
    {heads, literals}
  end

  # Every variable a rule names before its arguments are written out,
  # those of a computed argument among them.
  defp named(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &named/1)
  defp named({:computed, expr, _written, _line}), do: named(expr)
  defp named(%IR.Var{name: name}), do: [name]
  defp named(%IR.Atom{args: args}), do: named(IR.values(args))
  defp named(%IR.Not{literal: literal}), do: named(literal)
  defp named(%IR.Or{alternatives: alternatives}), do: named(Enum.concat(alternatives))
  defp named(%IR.Aggregate{target: target, body: body}), do: named(List.wrap(target) ++ body)

  defp named(%struct{left: left, right: right}) when struct in [IR.Compare, IR.StringConstraint],
    do: named([left, right])

  defp named(expr), do: named(IR.parts(expr))

  defp literals_out(literals, taken) do
    Enum.flat_map_reduce(literals, taken, fn
      {%IR.Atom{args: args} = atom, tree}, taken ->
        {args, {equalities, taken}} = arguments_out(args, {[], taken})
        {[{%{atom | args: args}, tree} | Enum.map(Enum.reverse(equalities), &{&1, tree})], taken}

      {%IR.Or{alternatives: alternatives} = disjunction, {line, trees}}, taken ->
        {alternatives, taken} =
          alternatives
          |> Enum.zip(trees)
          |> Enum.map_reduce(taken, fn {alternative, trees}, taken ->
            literals_out(Enum.zip(alternative, trees), taken)
          end)

        {literals, trees} = alternatives |> Enum.map(&Enum.unzip/1) |> Enum.unzip()
        {[{%{disjunction | alternatives: literals}, {line, trees}}], taken}

      {%IR.Not{literal: negated} = literal, tree}, taken ->
        {negated, taken} = tested_out(negated, taken)
        {[{%{literal | literal: negated}, tree}], taken}

      {literal, tree}, taken ->
        {literal, taken} = tested_out(literal, taken)
        {[{literal, tree}], taken}
    end)
  end

  # A literal that binds nothing holds no argument to write out, and
  # may hold an aggregate, whose body does.
  defp tested_out(%IR.Atom{args: args} = atom, taken) do
    {args, taken} = map_arguments(args, taken, &expr_out/2)
    {%{atom | args: args}, taken}
  end

  defp tested_out(%struct{left: left, right: right} = literal, taken)
       when struct in [IR.Compare, IR.StringConstraint] do
    {left, taken} = expr_out(left, taken)
    {right, taken} = expr_out(right, taken)
    {%{literal | left: left, right: right}, taken}
  end

  # An expression with the body of each aggregate in it written out.
  defp expr_out(%IR.Aggregate{body: body} = aggregate, taken) do
    {literals, taken} = body |> Enum.map(&{&1, nil}) |> literals_out(taken)
    {%{aggregate | body: Enum.map(literals, &elem(&1, 0))}, taken}
  end

  defp expr_out(expr, taken) do
    {parts, taken} = Enum.map_reduce(IR.parts(expr), taken, &expr_out/2)
    {IR.put_parts(expr, parts), taken}
  end

  defp map_arguments({:named, named}, acc, fun) do
    {named, acc} =
      Enum.map_reduce(named, acc, fn {field, value}, acc ->
        {value, acc} = fun.(value, acc)
        {{field, value}, acc}
      end)

    {{:named, named}, acc}
  end

  defp map_arguments(args, acc, fun), do: Enum.map_reduce(args, acc, fun)

  defp arguments_out({:named, named}, acc) do
    {named, acc} =
      Enum.map_reduce(named, acc, fn {field, value}, acc ->
        {value, acc} = argument_out(value, field, acc)
        {{field, value}, acc}
      end)

    {{:named, named}, acc}
  end

  defp arguments_out(args, acc), do: Enum.map_reduce(args, acc, &argument_out(&1, nil, &2))

  # A record inside the record is a variable of its own and the next
  # equality: one equality takes one record apart.
  defp argument_out(%IR.Tuple{elements: elements} = pattern, field, {equalities, taken}) do
    name = Herbrand.Pass.fresh(field || "record", nil, taken)
    var = %IR.Var{name: name}

    {elements, {inner, taken}} =
      Enum.map_reduce(elements, {[], [name | taken]}, &argument_out(&1, field, &2))

    equality = %IR.Compare{op: :eq, left: var, right: %{pattern | elements: elements}}
    {var, {inner ++ [equality | equalities], taken}}
  end

  defp argument_out({:computed, expr, written, _line}, field, {equalities, taken}) do
    name = Herbrand.Pass.fresh(field || "value", nil, taken)
    var = %IR.Var{name: name}
    {expr, taken} = expr_out(expr, [name | taken])
    equality = %IR.Compare{op: :eq, left: var, right: expr, argument: written}
    {var, {[equality | equalities], taken}}
  end

  defp argument_out(value, _field, {equalities, taken}) do
    {value, taken} = expr_out(value, taken)
    {value, {equalities, taken}}
  end

  # A computed argument reads its variables, and its atom binds none of
  # them: each has its value from another literal, of the rule's body
  # or, in an aggregate, of the aggregate's own. Refused here, at the
  # argument as it is written, where the checker would speak of the
  # equality the argument is written out as (`H0602`). As for a head's
  # variable, what another literal can bind is judged by the body's
  # shape alone, and the checker judges the rest.
  defp given!(heads, body, env) do
    bound = Map.from_keys(bindable(body), true)
    Enum.each(heads, &given_literal!(&1, bound, env))
    Enum.each(body, &given_literal!(&1, bound, env))
  end

  defp given_literal!(%IR.Atom{relation: relation, args: args}, bound, env) do
    Enum.each(IR.values(args), fn
      {:computed, expr, written, line} ->
        for name <- Enum.uniq(vars(expr)), not is_map_key(bound, name) do
          fail_at(
            env.file,
            line,
            "`#{name}` in `#{written}`, an argument of `#{relation}`, is bound by no " <>
              "other literal: an expression that is an atom's argument reads its " <>
              "variables, and the atom binds the column alone. Bind `#{name}` with " <>
              "another atom or an equality"
          )
        end

        given_expr!(expr, bound, env)

      value ->
        given_expr!(value, bound, env)
    end)
  end

  defp given_literal!(%IR.Not{literal: literal}, bound, env),
    do: given_literal!(literal, bound, env)

  defp given_literal!(%IR.Or{alternatives: alternatives}, bound, env),
    do: alternatives |> Enum.concat() |> Enum.each(&given_literal!(&1, bound, env))

  defp given_literal!(%struct{left: left, right: right}, bound, env)
       when struct in [IR.Compare, IR.StringConstraint] do
    given_expr!(left, bound, env)
    given_expr!(right, bound, env)
  end

  # An aggregate's body reads the rule's variables and binds its own.
  defp given_expr!(%IR.Aggregate{body: body}, bound, env) do
    bound = Enum.reduce(bindable(body), bound, &Map.put(&2, &1, true))
    Enum.each(body, &given_literal!(&1, bound, env))
  end

  defp given_expr!(expr, bound, env),
    do: expr |> IR.parts() |> Enum.each(&given_expr!(&1, bound, env))

  # The lines of a body's literals by their path under the rule, as the
  # parser keeps spans: `{line, alternatives}` trees, one per literal.
  defp literal_lines(trees, prefix) do
    trees
    |> Enum.with_index()
    |> Enum.flat_map(fn {{line, alternatives}, index} ->
      path = prefix ++ [{:body, index}]

      nested =
        alternatives
        |> Enum.with_index()
        |> Enum.flat_map(fn {trees, alt} -> literal_lines(trees, path ++ [{:alt, alt}]) end)

      [{path, line} | nested]
    end)
  end

  # ---------------------------------------------------------------------------
  # Gathering statements as the module's body runs
  #
  # A macro expands before the module's body runs, and `@doc` is set as it
  # runs, so a relation can only take its doc then. Every statement is
  # therefore gathered at that point, in one order.
  # ---------------------------------------------------------------------------

  # A statement that holds a constant of the program: a rule, a fact
  # or a table of facts in its values and its options, a limit in its
  # rows, an output in its file, a type in its bounds and its members.
  # Any of them may read the constant from a module attribute
  # (`@quest_cost`). A macro expands before the module's body runs and
  # an attribute is set as it runs, so a statement that reads one is
  # taken as it is written and read where the body reaches it
  # (`__stated__/2`), with the values the attributes hold there: what
  # Elixir's own `@` reads in a module's body. Any other statement is
  # read here, as it expands.
  defp state(kind, ast, env) do
    case attributes(ast) do
      [] ->
        pushes =
          for {statement, lines} <- stated(kind, ast, env), do: push(statement, env, lines: lines)

        {:__block__, [], pushes}

      [_ | _] ->
        packed = :erlang.term_to_binary({kind, ast, env.file, env.line})
        quote do: Herbrand.Rules.__stated__(__MODULE__, unquote(packed))
    end
  end

  # The module attributes a statement reads, each with the line it is
  # read on.
  defp attributes(ast) do
    {_ast, read} =
      Macro.prewalk(ast, [], fn
        {:@, meta, [{name, _, context}]} = node, read when is_atom(name) and is_atom(context) ->
          {node, [{name, meta[:line]} | read]}

        node, read ->
          {node, read}
      end)

    Enum.reverse(read)
  end

  @doc false
  @spec __stated__(module(), binary()) :: :ok
  def __stated__(module, packed) do
    {kind, ast, file, line} = :erlang.binary_to_term(packed)
    env = %Macro.Env{file: file, line: line, module: module}

    held =
      for {name, at} <- attributes(ast), uniq: true, into: %{} do
        {name, attribute_value(module, name, file, at || line)}
      end

    read =
      Macro.prewalk(ast, fn
        {:@, _meta, [{name, _, context}]} when is_atom(name) and is_atom(context) ->
          Map.fetch!(held, name)

        node ->
          node
      end)

    for {statement, lines} <- stated(kind, read, env) do
      __statement__(module, :erlang.term_to_binary({statement, lines, file, line}), false)
    end

    :ok
  end

  # An attribute's value as the constant a rule writes for it: the
  # language has a number, a string and a boolean, and nothing else an
  # attribute may hold.
  defp attribute_value(module, name, file, line) do
    if not Module.has_attribute?(module, name) do
      fail_at(
        file,
        line,
        "`@#{name}` is read here and is not set: a module attribute a statement reads " <>
          "is the value it holds at that place in the module. Set it above " <>
          "(`@#{name} 3`)"
      )
    end

    case Module.get_attribute(module, name) do
      # A number is itself where Elixir would write a sign and a
      # number for one below zero, so `-@cost` is a constant whatever
      # the sign of `@cost`.
      value when is_boolean(value) or is_integer(value) or is_float(value) ->
        value

      value when is_binary(value) ->
        if String.valid?(value) do
          value
        else
          not_a_value(name, "a binary that is no text", "", file, line)
        end

      value when is_list(value) ->
        not_a_value(
          name,
          "a list, `#{inspect(value, limit: 5)}`",
          ". A rule has no test of membership: state the values as facts of a relation " <>
            "(`facts allowed: [...]`) and read it as an atom",
          file,
          line
        )

      value when is_atom(value) and value != nil ->
        not_a_value(
          name,
          "the atom `#{inspect(value)}`",
          ". A rule has no atom: a name is a string (`@#{name} #{inspect(Atom.to_string(value))}`)",
          file,
          line
        )

      value ->
        not_a_value(name, "`#{inspect(value, limit: 5)}`", "", file, line)
    end
  end

  @spec not_a_value(atom(), String.t(), String.t(), Path.t(), pos_integer()) :: no_return()
  defp not_a_value(name, holds, hint, file, line) do
    fail_at(
      file,
      line,
      "`@#{name}` holds #{holds}, which is no value a rule can hold: a module attribute " <>
        "a statement reads holds an integer, a float, a string or a boolean" <> hint
    )
  end

  defp push(statement, env, extra \\ []) do
    lines = Keyword.get(extra, :lines, [{[], env.line}])
    packed = :erlang.term_to_binary({statement, lines, env.file, env.line})
    doc? = Keyword.get(extra, :doc, false)
    quote do: Herbrand.Rules.__statement__(__MODULE__, unquote(packed), unquote(doc?))
  end

  @doc false
  @spec __statement__(module(), binary(), boolean()) :: :ok
  def __statement__(module, packed, doc?) do
    {statement, lines, file, line} = :erlang.binary_to_term(packed)
    [frame | frames] = frames(module, file, line)

    case {statement, frames} do
      {%IR.Include{}, [_ | _]} ->
        fail_at(file, line, "a module cannot be included inside a component")

      {%IR.Relation{shared: true, name: name}, [_ | _]} ->
        fail_at(
          file,
          line,
          "`#{name}` is declared in a component; only a top-level relation is shared"
        )

      # An instance's relation is named through the instance, by
      # whichever module makes it.
      {%IR.Relation{private: true, name: name}, [_ | _]} ->
        fail_at(
          file,
          line,
          "`#{name}` is declared in a component; only a top-level relation is private"
        )

      {%IR.Relation{private: true, name: name}, []} ->
        if Module.get_attribute(module, :herbrand_library) == true do
          fail_at(
            file,
            line,
            "`#{name}` is declared `private: true` in a library module, whose relations " <>
              "are declared for programs outside the project to read"
          )
        end

      _ ->
        :ok
    end

    # A library module's relations are library relations.
    statement =
      case statement do
        %IR.Relation{} = relation ->
          library? = relation.library or Module.get_attribute(module, :herbrand_library) == true
          %{relation | library: library?}

        other ->
          other
      end

    entry = %{statement: statement, lines: lines, doc: doc? && take_doc(module), members: []}
    Module.put_attribute(module, :herbrand_frames, [[entry | frame] | frames])
  end

  @doc false
  @spec __open__(module(), binary()) :: :ok
  def __open__(module, packed) do
    {component, file, line} = :erlang.binary_to_term(packed)

    case frames(module, file, line) do
      [top] ->
        entry = %{statement: component, lines: [{[], line}], doc: nil, members: []}
        Module.put_attribute(module, :herbrand_frames, [[], [entry | top]])

      _nested ->
        fail_at(file, line, "a component cannot be defined inside a component")
    end
  end

  @doc false
  @spec __close__(module()) :: :ok
  def __close__(module) do
    [members, [entry | top]] = Module.get_attribute(module, :herbrand_frames)
    members = Enum.reverse(members)
    component = %{entry.statement | body: Enum.map(members, & &1.statement)}
    entry = %{entry | statement: component, members: members}
    Module.put_attribute(module, :herbrand_frames, [[entry | top]])
  end

  defp frames(module, file, line) do
    case Module.get_attribute(module, :herbrand_frames) do
      [_ | _] = frames ->
        frames

      _missing ->
        fail_at(file, line, "`use Herbrand.Rules` comes before a module's first statement")
    end
  end

  # The pending `@doc`, which would otherwise wait for a function. A
  # heredoc ends in a newline that is not the doc's.
  defp take_doc(module) do
    doc = Module.get_attribute(module, :doc)
    Module.delete_attribute(module, :doc)

    case doc do
      {_line, text} when is_binary(text) -> String.replace_suffix(text, "\n", "")
      text when is_binary(text) -> String.replace_suffix(text, "\n", "")
      _none -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Names and types
  # ---------------------------------------------------------------------------

  # A relation reference outside an atom: `name`, or `instance.name`.
  defp reference({name, _meta, context}, env) when is_atom(name) and is_atom(context),
    do: relation_name(name, env)

  defp reference({{:., _, [left, name]}, _meta, []}, env) when is_atom(name),
    do: reference(left, env) <> "." <> relation_name(name, env)

  defp reference(other, env),
    do: fail(env, "expected a relation's name, not `#{Macro.to_string(other)}`")

  # An applied relation: its reference and the arguments as written.
  defp call({{:., _, [left, name]}, _meta, args}, env, _what)
       when is_atom(name) and is_list(args),
       do: {reference(left, env) <> "." <> relation_name(name, env), args}

  defp call({name, _meta, args}, env, _what) when is_atom(name) and is_list(args),
    do: {relation_name(name, env), args}

  defp call(other, env, what),
    do: fail(env, "#{what} is a relation applied to arguments, not `#{Macro.to_string(other)}`")

  defp relation_name(name, env), do: identifier(name, env, "a relation")
  defp field_name(name, env), do: identifier(name, env, "a field")

  defp identifier(name, env, what) do
    text = Atom.to_string(name)

    if text =~ ~r/^[a-z][A-Za-z0-9_]*$/,
      do: text,
      else: fail(env, "`#{text}` is not a name #{what} can have")
  end

  defp component_name({:__aliases__, _meta, [name]}, _env) when is_atom(name),
    do: Atom.to_string(name)

  defp component_name(other, env),
    do:
      fail(
        env,
        "a component is named like a module, with one part, not `#{Macro.to_string(other)}`"
      )

  defp type_name({:__aliases__, _meta, [name]}, _env) when is_atom(name), do: Atom.to_string(name)

  defp type_name({name, _meta, context}, env) when is_atom(name) and is_atom(context) do
    if is_map_key(@primitives, name), do: fail(env, "`#{name}` is a primitive type's name")
    identifier(name, env, "a type")
  end

  defp type_name(other, env),
    do: fail(env, "expected a type's name, not `#{Macro.to_string(other)}`")

  # The members of a closed type: strings, at least one, each once.
  defp members!(members, env) do
    if members == [] or not Enum.all?(members, &is_binary/1) do
      fail(
        env,
        "a closed type lists its members, each a string: " <>
          "`type restart :: one_of(\"permanent\", \"transient\")`"
      )
    end

    case members -- Enum.uniq(members) do
      [] -> members
      [twice | _] -> fail(env, "a closed type lists `#{inspect(twice)}` twice")
    end
  end

  defp column_type({lattice, _meta, [type]}, env) when lattice in [:min, :max],
    do: {lattice, type_ref(type, env)}

  defp column_type({:witness, _meta, [type]}, env), do: {:witness, type_ref(type, env)}

  defp column_type(type, env), do: type_ref(type, env)

  defp type_ref({name, _meta, context}, _env)
       when is_atom(name) and is_atom(context) and is_map_key(@primitives, name),
       do: Map.fetch!(@primitives, name)

  defp type_ref({:record, _meta, [fields]}, env) when is_list(fields) and fields != [] do
    named!(fields, env, "a record's fields")
    {:tuple, for({field, type} <- fields, do: {field_name(field, env), type_ref(type, env)})}
  end

  defp type_ref({:list, _meta, _args}, env),
    do: fail(env, "a list type is declared by name: `type names :: list(symbol)`")

  defp type_ref({:|, _meta, _args}, env),
    do: fail(env, "a union type is declared by name: `type shape :: circle(...) | square(...)`")

  defp type_ref({lattice, _meta, [_type]}, env) when lattice in [:min, :max],
    do: fail(env, "`#{lattice}(...)` is a column's lattice, not a type")

  defp type_ref({:witness, _meta, [_type]}, env),
    do: fail(env, "`witness(...)` is a column beside a lattice column, not a type")

  defp type_ref(name, env), do: {:named, type_name(name, env)}

  # What a declaration may say and a column may not: a union of
  # constructors, or a list.
  defp declared_type({:|, _meta, [_left, _right]} = union, env),
    do: {:union, constructors(union, env)}

  defp declared_type({:list, _meta, [element]}, env), do: {:list, type_ref(element, env), nil}

  defp declared_type({:list, _meta, [element, [max: max]]}, env) when is_integer(max),
    do: {:list, type_ref(element, env), max}

  defp declared_type({:list, _meta, _other} = ast, env) do
    fail(
      env,
      "a list type is written `list(type)` or `list(type, max: n)`, not " <>
        "`#{Macro.to_string(ast)}`"
    )
  end

  defp declared_type({name, _meta, args} = ast, env)
       when is_atom(name) and is_list(args) and
              name not in [:record, :subtype, :min, :max, :witness, :__aliases__],
       do: {:union, constructors(ast, env)}

  defp declared_type(type, env), do: type_ref(type, env)

  defp constructors({:|, _meta, [left, right]}, env),
    do: constructors(left, env) ++ constructors(right, env)

  defp constructors({name, _meta, []}, env) when is_atom(name),
    do: [{constructor_name(name, env), []}]

  defp constructors({name, _meta, [fields]}, env) when is_atom(name) and is_list(fields) do
    name = constructor_name(name, env)
    named!(fields, env, "the fields of `#{name}`")
    [{name, for({field, type} <- fields, do: {field_name(field, env), type_ref(type, env)})}]
  end

  defp constructors(other, env) do
    fail(
      env,
      "a constructor is written `name(field: type, ...)`, or `name()` with no field, not " <>
        "`#{Macro.to_string(other)}`"
    )
  end

  defp constructor_name(name, env) do
    if is_map_key(@primitives, name) or
         name in [true, false, nil, :list, :record, :subtype, :one_of],
       do: fail(env, "`#{name}` is not a name a constructor can have")

    identifier(name, env, "a constructor")
  end

  # Named things are a keyword list, each name once.
  defp named!(fields, env, what) do
    if not Enum.all?(fields, &match?({name, _} when is_atom(name), &1)),
      do: fail(env, "#{what} are written `name: value`")

    names = Enum.map(fields, &elem(&1, 0))

    case names -- Enum.uniq(names) do
      [] -> :ok
      [twice | _] -> fail(env, "#{what} name `#{twice}` twice")
    end
  end

  # ---------------------------------------------------------------------------
  # Atoms and literals
  # ---------------------------------------------------------------------------

  # An atom's arguments, by position or by field, each read by `value`.
  defp arguments([], _relation, _env, _value), do: {:named, []}

  defp arguments([[{name, _} | _] = fields], relation, env, value) when is_atom(name) do
    named!(fields, env, "the arguments of `#{relation}`")
    {:named, for({field, ast} <- fields, do: {field_name(field, env), value.(ast)})}
  end

  defp arguments(args, relation, env, value) do
    # Only a last argument can be fields written without brackets, and
    # Elixir reads a list of tagged pairs there the same way.
    if match?([{name, _} | _] when is_atom(name), List.last(args)) do
      fail(
        env,
        "`#{relation}` mixes arguments by position and by field; name every field, or none " <>
          "(a list of union values of one field each reads as fields here: write its tail, " <>
          "`[{:name, x} | []]`)"
      )
    end

    Enum.map(args, value)
  end

  defp constant(ast, relation, env) do
    value = expr(ast, env)

    if ground?(value),
      do: value,
      else:
        fail(env, "a fact of `#{relation}` holds constants only, not `#{Macro.to_string(ast)}`")
  end

  defp ground?(%struct{}) when struct in [IR.Int, IR.Str, IR.Bool, IR.Float, IR.Nil], do: true

  defp ground?(%struct{} = value) when struct in [IR.Tuple, IR.Construct, IR.Cons],
    do: Enum.all?(IR.parts(value), &ground?/1)

  defp ground?(_other), do: false

  # An argument the rule does not read: `_`, or `_` with a word for
  # what is skipped (`_owner`), as Elixir names a value it leaves
  # unread. Either is the IR's wildcard, so two of one name join
  # nothing: a rule that writes a name twice is refused (`blanks!/2`).
  defp blank?({name, _meta, context}) when is_atom(name) and is_atom(context),
    do: Atom.to_string(name) =~ ~r/^_([a-z][A-Za-z0-9_]*)?$/

  defp blank?(_other), do: false

  defp head_value(ast, relation, env) do
    if blank?(ast) do
      fail(
        env,
        "the head `#{relation}` cannot hold `#{Macro.to_string(ast)}`: a rule derives " <>
          "every column"
      )
    end

    expr(ast, env)
  end

  @simple [IR.Var, IR.Int, IR.Str, IR.Bool, IR.Float, IR.Construct, IR.Cons, IR.Nil]

  # An argument of an atom that binds nothing: `not` tests the values
  # it is given, and has no column to hold to a computed one
  # (`Herbrand.Check`, `H0610`).
  defp tested_value(ast, relation, env) do
    if blank?(ast) do
      %IR.Wildcard{}
    else
      case expr(ast, env) do
        %struct{} = value when struct in @simple ->
          value

        %IR.Tuple{} ->
          fail(
            env,
            "an argument of the negated atom `#{relation}` is a variable, a constant, a " <>
              "union value, a list or `_`, not the record `#{Macro.to_string(ast)}`: a " <>
              "record pattern stands in a positive atom of the rule's own body. Read the " <>
              "record there, and negate with the variable it is read into"
          )

        _computed ->
          fail(
            env,
            "an argument of the negated atom `#{relation}` is a variable, a constant, a " <>
              "union value, a list or `_`, not `#{Macro.to_string(ast)}`: a negated atom " <>
              "binds nothing, so it has no column to hold to a computed value. Read the " <>
              "value from a relation that holds it as a column (`rule stepped(n, n + 1), " <>
              "do: ...`), and negate beside that atom"
          )
      end
    end
  end

  # An argument of an atom that binds. A computed value stays as it is
  # written until the rule is whole (`written_out/2`): the text is for
  # the refusal of a variable nothing binds (`given!/3`).
  defp read_value(ast, env) do
    case expr(ast, env) do
      %struct{} = value when struct in @simple -> value
      computed -> {:computed, computed, Macro.to_string(ast), env.line}
    end
  end

  # A negated atom.
  defp atom(ast, env) do
    {relation, args} = call(ast, env, "a body literal")

    %IR.Atom{
      relation: relation,
      args: arguments(args, relation, env, &tested_value(&1, relation, env))
    }
  end

  # A positive atom, of a rule's body or of an aggregate's. It binds
  # its columns, so an argument may be a computed value, which holds
  # the column to it, and a record pattern, which takes the column's
  # record apart (`written_out/2`).
  defp reading_atom(ast, env) do
    {relation, args} = call(ast, env, "a body literal")

    value = fn arg ->
      cond do
        blank?(arg) -> %IR.Wildcard{}
        pattern = record_pattern(arg, env) -> pattern
        true -> read_value(arg, env)
      end
    end

    %IR.Atom{relation: relation, args: arguments(args, relation, env, value)}
  end

  # A tuple that opens with no atom, as the record pattern it spells, or
  # `nil` for any other argument.
  defp record_pattern({first, _second} = ast, env) when not is_atom(first) or is_boolean(first),
    do: expr(ast, env)

  defp record_pattern({:{}, _meta, [first | _rest]} = ast, env)
       when not is_atom(first) or is_boolean(first),
       do: expr(ast, env)

  defp record_pattern(_ast, _env), do: nil

  # The literals one line of a body stands for, each with its lines as a
  # `{line, alternatives}` tree. A conjunction is spliced into the body
  # around it.
  defp literals({:and, _meta, [left, right]}, env, line),
    do: literals(left, env, line) ++ literals(right, env, line)

  defp literals({:__block__, _meta, [_ | _] = lines}, env, line),
    do: Enum.flat_map(lines, &literals(&1, env, line))

  defp literals({:or, _meta, [_left, _right]} = ast, env, line) do
    {alternatives, trees} =
      ast |> alternatives(env, line) |> Enum.map(&Enum.unzip/1) |> Enum.unzip()

    [{%IR.Or{alternatives: alternatives}, {line_of(ast, line), trees}}]
  end

  defp literals({op, _meta, [operand]} = ast, env, line) when op in [:not, :!] do
    env = at(env, ast, line)

    negated =
      case operand do
        {name, _, [left, right]} when is_map_key(@string_constraints, name) ->
          string_constraint(name, left, right, env)

        {call, _, args} when (is_atom(call) or is_tuple(call)) and is_list(args) ->
          if is_atom(call) and (is_map_key(@compare_ops, call) or call in [:and, :or, :not, :!]) do
            fail(
              env,
              "`not` negates one atom or one string constraint, not `#{Macro.to_string(operand)}`"
            )
          end

          atom(operand, env)

        other ->
          fail(
            env,
            "`not` negates one atom or one string constraint, not `#{Macro.to_string(other)}`"
          )
      end

    [{%IR.Not{literal: negated}, {line_of(ast, line), []}}]
  end

  defp literals({op, _meta, [left, right]} = ast, env, line) when is_map_key(@compare_ops, op) do
    env = at(env, ast, line)

    compare = %IR.Compare{
      op: Map.fetch!(@compare_ops, op),
      left: expr(left, env),
      right: expr(right, env)
    }

    [{compare, {line_of(ast, line), []}}]
  end

  defp literals({name, _meta, [left, right]} = ast, env, line)
       when is_map_key(@string_constraints, name),
       do: [
         {string_constraint(name, left, right, at(env, ast, line)), {line_of(ast, line), []}}
       ]

  defp literals(ast, env, line),
    do: [{reading_atom(ast, at(env, ast, line)), {line_of(ast, line), []}}]

  # The rule's environment at a literal's own line, so that a fault in
  # the literal is reported where it is written and not at the rule's
  # first line.
  defp at(env, ast, line), do: %{env | line: line_of(ast, line)}

  # `a or b or c` is one disjunction of three; `a or (b or c)` holds a
  # disjunction as its second alternative, as the dialect's `(a ; (b ; c))`.
  defp alternatives({:or, _meta, [left, right]}, env, line),
    do: alternatives(left, env, line) ++ [literals(right, env, line)]

  defp alternatives(ast, env, line), do: [literals(ast, env, line)]

  defp string_constraint(name, text, sought, env) do
    %IR.StringConstraint{
      op: Map.fetch!(@string_constraints, name),
      left: expr(sought, env),
      right: expr(text, env)
    }
  end

  defp line_of({_, meta, _}, default) when is_list(meta), do: Keyword.get(meta, :line, default)
  defp line_of(_ast, default), do: default

  # ---------------------------------------------------------------------------
  # Expressions
  # ---------------------------------------------------------------------------

  defp expr(value, _env) when is_integer(value), do: %IR.Int{value: value}
  defp expr(value, _env) when is_binary(value), do: %IR.Str{value: value}
  defp expr(value, _env) when is_boolean(value), do: %IR.Bool{value: value}

  defp expr(value, _env) when is_float(value), do: %IR.Float{text: decimal(value)}

  defp expr({:-, _meta, [value]}, _env) when is_integer(value), do: %IR.Int{value: -value}
  defp expr({:+, _meta, [value]}, _env) when is_integer(value), do: %IR.Int{value: value}
  defp expr({:-, _meta, [value]}, _env) when is_float(value), do: %IR.Float{text: decimal(-value)}
  defp expr({:+, _meta, [value]}, _env) when is_float(value), do: %IR.Float{text: decimal(value)}

  # `-x` is `0 - x`, of whichever integer type `x` is. Of a float the
  # zero is the float's, which the checker's elaboration writes out
  # (`Herbrand.Elaborate`): the type is not known here.
  defp expr({:-, _meta, [value]}, env),
    do: %IR.BinOp{op: :sub, left: %IR.Int{value: 0}, right: expr(value, env)}

  defp expr({name, _meta, context}, env) when is_atom(name) and is_atom(context) do
    text = Atom.to_string(name)

    cond do
      text == "_" ->
        fail(env, "`_` stands for an atom's argument or a tuple's component, not a value")

      text =~ ~r/^_[a-z]/ ->
        fail(
          env,
          "`#{text}` stands for an atom's argument or a tuple's component, not a value: " <>
            "a name that opens with `_` is `_` with a word for what is not read"
        )

      text =~ ~r/^[a-z][A-Za-z0-9_]*$/ ->
        %IR.Var{name: text}

      true ->
        fail(env, "`#{text}` is not a name a variable can have")
    end
  end

  defp expr({op, _meta, [left, right]}, env) when is_map_key(@arith_ops, op),
    do: %IR.BinOp{op: Map.fetch!(@arith_ops, op), left: expr(left, env), right: expr(right, env)}

  defp expr({:<>, _meta, [left, right]}, env),
    do: %IR.Call{name: "cat", args: [expr(left, env), expr(right, env)]}

  # A tuple that opens with an atom is a union value: the constructor,
  # then its fields. No other value is an atom, so no record opens so.
  defp expr({:{}, _meta, [tag | fields]}, env) when is_atom(tag) and not is_boolean(tag),
    do: construct(tag, fields, env)

  defp expr({tag, field}, env) when is_atom(tag) and not is_boolean(tag),
    do: construct(tag, [field], env)

  defp expr({:{}, _meta, [_ | _] = elements}, env),
    do: %IR.Tuple{elements: Enum.map(elements, &element(&1, env))}

  defp expr({left, right}, env),
    do: %IR.Tuple{elements: [element(left, env), element(right, env)]}

  defp expr(list, env) when is_list(list), do: list(list, env)

  defp expr({name, _meta, [left, right]}, env) when is_map_key(@arith_calls, name) do
    %IR.BinOp{
      op: Map.fetch!(@arith_calls, name),
      left: expr(left, env),
      right: expr(right, env)
    }
  end

  # Every bit of a two's complement number flipped.
  defp expr({:bnot, _meta, [value]}, env),
    do: %IR.BinOp{op: :bxor, left: expr(value, env), right: %IR.Int{value: -1}}

  defp expr({:count, _meta, [counted]}, env),
    do: %IR.Aggregate{op: :count, body: aggregate_body(counted, env)}

  # `min(x, over: body)` is the aggregate; `min(a, b)` the least of two values.
  defp expr({name, _meta, [target, [over: body]]}, env) when is_map_key(@aggregates, name) do
    %IR.Aggregate{
      op: Map.fetch!(@aggregates, name),
      target: expr(target, env),
      body: aggregate_body(body, env)
    }
  end

  defp expr({name, _meta, [_target, [{option, _} | _] = opts]} = ast, env)
       when is_map_key(@aggregates, name) and is_atom(option) do
    fail(
      env,
      "an aggregate is written `#{name}(value, over: atom(...) and ...)`, not with " <>
        "`#{Macro.to_string(opts)}` in `#{Macro.to_string(ast)}`"
    )
  end

  defp expr({:as, _meta, [value, type]}, env),
    do: %IR.Cast{expr: expr(value, env), type: type_ref(type, env)}

  defp expr({:<<>>, _meta, _parts} = ast, env),
    do: fail(env, "a string is a constant; `#{Macro.to_string(ast)}` interpolates (use `<>`)")

  defp expr({name, _meta, args} = ast, env) when is_atom(name) and is_list(args) do
    text = Atom.to_string(name)

    cond do
      is_map_key(@string_constraints, name) ->
        fail(env, "`#{text}(...)` is a condition, not a value")

      text == "ftoi" ->
        fail(env, "a float's whole part is `trunc(x)`, as in Elixir, not `ftoi(x)`")

      text =~ ~r/^[a-z][A-Za-z0-9_]*$/ ->
        %IR.Call{name: text, args: Enum.map(args, &expr(&1, env))}

      true ->
        fail(env, "`#{Macro.to_string(ast)}` is not a value a rule can compute")
    end
  end

  defp expr(other, env),
    do: fail(env, "`#{Macro.to_string(other)}` is not a value a rule can hold")

  # The literals an aggregate ranges over: atoms, comparisons and string
  # tests, joined by `and`.
  defp aggregate_body(ast, env) do
    for {literal, _lines} <- literals(ast, env, env.line) do
      case literal do
        %IR.Or{} ->
          fail(env, "an aggregate ranges over atoms and comparisons joined by `and`, not `or`")

        %IR.Not{literal: %IR.Atom{relation: relation}} ->
          fail(env, "an aggregate's body cannot negate the atom `#{relation}`")

        # A counted atom takes an expression and no record pattern:
        # a record is taken apart in the rule's own body.
        %IR.Atom{relation: relation, args: args} = atom ->
          if Enum.any?(IR.values(args), &is_struct(&1, IR.Tuple)) do
            fail(
              env,
              "an argument of `#{relation}` in an aggregate is a variable, a constant, a " <>
                "union value, a list, an expression or `_`; a record pattern stands in a " <>
                "positive atom of the rule's own body"
            )
          end

          atom

        literal ->
          literal
      end
    end
  end

  defp decimal(value), do: Herbrand.Reference.Value.float_constant(value)

  defp element(ast, env), do: if(blank?(ast), do: %IR.Wildcard{}, else: expr(ast, env))

  defp construct(tag, fields, env) do
    if tag == nil, do: fail(env, "`nil` is not a constructor; the empty list is `[]`")

    %IR.Construct{
      constructor: identifier(tag, env, "a constructor"),
      args: Enum.map(fields, &element(&1, env))
    }
  end

  # `[a, b | rest]`: a cell for each element, then the tail, `[]` when
  # none is written.
  defp list([], _env), do: %IR.Nil{}

  defp list([{:|, _meta, [head, tail]}], env),
    do: %IR.Cons{head: element(head, env), tail: element(tail, env)}

  defp list([head | rest], env), do: %IR.Cons{head: element(head, env), tail: list(rest, env)}

  # ---------------------------------------------------------------------------
  # What one rule shows
  # ---------------------------------------------------------------------------

  # Every relation the module declares inline, in a component or out of
  # one.
  defp inline_relations(entries) do
    Enum.flat_map(entries, fn
      %{statement: %IR.Relation{name: name, inline: true}} -> [name]
      %{statement: %IR.Component{}, members: members} -> inline_relations(members)
      _other -> []
    end)
  end

  # What the module can say of a head's relation: the relations it
  # declares itself, in a component or out of one, and whether a
  # relation it does not declare may be declared by a module it
  # includes.
  defp own_relations(entries, includes?) do
    %{declared: Map.from_keys(declared_relations(entries), true), includes?: includes?}
  end

  defp declared_relations(entries) do
    Enum.flat_map(entries, fn
      %{statement: %IR.Relation{name: name}} -> [Herbrand.Name.key(name)]
      %{statement: %IR.Component{}, members: members} -> declared_relations(members)
      _other -> []
    end)
  end

  # Whether the module's own declarations say what a head of `relation`
  # leaves to its body: the relation is declared here, or is declared
  # nowhere this module can see. A relation of a module it includes, and
  # an instance's member (`walk.reaches`), may be inline or demanded
  # where it is declared: that is the checker's to read, in the whole
  # program (`H0601`).
  defp judged?(relation, %{declared: declared, includes?: includes?}) do
    is_map_key(declared, Herbrand.Name.key(relation)) or
      (not includes? and not String.contains?(relation, "."))
  end

  # Every relation the module declares with a demand, in a component
  # or out of one, with its columns and those that are its key.
  defp demanded(entries) do
    entries
    |> Enum.flat_map(fn
      %{statement: %IR.Relation{name: name, fields: fields, demand: {_relation, columns}}} ->
        [{name, {Enum.map(fields, & &1.name), columns}}]

      %{statement: %IR.Component{}, members: members} ->
        Map.to_list(demanded(members))

      _other ->
        []
    end)
    |> Map.new()
  end

  # The variables a head's key columns hold, which the guard of a
  # demanded relation binds (`Herbrand.Pass.Demand`).
  defp asked(%IR.Atom{relation: relation, args: args}, demanded) do
    case demanded do
      %{^relation => {fields, columns}} ->
        values =
          case args do
            {:named, named} -> for {field, value} <- named, field in columns, do: value
            args -> for {value, field} <- Enum.zip(args, fields), field in columns, do: value
          end

        Enum.flat_map(values, &taken_apart/1)

      _plain ->
        []
    end
  end

  # The variables the guard binds of one key value: the value itself
  # where it is a variable, and where it is a term (a list's cell, a
  # union's value, a record), which the guard takes apart, the
  # variables its parts are. One inside a computation (`n + 1`) is the
  # body's to bind.
  defp taken_apart(%IR.Var{name: name}), do: [name]

  defp taken_apart(%struct{} = term) when struct in [IR.Construct, IR.Cons, IR.Tuple],
    do: term |> IR.parts() |> Enum.flat_map(&taken_apart/1)

  defp taken_apart(_other), do: []

  # A head's variable has its value from the body, unless the head is of
  # an inline relation, whose reader may give it one, or the variable
  # is a key of a demanded relation, which the relation's guard binds.
  # Only the module's own declarations say which relations those are,
  # so this waits for all of them, and says nothing of a head whose
  # relation another module declares (`judged?/2`).
  defp bound_heads!(entries, {inline, demanded, own} = declared, file) do
    Enum.each(entries, fn
      %{statement: %IR.Component{}, members: members} ->
        bound_heads!(members, declared, file)

      %{statement: %IR.Rule{heads: heads, body: body}, lines: lines} ->
        bound = Map.from_keys(bindable(body), true)

        for %IR.Atom{relation: relation, args: args} = head <- heads,
            relation not in inline,
            judged?(relation, own),
            name <- args |> IR.values() |> Enum.flat_map(&vars/1) |> Enum.uniq(),
            not is_map_key(bound, name),
            name not in asked(head, demanded) do
          {[], line} = List.keyfind(lines, [], 0)
          fail_at(file, line, "the head's variable `#{name}` is bound by no literal of the body")
        end

      _other ->
        :ok
    end)
  end

  defp check_rule(%IR.Rule{heads: heads, body: body}, env) do
    head = Enum.flat_map(heads, fn atom -> atom.args |> IR.values() |> Enum.flat_map(&vars/1) end)
    {outer, counted} = body_vars(body)

    # A variable inside a `count` is one of the bindings it counts, so
    # naming it once there means something; anywhere else it reads nothing.
    # One a head alone names waits for the module's declarations
    # (`lone_heads/3`).
    uses = Enum.frequencies(head ++ outer)
    inside = Map.from_keys(counted, true)

    for {name, 1} <- Enum.sort(uses), not is_map_key(inside, name), name not in head do
      IO.warn(lone(name), Macro.Env.stacktrace(env))
    end

    :ok
  end

  defp lone(name),
    do:
      "the variable `#{name}` is used once in this rule; write `_`, or `_#{name}` to keep " <>
        "the word, or leave the field out"

  # A variable that a rule names once, in a head, reads nothing, unless
  # it is a key of a demanded relation: the relation's guard names it
  # again (`Herbrand.Pass.Demand`); or the head is of an inline
  # relation, whose reader has a value there, so that naming it once
  # leaves the column to the reader. Only the module's own declarations
  # say which relations are demanded or inline, so this waits for all
  # of them.
  defp lone_heads(entries, {inline, demanded, own} = declared, env) do
    Enum.each(entries, fn
      %{statement: %IR.Component{}, members: members} ->
        lone_heads(members, declared, env)

      %{statement: %IR.Rule{heads: heads, body: body}, lines: lines} ->
        {outer, _counted} = body_vars(body)
        asked = Enum.flat_map(heads, &asked(&1, demanded))

        named =
          for %IR.Atom{relation: relation, args: args} <- heads,
              relation not in inline,
              judged?(relation, own),
              value <- IR.values(args),
              name <- vars(value),
              do: name

        uses = Enum.frequencies(named ++ outer)
        {[], line} = List.keyfind(lines, [], 0)

        for name <- named |> Enum.uniq() |> Enum.sort(), uses[name] == 1, name not in asked do
          IO.warn(lone(name), Macro.Env.stacktrace(%{env | line: line}))
        end

      _other ->
        :ok
    end)
  end

  # The variables a body can bind: those of its positive atoms and of
  # either side of an equality. An alternative of a disjunction counts as
  # the whole body would, so a variable only some alternatives bind is
  # not reported: that takes more than one rule's shape to decide.
  defp bindable(literals) do
    Enum.flat_map(literals, fn
      %IR.Atom{args: args} -> args |> IR.values() |> Enum.flat_map(&vars/1)
      %IR.Compare{op: :eq, left: left, right: right} -> vars(left) ++ vars(right)
      %IR.Or{alternatives: alternatives} -> Enum.flat_map(alternatives, &bindable/1)
      _other -> []
    end)
  end

  # Every variable occurrence of a body, split into those outside any
  # aggregate and those inside one.
  defp body_vars(literals) do
    Enum.reduce(literals, {[], []}, fn literal, {outer, counted} ->
      {more_outer, more_counted} = literal_vars(literal)
      {outer ++ more_outer, counted ++ more_counted}
    end)
  end

  defp literal_vars(%IR.Atom{args: args}), do: split(IR.values(args))
  defp literal_vars(%IR.Not{literal: literal}), do: literal_vars(literal)
  defp literal_vars(%IR.StringConstraint{left: left, right: right}), do: split([left, right])
  defp literal_vars(%IR.Compare{left: left, right: right}), do: split([left, right])

  defp literal_vars(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> body_vars()

  defp split(exprs) do
    {Enum.flat_map(exprs, &vars/1), Enum.flat_map(exprs, &counted_vars/1)}
  end

  # The variables of an expression outside any aggregate.
  defp vars(%IR.Var{name: name}), do: [name]
  defp vars(%IR.Aggregate{}), do: []
  defp vars(other), do: other |> IR.parts() |> Enum.flat_map(&vars/1)

  defp counted_vars(%IR.Aggregate{body: body}) do
    {outer, counted} = body_vars(body)
    outer ++ counted
  end

  defp counted_vars(other), do: other |> IR.parts() |> Enum.flat_map(&counted_vars/1)

  @spec fail(Macro.Env.t(), String.t()) :: no_return()
  defp fail(%Macro.Env{file: file, line: line}, message), do: fail_at(file, line, message)

  @spec fail_at(Path.t(), pos_integer(), String.t()) :: no_return()
  defp fail_at(file, line, message),
    do: raise(CompileError, file: file, line: line, description: message)
end
