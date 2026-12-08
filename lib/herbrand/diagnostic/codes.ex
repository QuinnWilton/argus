defmodule Herbrand.Diagnostic.Codes do
  alias Herbrand.Diagnostic.Codes.Examples

  # The table is data, and the module's documentation is written from it
  # below: a code is said once, here.
  @families [
    {"Linking rule modules",
     "What `Herbrand.Link` finds as it joins rule modules into a program.",
     [
       {"H0101", :unknown_relation, :error,
        "an atom, a directive, a binding or a demand names a relation nothing declares",
        "A relation is declared once, with `relation` or `input`, in the module that reads it or in one it includes.",
        "declare the relation, `include` the module that does, or correct the name"},
       {"H0102", :unknown_field, :error, "an atom names a field its relation does not have",
        "A named argument is a column of the relation's declaration.",
        "name one of the relation's columns"},
       {"H0103", :arity, :error,
        "an atom or a fact gives a relation the wrong number of arguments",
        "By position an atom gives every column, in the order the relation declares them.",
        "give one argument for each column, or name the fields you mean (`r(a: x)`) and leave the rest out"},
       {"H0104", :positional_too_wide, :error,
        "a relation of more than three columns is read by position",
        "Past three columns a reader cannot tell which argument is which, so the atom names its fields.",
        "name the fields: `r(a: x, d: y)`; a field left out is a wildcard"},
       {"H0105", :incomplete, :error, "a head or a fact leaves a field out",
        "A rule derives whole rows and a fact states one: every column has a value.",
        "give every column of the relation a value"},
       {"H0106", :not_rules, :error, "a module that is linked or included is no rule module",
        "Only a module that says `use Herbrand.Rules` holds statements to link.",
        "name a module that says `use Herbrand.Rules`"},
       {"H0107", :circular_include, :error, "rule modules include each other in a circle",
        "An include splices a module's statements in, and a circle of them has no end.",
        "move what both modules need into a third that each includes"},
       {"H0108", :stale_build, :error,
        "a rule module was compiled against another build of Herbrand",
        "A rule module holds its statements in the shape Herbrand's IR had when it was compiled.",
        "compile the rule modules again: `mix compile --force`"},
       {"H0109", :ambiguous_relation, :error,
        "one atom of a component resolves to relations of different columns in two instances",
        "A component's rule is one text in every instance, so each atom in it reads relations of one shape.",
        "give the relations the atom may resolve to the same columns, or name another relation in one of the scopes"},
       {"H0110", :private_relation, :error,
        "a statement names a relation that is private to another module",
        "A relation declared `private: true` is its module's own working: only that module's rules, facts, directives and bindings name it, so it can change by reading that module alone. Its name is its module's too, so the statement's module may declare a relation of the name for itself. The relation of a private demanded relation's keys is private with it.",
        "read a relation the module offers (to ask for a private demanded relation, ask through one); declare the relation in this module if it is meant to be this module's; or, in the module that declares it, drop `private: true`"}
     ]},
    {"Components and instances", "What does not hold together once instances are made.",
     [
       {"H0201", :unknown_component, :error,
        "an instance or a component names a component nothing declares",
        "A component is declared with `component Name do ... end` in the module that instantiates it, or in one it includes.",
        "declare the component, `include` the module that does, or correct the name"},
       {"H0202", :circular_inheritance, :error,
        "a component extends itself, through other components or at once",
        "A component holds its parent's statements before its own.",
        "break the circle: a component extends one that does not extend it"},
       {"H0203", :circular_instantiation, :error,
        "a component instantiates itself, through other components or at once",
        "An instance is its component's statements written out, and a component that holds an instance of itself has no end.",
        "instantiate a component that does not instantiate this one"},
       {"H0204", :unresolved_instance, :error,
        "a relation is read through an instance that is not there",
        "`walk.reaches` is the relation `reaches` of the instance `walk` of the scope it is written in.",
        "make the instance (`instance walk = Component`) in that scope, or correct its name"},
       {"H0205", :binding_unknown_member, :error,
        "an instance binds a member its component does not declare",
        "`instance walk = Reach, edge: calls` gives `Reach`'s relation `edge` the rows of `calls`.",
        "bind one of the relations the component declares"},
       {"H0206", :binding_width, :error,
        "an instance binds a member to a relation of another number of columns",
        "A binding is the rule that copies the relation into the member, column for column.",
        "bind a relation of as many columns, or write the rule yourself: `rule walk.edge(a, b), do: wide(a, b, _)`"},
       {"H0207", :binding_derived_member, :error,
        "an instance binds a member that its component derives itself",
        "A binding fills a relation the component reads and leaves to whoever instantiates it.",
        "bind a member the component does not derive, or add rows with a rule of your own (`rule walk.member(...)`)"},
       {"H0208", :type_parameter_missing, :error,
        "an instance gives a type parameter of its component no type",
        "A component's `type node` is a type each instance gives, `instance walk = Reach[node: symbol]`, and its relations hold that type wherever the component names the parameter.",
        "give the type in brackets after the component's name, or declare the parameter with the type it is when none is given (`type node, default: symbol`)"},
       {"H0209", :type_parameter_unknown, :error,
        "an instance gives a type to a parameter its component does not have",
        "The names in brackets after a component's name are the type parameters the component declares.",
        "name one of the component's type parameters, or declare the parameter in the component (`type node`)"},
       {"H0210", :type_parameter_outside, :error,
        "a type parameter is declared outside any component",
        "A type with no type of its own is what a component leaves to its instances. At the top level nothing gives it one.",
        "say the type (`type node :: subtype(symbol)`), or declare the parameter in the component that uses it"}
     ]},
    {"Declarations", "Relations, types, directives and facts that are not declared whole.",
     [
       {"H0301", :duplicate_relation, :error, "a relation is declared twice",
        "A program has one relation of a name, and names match without regard to case.",
        "rename the one in a module of your own; or, where only its own module names it, declare it `private: true`, which makes the name the module's own"},
       {"H0302", :duplicate_type, :error, "a type is declared twice",
        "A type is known by its name.", "rename one of the two types"},
       {"H0303", :unknown_type, :error,
        "a column, a field or a cast names a type nothing declares",
        "A type is a primitive (`symbol`, `number`, `f64`, ...) or one declared with `type`.",
        "declare the type, or correct the name"},
       {"H0304", :recursive_type, :error, "a record or a subtype is declared in terms of itself",
        "Only a union or a list may hold values of its own type.",
        "make the type a union (`type t :: leaf() | node(next: t)`) or a list"},
       {"H0305", :duplicate_directive, :error, "a relation is given the same directive twice",
        "A relation is an input once, an output once and has one limit.",
        "drop one of the two directives"},
       {"H0306", :lattice_columns, :error, "a relation has more than one lattice column",
        "A lattice relation keeps one least or greatest value for each row of its other columns.",
        "keep one `min(...)` or `max(...)` column; carry the others as `witness(...)` columns or in a relation of their own"},
       {"H0307", :lattice_unordered, :error, "a lattice column is of a type with no order",
        "`min` and `max` keep the least and the greatest of numbers or strings.",
        "make the column a number or a string"},
       {"H0308", :fact_not_constant, :error, "a fact holds a value that is not a constant",
        "A fact states one row, with no condition and nothing to compute.",
        "write the constant, or state the row with a rule"},
       {"H0309", :no_output, :error, "the program has no output",
        "A relation is computed only where an output depends on it, so a program with none computes nothing.",
        "mark what the program is for: `output name`"},
       {"H0310", :derives_input, :warning, "a rule derives an input relation",
        "An input's rows are given from outside; a rule that adds to them is usually a head that names the wrong relation.",
        "if it is meant, say so: `rule name(...), derives_input: true do`"},
       {"H0311", :unreached_relation, :warning, "no output depends on a relation",
        "A relation nothing reads on the way to an output is never computed.",
        "read it, make it an output, delete it, or declare it `library: true` if programs outside the project read it"},
       {"H0312", :underived, :error,
        "a relation is read, and nothing derives it and it is no input",
        "Asked of a complete program (`complete: true`): the relation is empty in every solve, which is what a declaration left out of step looks like.",
        "declare it `shared: true` in a module both programs include if another program derives it, `input name(...)` if it is given from outside, or include the rules that derive it"}
     ]},
    {"Types", "A value of one type where another is held.",
     [
       {"H0401", :type_conflict, :error, "a variable is used at two types",
        "A variable has one value, and so one type, in a rule: an atom's column binds or tests it at the column's own type, an integer's too.",
        "use two variables, or convert one use (`to_string(n)`, `to_float(n)`)"},
       {"H0402", :constant_kind, :error,
        "a constant or a computed argument of one kind stands where a column holds another",
        "A string is a `symbol`, a whole number is of a number type, and a float is an `f32` or an `f64`. An expression written as an atom's argument is of the type its value has.",
        "write a value of the column's type"},
       {"H0403", :integer_width, :error, "a whole number does not fit its type",
        "Each number type holds a range of values.",
        "widen the column's type (`int64`), or write a number the type holds"},
       {"H0404", :compare_types, :error, "two values of different types are compared",
        "Values of different types are never equal and have no order between them. Integers of two types are compared at the narrowest type that holds every value of both, with nothing written; `uint64` and a signed type have none.",
        "compare values of one type, converting one side (`to_string(n)`, `to_float(n)`, `to_int64(u)`)"},
       {"H0405", :unordered_compare, :error,
        "`<`, `<=`, `>` or `>=` is asked of a type with no order",
        "Numbers and strings have an order; a boolean has none.", "compare with `=` or `!=`"},
       {"H0406", :string_test_type, :error,
        "`matches?` or `contains?` is given what is not a string",
        "Both test a string against a string.",
        "make a string of the value first: `to_string(n)`"},
       {"H0407", :arithmetic_mixed, :error, "arithmetic mixes two number types",
        "Arithmetic is over one type, which is its result's. Integers of two types meet at the narrowest type that holds every value of both, with nothing written: a `number` times an `int64` is an `int64`. Nothing else is converted without being asked: `to_float` makes an `f64` of any number, `trunc` a `number` of a float, and `to_int8` to `to_uint64` an integer of another type where that type holds the number.",
        "convert one side: `to_float(n)`, `trunc(x)`, or, for a `uint64` beside a signed integer, `to_int64(u)` or `to_uint64(n)`"},
       {"H0408", :arithmetic_operand, :error,
        "an arithmetic or bit operator is applied to what it does not take",
        "`+ - * /` take numbers of one type, `<>` strings, and the bit operators whole numbers.",
        "apply the operator to values of the type it takes"},
       {"H0410", :function_arity, :error, "a function is given the wrong number of arguments",
        "Each function takes a fixed number of values, but `min` and `max` take two or more and `hash` and `hash128` one or more.",
        "give the function the arguments it takes"},
       {"H0411", :function_types, :error,
        "a function is given a value of a type it does not take",
        "Each function says what it takes: `strlen` a string, `trunc` a float, `substr` a string and two `number`s, `min` and `max` numbers of one type or integers of types one type holds.",
        "convert the argument first (`to_string(n)`, `to_float(n)`, `trunc(x)`, `to_int32(n)`)"},
       {"H0412", :unknown_function, :error,
        "an expression calls a function the language does not have",
        "The functions are `to_string`, `to_number`, `to_float`, `trunc`, the conversion to each integer type (`to_int8`, `to_int16`, `to_int32`, `to_int64`, `to_uint8`, `to_uint16`, `to_uint32`, `to_uint64`), `strlen`, `substr`, `cat`, `hash`, `hash128`, `id_with`, `id_low`, `min`, `max`, `range` and the arithmetic and bit operators.",
        "call one of the language's functions; a relation is read as a literal of the body, not as a value"},
       {"H0413", :tuple_shape, :error,
        "a tuple does not have the shape of the record it stands for",
        "A record's tuple has one component for each field, each of the field's type.",
        "give the tuple the record's components, in the order the type declares them"},
       {"H0414", :head_type, :error,
        "a head derives a value of one type into a column of another",
        "A row holds, in each column, a value of the column's type. An integer fills a column of an integer type that holds every value of its own, with nothing written.",
        "derive a value of the column's type, converting it if that is meant: `to_int32(n)` is the `number` an `int64` is, where it is one"},
       {"H0415", :aggregate_type, :error,
        "`sum`, `mean`, `min` or `max` is taken of what is not a number",
        "The aggregates combine numbers. A string has an order, and a `min` or a `max` over a body still takes none: FlowLog's aggregates are of numbers, so a rule that took the least string of a body would have no engine to run on. A lattice column keeps the least or the greatest string of a group, by the strings' bytes.",
        "aggregate a number, or `count` the matches; for the least or greatest string of a group, derive the strings into a `min(symbol)` or `max(symbol)` column"}
     ]},
    {"Nominal, closed and sealed types",
     "Types that are a `symbol` or a number to an engine, and their own type to a rule.",
     [
       {"H0501", :nominal_meet, :error, "two nominal subtypes meet in one variable",
        "A column of one subtype never joins a column of another: that is what the subtypes are declared for.",
        "join through the relation that relates the two, or write `as(x, type)` where the one value is meant as both"},
       {"H0502", :nominal_compare, :error, "values of two nominal subtypes are compared",
        "Two subtypes of one parent are different types.",
        "compare values of one subtype, or cast one side: `as(x, type)`"},
       {"H0503", :nominal_head, :error,
        "a head derives a parent's value, or another subtype's, into a subtype's column",
        "Every `func_id` is a `symbol`, and not every `symbol` is a `func_id`.",
        "read the value from a column of the subtype, or write `as(x, type)` if it is one"},
       {"H0504", :cast_representation, :error,
        "`as` casts between types of different representations",
        "`as(x, type)` names a value's type and changes no value: a string as a subtype of `symbol`, an integer as an integer type that holds every value of its own (`as(n, int64)`).",
        "convert the value (`to_string(n)`, `to_number(s)`, `to_int8(n)`), which makes another value or none, where a cast only names the type"},
       {"H0505", :closed_member, :error,
        "a string written where a closed type is held is none of its members",
        "A closed type lists its values, so a misspelt one is an error and not a rule that never fires.",
        "write one of the type's members, or add the string to the type's declaration"},
       {"H0506", :closed_declaration, :error,
        "a closed type is not declared as a list of strings, each once",
        "`type restart :: one_of(\"permanent\", \"transient\")` is a subtype of `symbol` that lists its members.",
        "list the members as strings, each once"},
       {"H0507", :sealed_value, :error,
        "a rule outside a sealed subtype's makers makes a value of it",
        "A sealed subtype (`made_by: [...]`) has the values its inputs give, its facts state and its makers' rules make, and no other.",
        "read the value from a relation that holds the type, or name this rule's relation in the type's `made_by:`"},
       {"H0508", :closed_value, :error,
        "a rule makes a value of a closed type that is no member written out",
        "A closed type's values are its members. A cast of a value and a computed string could be any string, so neither makes one: a value of the type is read from a column of it, or written as a member.",
        "write the member meant, in a rule for each case, or read the value from a column of the type"}
     ]},
    {"Safety", "A rule whose variables are not all bound by what may bind them.",
     [
       {"H0601", :unbound_head, :error, "a head's variable is bound by no literal of the body",
        "A rule derives a row for each match of its body, and every value in the row comes from the match.",
        "bind the variable with a positive atom or an equality, or write a constant"},
       {"H0602", :unbound_read, :error,
        "a negation, a comparison or a function reads a variable no positive atom binds",
        "A negated atom and a comparison test values; they give none.",
        "bind the variable with a positive atom first"},
       {"H0603", :no_positive_atom, :error, "a rule's body has no positive atom",
        "A rule derives its head from the rows its body matches, and a body of tests alone matches none.",
        "read a relation in the body, or state the row with `fact`"},
       {"H0604", :wildcard_value, :error, "`_` stands where a value is needed",
        "`_` matches any value and is none: it stands in a positive atom's argument, and in a term taken apart.",
        "name a variable that something binds, or write a constant"},
       {"H0605", :aggregate_empty, :error,
        "an aggregate's body reads no relation and no variable",
        "An aggregate is a value over the matches of its body.",
        "give the aggregate an atom to range over: `count(edge(f, _))`"},
       {"H0606", :aggregate_self, :error,
        "an aggregate's body reads the variable the aggregate gives its value to",
        "`n = count(...)` binds `n` once the count is taken.",
        "name another variable inside the aggregate"},
       {"H0607", :aggregate_group_inside, :error,
        "a variable that picks an aggregate's group is bound only inside the aggregate",
        "A variable the body shares with the rest of the rule picks the group, and the rule has to say which groups there are. A variable two aggregates of the rule both name is shared so, and the fault names the two.",
        "bind the variable with a positive atom outside the aggregate"},
       {"H0608", :aggregate_unbound, :error,
        "an aggregate's body reads a variable no atom there binds",
        "Inside an aggregate, as in a rule, a comparison tests values an atom gives.",
        "bind the variable with an atom of the aggregate's body"},
       {"H0609", :aggregate_fixed_target, :error,
        "an aggregate's target has one value for each group",
        "`sum(w, over: ...)` combines the values `w` takes over the body's matches.",
        "aggregate a variable the body binds, or use the value itself"},
       {"H0610", :computed_in_test, :error, "a computed value stands in an atom that only tests",
        "A negated atom binds no column, and has none to hold to a value that only an equality gives (`w = v + 1`); neither has an atom of an aggregate for a value computed outside it, nor a term of either for a computed field.",
        "read the value from a relation that holds it as a column, and test beside that atom; for an aggregate, write the expression as its atom's argument (`count(size(n, v + 1))`)"},
       {"H0611", :record_in_test, :error,
        "a record that a term holds stands whole in an atom that only tests",
        "An engine that holds a value as an id holds a record by its fields.",
        "take the record apart where the term holds it: `[{size, name} | _]`"},
       {"H0612", :negated_term_variable, :error,
        "a term of a negated atom names a variable nothing else binds",
        "A negated atom tests the values it is given: its term binds nothing.",
        "bind the variable with a positive atom, or write `_` for a field that may hold anything"},
       {"H0613", :unused_variable, :warning, "a variable is used once in a rule",
        "A variable named once joins nothing, which is often a misspelling of one that does.",
        "write `_`, or `_name` to keep a word for what is not read, or leave the field out of a named atom"},
       {"H0614", :impossible_unbound, :error,
        "a rule a comparison of constants makes impossible leaves a variable with no value",
        "A rule no row can match derives nothing, and an engine drops it unread. It is a rule all the same: a variable no literal binds has no value whatever the comparison says. The comparison may be one an inline relation's rule comes to where it is written in: the rule's head holds a constant where the atom holds another.",
        "bind the variable with a positive atom, or take the rule out"}
     ]},
    {"Stratification",
     "A relation read, inside the recursion that derives it, in a way more rows would undo.",
     [
       {"H0701", :negation_in_recursion, :error,
        "a relation is negated inside the recursion that derives it",
        "`not r(x)` holds once `r` is whole, and inside its own recursion `r` is not.",
        "derive the negated relation below the recursion, in rules that do not read what the recursion derives"},
       {"H0702", :aggregate_in_recursion, :error,
        "a relation is aggregated inside the recursion that derives it",
        "A count is of a whole relation, and inside its own recursion the relation is not whole.",
        "aggregate below or above the recursion; for a least or greatest value use a `min` or `max` column"},
       {"H0703", :lattice_read, :error,
        "a lattice value is read inside its recursion in a way a better value undoes",
        "Inside the recursion a `min` column holds the least value so far, which a later round may improve.",
        "carry the value into the head, compare it in the direction a better value keeps (`d < 5` of a `min`), or read it after the recursion"}
     ]},
    {"Preference and witnesses", "What `prefer:` and `witness(...)` columns ask.",
     [
       {"H0801", :prefer_by, :error,
        "a preference is grouped by what is not one of the relation's columns, each once",
        "`prefer: [by: [:func, :mod]]` names the columns that say which rows compete.",
        "name columns of the relation, each once"},
       {"H0802", :prefer_lattice, :error,
        "a relation has a preference and a lattice or witness column",
        "A lattice keeps one row a group and a preference the rows of the earliest tier: a relation has one or the other.",
        "keep the preference or the lattice column"},
       {"H0803", :tier_on_input, :error, "a rule in a later tier derives an input relation",
        "An input's rows are given, and are in no tier for a rule's to come after.",
        "copy the input into a relation with the preference, and derive that"},
       {"H0804", :tier_without_preference, :error,
        "a rule is in a later tier of a relation with no preference",
        "`tier: n` orders a relation's rules for its preference.",
        "declare the preference (`prefer: [by: [...]]`), or drop `tier:`"},
       {"H0805", :prefer_in_recursion, :error,
        "a relation with a preference is derived inside a recursion",
        "Which tier is the earliest that derives a row has to be settled before the recursion reads it.",
        "derive the relation below the recursion; or drop the preference and give the later tier's rule the negation of what sets the earlier tier apart, read from below the recursion"},
       {"H0806", :witness_without_lattice, :error,
        "a relation has a witness column and no lattice column",
        "A witness is carried with the least or greatest value of a `min` or `max` column.",
        "give the relation a `min(...)` or `max(...)` column, or make the column a plain one"},
       {"H0807", :witness_unordered, :error, "a witness column is of a type with no order",
        "Among rows of the best lattice value the least witness is kept.",
        "make the witness a number or a string"},
       {"H0808", :witness_on_input, :error, "an input relation has a witness column",
        "A witness is chosen among the rows rules derive; an input's rows are given as they are.",
        "declare the input's column plain, and derive a relation with the witness from it"},
       {"H0809", :witness_read, :error,
        "a witness is read inside its own recursion otherwise than by carrying it",
        "Inside the recursion a witness is not final.",
        "carry each witness of the atom into the same witness of the head, or read it in a rule after the recursion"}
     ]},
    {"Inline relations and ranges", "What `inline: true` and `range` ask.",
     [
       {"H0901", :inline_declared, :error,
        "an inline relation is also what only a computed relation can be",
        "An inline relation is never computed: it is no input, no output and no shared relation, and has no limit, lattice, witness or preference.",
        "drop `inline: true`, or drop what asks for the relation to be computed"},
       {"H0902", :inline_without_rule, :error, "an inline relation has no rule",
        "A rule that reads an inline relation reads its rules in its place, and with none it could never hold.",
        "give the relation a rule, or state its rows with rules of constants (`rule kind(k), do: k = \"call\"`)"},
       {"H0903", :inline_cycle, :error,
        "an inline relation reads itself through inline relations alone",
        "Writing the rules in would never end.",
        "make one relation of the circle a computed one: drop its `inline: true`"},
       {"H0904", :inline_not_alone, :error,
        "a negation or an aggregate reads an inline relation whose rule does not stand alone",
        "A negation or an aggregate reads the relation as a relation, so each of its rules binds its own head.",
        "bind every head variable in the rule's own body, or drop `inline: true`"},
       {"H0905", :range_place, :error, "`range` is not alone on one side of `=` in a rule's body",
        "`x = range(a, b)` gives `x` each whole number from `a` toward `b`.",
        "bind a variable first (`n = range(a, b)`) and use the variable"}
     ]},
    {"Demand", "What a demanded relation, and the relation of the keys asked of it, ask.",
     [
       {"H1001", :demand_unasked, :error, "a demanded relation is read, and nothing asks for it",
        "`relation r(...), demand: [:key]` declares `r_asked(key)`, and `r` holds rows only for the keys that relation holds. With no rule, fact or binding that derives it, `r` is empty in every solve and a negation of it holds everywhere: what the rules that asked look like once they are left out.",
        "ask for the keys that are read: `rule r_asked(key), do: ...`"},
       {"H1002", :demand_key, :error,
        "a demand's key is not columns of the relation that hold plain values",
        "`demand: [:func]` names the columns a reader asks by: columns of the relation, of rows and not a lattice's or a witness's, since a key that changes as a solve goes guards nothing.",
        "name columns of the relation that are neither lattice nor witness columns"},
       {"H1003", :demanded_input, :error, "an input relation is demanded",
        "A demand guards the rules that derive a relation, and an input has none.",
        "drop `demand:`: an input is given whole"},
       {"H1004", :demanded_member_bound, :error,
        "an instance binds a demanded member to a relation",
        "A binding gives a member every row of a relation, asked for or not.",
        "ask through the member's own relation (`rule walk.member_asked(k), do: ...`, or bind that), or bind a member that is not demanded"},
       {"H1005", :demand_heads, :error,
        "a rule of several heads derives a demanded relation under different guards",
        "Each head of a demanded relation is read with its own guard, and one body has one.",
        "write the rule once for each head"},
       {"H1007", :demand_negated, :warning,
        "a demanded relation is negated or counted at a key the rule does not say is asked for",
        "At a key nothing asked for a demanded relation holds no row, so `not r(k, _)` holds there and a count of it at `k` is 0: the rule then means \"nothing asked\" where it reads as \"no such row\". A count that ranges over the key (its variable stands nowhere else in the rule) is of the rows there are, and is not warned of.",
        "say the key is asked for: beside a negation, `r_asked(k) and not r(k, _)`; inside a count, `count(r(k, _) and r_asked(k))`, which counts the same rows (beside the count, `r_asked(k)` holds the whole rule to the keys asked for)"},
       {"H1008", :guard_written, :warning,
        "a rule of a demanded relation writes the relation's guard itself",
        "Every rule of a demanded relation is read with the atom of the keys asked for in its body already.",
        "drop the literal"},
       {"H1009", :demand_relation, :error,
        "a program built as data names a demand relation that cannot be one",
        "The macros declare the relation of the keys asked of a demanded relation themselves. A program built as data may name another, which is of the demanded relation's scope, is not the relation itself, has a column of each key's type, and has no lattice or witness column and no preference.",
        "declare the demand with the macros (`demand: [:column, ...]`), or name a plain relation of the same scope with a column for each key"}
     ]},
    {"Union values and lists", "What types whose values are built ask.",
     [
       {"H1101", :value_type_in_component, :error,
        "a union or list type is declared in a component",
        "A value's type is one type in the whole program, and a component's declarations are made once for each instance.",
        "declare the type at the top level"},
       {"H1102", :union_without_constructor, :error, "a union type has no constructor",
        "A union's values are its constructors' terms.",
        "give the union a constructor: `type t :: none()`"},
       {"H1103", :constructor_twice, :error, "a union declares a constructor twice",
        "A term names its constructor, which is one of its union.",
        "rename one of the two constructors"},
       {"H1104", :field_twice, :error, "a constructor names a field twice",
        "A constructor's fields are named, each once.", "rename one of the two fields"},
       {"H1105", :type_in_place, :error,
        "a union or list type is written in place where a type is named",
        "A union and a list are known by their names: two list types of one element are two types.",
        "declare the type (`type names :: list(symbol)`) and name it"},
       {"H1106", :subtype_of_value, :error, "a subtype is declared of a union or list type",
        "A subtype is of a string or a number.",
        "declare a union with the constructors meant, or a subtype of `symbol`"},
       {"H1107", :unknown_constructor, :error,
        "a term names a constructor its union does not declare",
        "`{:called, site, caller}` is the constructor `called` of the union its place holds.",
        "name one of the union's constructors"},
       {"H1108", :constructor_arity, :error,
        "a term gives a constructor the wrong number of fields",
        "A term gives each field of its constructor, in the order the union declares them.",
        "give every field; `_` skips one where a term is taken apart"},
       {"H1109", :term_type, :error, "a term of one type stands where another is held",
        "A column of a union holds that union's terms, and a column of a list that list's.",
        "write a term of the type held there"},
       {"H1110", :value_operation, :error,
        "an order, arithmetic, a string function, an aggregate, a lattice or a witness is asked of a union value or a list",
        "Values compare with `=` and `!=` only.",
        "take the value apart and work on the number or the string it holds"},
       {"H1111", :ambiguous_constructor, :error,
        "a term's constructor is declared by two unions, in a place that asks for neither",
        "A term is of the union its place asks for: its column, the field around it, or the other side of its comparison.",
        "say which: `as({:nowhere}, place)`"},
       {"H1112", :list_max, :error, "a list's `max:` is not a length from 1 to 254",
        "`list(symbol, max: 6)` holds lists of at most six elements.",
        "give `max:` a whole number from 1 to 254"},
       {"H1113", :bound_type, :error,
        "`bound:` is given to a type that is neither a union nor a list",
        "A bound counts the values a solve builds, and only unions and lists are built.",
        "drop `bound:`, or put it on the union or the list that holds the type"},
       {"H1114", :bound_value, :error, "a type's `bound:` is not a number of values from 1",
        "`bound: n` stops a solve that would build more than `n` values of the type.",
        "give `bound:` a whole number from 1"},
       {"H1115", :reserved_name, :error,
        "a relation, a type or a constructor has a name that lowering makes",
        "A preference, a witness column, a range, a union's constructors and a list's cells are lowered to relations named for them (`name__...`, `herbrand__...`).",
        "rename it"},
       {"H1116", :unbounded_growth, :warning,
        "a recursion builds a value around one it reads, of a type with no bound",
        "A solve of it may never be done: each round can build a larger value.",
        "bound the list's length (`list(t, max: n)`) or the type's values (`type t :: ..., bound: n`)"}
     ]},
    {"A program an engine hosts",
     "Asked with `interface: true`: what an incremental engine needs of a program's inputs and outputs.",
     [
       {"H1201", :mode_on_derived, :error, "a relation that rules derive is declared with a mode",
        "A mode says how an input changes between solves; an engine works out a derived relation's.",
        "declare it `relation name(...)`, or `input name(...)` if it is read from outside"},
       {"H1202", :input_not_mutable, :error, "an input relation is not declared `mutable`",
        "An engine keeps its dataflow between solves, and deletes the rows an input loses.",
        "declare it `input name(...)`, which declares an input `mutable`"},
       {"H1203", :input_tuple_column, :error, "an input relation has a record column",
        "Rules build records; an input's rows are strings and numbers.",
        "give the input a column for each field, and build the record in a rule"},
       {"H1204", :no_live_input, :error, "no output depends on any input",
        "An engine keeps a program's outputs up to date as its inputs change, so it needs an input that an output depends on.",
        "declare what the program reads from outside: `input name(...)`"},
       {"H1205", :no_live_output, :error, "the program derives no output anything gives rows to",
        "An engine keeps a program's outputs up to date as its inputs change, so it needs an output a rule or a fact derives.",
        "derive the output, or mark as `output` a relation that is derived"},
       {"H1206", :output_file_twice, :error, "two output relations are written to one file",
        "Each output is a file of its own.", "give one of them another `file:`"},
       {"H1207", :io_without_columns, :error, "an input or output relation has no columns",
        "An engine exchanges rows, and a relation of no columns has none to exchange.",
        "give the relation a column, or keep it inside the program"},
       {"H1208", :io_column_type, :error,
        "an input or output relation has a column of a type an engine cannot exchange",
        "An engine exchanges rows of strings and numbers.",
        "make the column a string or a number, converting in a rule"},
       {"H1209", :io_boolean_field, :error,
        "an input's or an output's values reach a constructor with a boolean field",
        "An engine that holds a value as an id exchanges the values' constructors' rows, which are of strings and numbers.",
        "make the field a number or a string, or two constructors"}
     ]},
    {"Names FlowLog cannot take",
     "Asked with `interface: true`. The language reserves no name: these are the engine's limits.",
     [
       {"H1301", :engine_name, :error,
        "FlowLog's program text cannot spell a relation's, a column's, a type's or a variable's name",
        "FlowLog's text takes names of letters, digits and `_`, and reads some words as its own.",
        "rename it"},
       {"H1302", :engine_keyword, :error,
        "FlowLog cannot host an input or output whose name is a Rust keyword in its generated engine",
        "FlowLog names a Rust type and a field for each input and output.",
        "rename the relation"},
       {"H1303", :engine_name_clash, :error,
        "FlowLog's generated engine cannot tell two inputs' or outputs' names apart",
        "FlowLog names a Rust type for each input and output, and two names that differ only in case or `_` come to one.",
        "rename one of the two"},
       {"H1304", :engine_string_test, :error,
        "a relation of two columns is named `match` or `contains`",
        "FlowLog's text reads an atom of such a relation as its own string test.",
        "rename the relation"}
     ]},
    {"A project's programs together",
     "What `Herbrand.Program.check_project/1` and the `:herbrand` compiler find.",
     [
       {"H1401", :project_duplicate_relation, :error,
        "two rule modules of a project declare a relation of one name",
        "No program includes both for the linker to see, and a later one would: a relation has one declaration in a project.",
        "declare it once, in a module both include, or rename one"},
       {"H1402", :lint_unloadable, :error, "a program names a lint that checks nothing",
        "A lint is a module that can be loaded and defines one of `Herbrand.Lint`'s callbacks.",
        "name the lint's module in full, and compile it before the program is checked"},
       {"H1403", :errors_elsewhere, :error,
        "a program has errors, all of them at rule modules whose diagnostics were not asked for",
        "A program is checked whole, with the rule modules of a dependency it includes, and the diagnostics answered are those at its own application's modules unless `of:` asks for others. An error at any module refuses the program: one that the answer would otherwise leave out is said here, once, with the modules to check for the rest.",
        "check the program with `of: :all`, or check the named modules' own project: the error is theirs to mend"}
     ]}
  ]

  @entries for {family, _about, entries} <- @families,
               {code, name, severity, title, explanation, fix} <- entries,
               do: %{
                 code: code,
                 name: name,
                 severity: severity,
                 family: family,
                 title: title,
                 explanation: explanation,
                 fix: fix,
                 example: Map.get(Herbrand.Diagnostic.Codes.Examples.all(), name)
               }

  @by_name Map.new(@entries, &{&1.name, &1})
  @by_code Map.new(@entries, &{&1.code, &1})

  if map_size(@by_name) != length(@entries) or map_size(@by_code) != length(@entries) do
    raise "a diagnostic code or name is in the table twice"
  end

  listing =
    Enum.map_join(@families, "\n", fn {family, about, entries} ->
      rows =
        Enum.map_join(entries, "\n", fn {code, name, severity, title, explanation, fix} ->
          warning = if severity == :warning, do: " (a warning)", else: ""

          "  * `#{code}` `#{inspect(name)}`#{warning} — #{title}. #{explanation} " <>
            "**Write instead:** #{fix}."
        end)

      "### #{family}\n\n#{about}\n\n#{rows}\n"
    end)

  @moduledoc """
  Every diagnostic Herbrand gives, as data: its code, its name, whether
  it is an error, what it says, why, and what to write instead.

  A code is promised (`Herbrand`, "What is promised"): a build matches
  on it and a reader looks it up here. A name is what Herbrand's own
  source says where it gives the diagnostic, and no place in the library
  spells a code but this table. `all/0` answers the table, and
  `explain/1` one entry as text, with a program at fault, what the
  check says of it, and the program put right, for each diagnostic a
  short program can show.

  A diagnostic's message is worded where it is given, with the names of
  the program at fault in it; its `help` is the table's "write instead"
  where the place has nothing more exact to say, so every diagnostic
  says what to write.

  ## Severity

  The severity here is the diagnostic's own. Two things change it. A
  fault of safety or stratification in a rule no output depends on is a
  warning with the same code, since FlowLog checks those only for rules
  that run. And `Herbrand.Check.project/1` drops an unreached relation
  (`:unreached_relation`) that another program of the project reads.

  ## The codes

  #{listing}
  """

  @typedoc """
  A program at fault, the program put right, and the message of the
  first: what `explain/1` shows for a code. `whole?` says the programs
  are whole modules, where each is otherwise a module's body.
  """
  @type example :: %{
          whole?: boolean(),
          wrong: String.t(),
          right: String.t() | nil,
          says: String.t()
        }

  @typedoc "One row of the table."
  @type entry :: %{
          code: String.t(),
          name: atom(),
          severity: Herbrand.Diagnostic.severity(),
          family: String.t(),
          title: String.t(),
          explanation: String.t(),
          fix: String.t(),
          example: example() | nil
        }

  @doc "Every diagnostic, in the order of their codes."
  @spec all() :: [entry()]
  def all, do: @entries

  @doc "The entry of a name (`:unknown_relation`) or of a code (`\"H0101\"`)."
  @spec fetch!(atom() | String.t()) :: entry()
  def fetch!(name) when is_atom(name) do
    case @by_name do
      %{^name => entry} -> entry
      _none -> raise ArgumentError, "no diagnostic is named #{inspect(name)}"
    end
  end

  def fetch!(code) when is_binary(code) do
    case @by_code do
      %{^code => entry} -> entry
      _none -> raise ArgumentError, "no diagnostic has the code #{inspect(code)}"
    end
  end

  def fetch!(other) do
    raise ArgumentError,
          "a diagnostic is asked for by its name (`:unknown_relation`) or its code " <>
            "(`\"H0101\"`), not by #{inspect(other)}"
  end

  @doc "A name's code."
  @spec code(atom()) :: String.t()
  def code(name) when is_atom(name), do: fetch!(name).code

  @doc "A code's name, or `nil` for a code that is not Herbrand's (a lint's, a host's)."
  @spec name(String.t()) :: atom() | nil
  def name(code) when is_binary(code) do
    case @by_code do
      %{^code => entry} -> entry.name
      _none -> nil
    end
  end

  @doc "What to write instead, for a name: the help of a diagnostic whose place says no more."
  @spec fix(atom()) :: String.t()
  def fix(name) when is_atom(name), do: fetch!(name).fix

  @doc """
  One entry as text a reader is shown: its code and name, what it says,
  why, and what to write instead.
  """
  @spec explain(atom() | String.t()) :: String.t()
  def explain(name_or_code) do
    entry = fetch!(name_or_code)

    """
    #{entry.code} (#{entry.name}, #{entry.severity}): #{entry.title}

    #{entry.explanation}

    Write instead: #{entry.fix}.
    #{shown(entry)}\
    """
  end

  defp shown(%{example: nil}), do: ""

  defp shown(%{example: example} = entry) do
    right =
      case Examples.source(example, :right) do
        nil -> ""
        source -> "\nPut right:\n\n#{indent(source)}"
      end

    """

    A program at fault:

    #{indent(Examples.source(example, :wrong))}
        #{entry.severity}[#{entry.code}]: #{example.says}
    #{right}\
    """
  end

  defp indent(source),
    do:
      source
      |> String.split("\n")
      |> Enum.map_join("\n", &if(&1 == "", do: "", else: "    " <> &1))

  @doc """
  The source of a rule module's body that shows an entry: the program
  at fault (`:wrong`) or the program put right (`:right`). `nil` for an
  entry that has no such program.
  """
  @spec example(atom() | String.t(), :wrong | :right) :: String.t() | nil
  def example(name_or_code, which) when which in [:wrong, :right] do
    case fetch!(name_or_code).example do
      nil -> nil
      example -> Examples.source(example, which)
    end
  end
end
