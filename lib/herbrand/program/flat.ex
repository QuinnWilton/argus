defmodule Herbrand.Program.Flat do
  @moduledoc false

  # A program resolved as a whole: components instantiated and every
  # relation reference bound to a declaration.
  #
  # Resolution follows FlowLog's, so that what is computed from it (the
  # manifest, `Herbrand.Program.Manifest`) is what the engine works to:
  #
  #   * names are matched without regard to case;
  #   * an instance's relations are named `instance.relation`, nested
  #     instances `outer.inner.relation`;
  #   * inside a component a bare name is the component's own relation if it
  #     declares one (shadowing a global of that name), else a relation of an
  #     enclosing instance, else a global; a dotted name starts at an
  #     instance made in the component, else at an enclosing or top-level
  #     instance, else is a top-level relation of that whole name (a
  #     module's private relation, `Herbrand.Link`);
  #   * a child component's statements follow its parent's.
  #
  # `Herbrand.Program` answers each of these by its own name, and says
  # there what each answers.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Program
  alias Herbrand.Program.Error

  @doc false
  @spec declarations(IR.Program.t()) :: %{IR.id() => %{String.t() => Program.resolved()}}
  def declarations(%IR.Program{} = program), do: elem(resolution(program), 0)

  # What `declarations/1` answers, and with it every reference the
  # program makes: the statement it is in, the name as spelled, and the
  # key of the relation it resolves to in the flat program.
  @doc false
  @spec resolution(IR.Program.t()) ::
          {%{IR.id() => %{String.t() => Program.resolved()}}, [Program.named()]}
  def resolution(%IR.Program{statements: statements}) do
    {state, declared} = everywhere(statements)

    declarations =
      Enum.reduce(state.refs, %{}, fn {id, spelled, resolved}, acc ->
        found =
          case declared do
            %{^resolved => %{fields: fields}} -> {:ok, fields}
            _ -> :undeclared
          end

        Map.update(acc, id, %{spelled => found}, fn names ->
          Map.update(
            names,
            spelled,
            found,
            &if(same_fields?(&1, found), do: &1, else: :ambiguous)
          )
        end)
      end)

    {declarations, Enum.reverse(state.refs)}
  end

  # Two instances of one declaration differ where a field is of a type
  # the component declares (`walk.node` in one, `far.node` in the
  # other), and are one declaration to whoever reads a field by name.
  defp same_fields?({:ok, fields}, {:ok, others}),
    do: Enum.map(fields, & &1.name) == Enum.map(others, & &1.name)

  defp same_fields?(found, other), do: found == other

  # The flat program with what no instance reached resolved too: each
  # such component as its own instance, under a name no program can
  # spell. With it, every relation by its key.
  defp everywhere(statements) do
    state = flatten(statements)

    instantiated =
      for {[index | _], _spelled, _resolved} <- state.refs, into: %{}, do: {index, true}

    state =
      statements
      |> Enum.with_index()
      |> Enum.reduce(state, fn
        {%IR.Component{name: name}, index}, state when not is_map_key(instantiated, index) ->
          init = %IR.Init{name: "?" <> name, component: name}
          given = %{retype: & &1, open?: true}
          instantiate(state, "", top_instances(statements), %{}, {init, [index]}, [], given)

        _other, state ->
          state
      end)

    {state, declared(Enum.reverse(state.top) ++ Enum.reverse(state.instantiated))}
  end

  @doc false
  @spec instantiate(IR.Program.t()) :: Program.instantiated()
  def instantiate(%IR.Program{statements: statements}) do
    state = flatten(statements)

    renamed =
      for {statement, id, via, resolve} <- Enum.reverse(state.statements) do
        {rename(statement, resolve), %{id: id, via: via}}
      end

    %{
      relations: Enum.reverse(state.top) ++ Enum.reverse(state.instantiated),
      types:
        for({decl, id, via} <- Enum.reverse(state.type_decls), do: {decl, %{id: id, via: via}}),
      bindings: Enum.reverse(state.bindings)
    }
    |> Map.merge(stated(renamed))
  end

  @doc """
  The rules, facts and directives of a flat program, each kind in the
  order it is written: what `instantiate/1` answers of them, and what a
  reader that rewrites some of them (`Herbrand.Pass.Demand.read/1`)
  answers again of what it made.
  """
  @spec stated([{IR.statement(), Program.origin()}]) :: %{
          statements: [{IR.statement(), Program.origin()}],
          rules: [{IR.Rule.t(), Program.origin()}],
          facts: [{IR.Fact.t(), Program.origin()}],
          inputs: [{IR.Input.t(), Program.origin()}],
          outputs: [{IR.Output.t(), Program.origin()}],
          limits: [{IR.Limit.t(), Program.origin()}]
        }
  def stated(statements) do
    %{
      statements: statements,
      rules: for({%IR.Rule{}, _origin} = entry <- statements, do: entry),
      facts: for({%IR.Fact{}, _origin} = entry <- statements, do: entry),
      inputs: for({%IR.Input{}, _origin} = entry <- statements, do: entry),
      outputs: for({%IR.Output{}, _origin} = entry <- statements, do: entry),
      limits: for({%IR.Limit{}, _origin} = entry <- statements, do: entry)
    }
  end

  @doc """
  The program with no component and no instance in it, given the same
  program instantiated (`instantiate/1`), and for each of its statements
  the index of the top-level statement it was made from: a top-level
  statement's own, and for what an instance declares or derives the
  `Herbrand.IR.Init` that made the instance (the outermost one, for an
  instance made inside a component). A component is the source of
  nothing: what it holds stands where it is instantiated.

  Every relation and type an instance declares is declared under its
  instance's name (`walk.reaches`, `runs.walk.reaches` for an instance
  made inside one), every rule, fact and directive of an instance is a
  statement that says those names, and each binding of an instance is
  the rule it stands for. A relation says its demand by the demand
  relation's name here.

  The flat program declares its types and then its relations, the top
  level's first and then each instance's, which is the order FlowLog
  lists them in. Rules, facts and directives follow in the order of the
  top level, an instance's standing where its `Herbrand.IR.Init` stood:
  its rules, then its facts, then its directives. A program that holds
  no component and no instance is itself.
  """
  @spec program(IR.Program.t(), Program.instantiated()) ::
          {IR.Program.t(), [non_neg_integer()]}
  def program(%IR.Program{statements: written} = program, flat) do
    if Enum.any?(written, &(is_struct(&1, IR.Component) or is_struct(&1, IR.Init))) do
      statements =
        for {statement, origin} <-
              flat.rules ++ flat.facts ++ flat.inputs ++ flat.outputs ++ flat.limits do
          {statement, place(origin)}
        end

      # Stable: what one instance makes of a kind stays in the order
      # it was made in.
      {statements, sources} =
        Enum.unzip(
          Enum.map(flat.types, fn {decl, origin} -> {decl, place(origin)} end) ++
            Enum.map(flat.relations, &{relation(&1), place(&1)}) ++
            Enum.sort_by(statements, fn {_statement, place} -> place end)
        )

      {%IR.Program{statements: statements}, sources}
    else
      {program, Enum.to_list(0..(length(written) - 1)//1)}
    end
  end

  # Where a statement stands at the top level: its own index, or that of
  # the outermost instantiation it was made through.
  defp place(%{via: [[index | _] | _]}), do: index
  defp place(%{id: [index | _], via: []}), do: index

  defp relation(%{name: name, fields: fields} = relation) do
    %IR.Relation{
      name: name,
      fields: fields,
      mode: relation.mode,
      library: relation.library,
      shared: relation.shared,
      prefer: relation.prefer,
      inline: relation.inline,
      demand: relation.demand && {relation.demand.relation, relation.demand.columns}
    }
  end

  # A statement with every relation reference rewritten by `resolve`.
  @doc false
  @spec rename(IR.statement(), (String.t() -> String.t())) :: IR.statement()
  def rename(%IR.Rule{heads: heads, body: body} = rule, resolve) do
    %{
      rule
      | heads: Enum.map(heads, &rename_head(&1, resolve)),
        body: Enum.map(body, &rename_literal(&1, resolve))
    }
  end

  def rename(%{relation: relation} = statement, resolve),
    do: %{statement | relation: resolve.(relation)}

  # A head's own relation, and those an aggregate among its arguments reads.
  defp rename_head(%IR.Atom{relation: relation, args: args} = atom, resolve) do
    args =
      case args do
        {:named, named} ->
          {:named, for({field, value} <- named, do: {field, rename_expr(value, resolve)})}

        args ->
          Enum.map(args, &rename_expr(&1, resolve))
      end

    %{atom | relation: resolve.(relation), args: args}
  end

  defp rename_literal(%IR.Atom{relation: relation} = atom, resolve),
    do: %{atom | relation: resolve.(relation)}

  defp rename_literal(%IR.Not{literal: literal} = negation, resolve),
    do: %{negation | literal: rename_literal(literal, resolve)}

  defp rename_literal(%IR.Or{alternatives: alternatives} = disjunction, resolve) do
    alternatives =
      Enum.map(alternatives, fn all -> Enum.map(all, &rename_literal(&1, resolve)) end)

    %{disjunction | alternatives: alternatives}
  end

  defp rename_literal(%{left: left, right: right} = literal, resolve),
    do: %{literal | left: rename_expr(left, resolve), right: rename_expr(right, resolve)}

  # Only an aggregate holds atoms inside a value.
  defp rename_expr(%IR.Aggregate{target: target, body: body} = aggregate, resolve) do
    %{
      aggregate
      | target: target && rename_expr(target, resolve),
        body: Enum.map(body, &rename_literal(&1, resolve))
    }
  end

  defp rename_expr(%IR.BinOp{left: left, right: right} = op, resolve),
    do: %{op | left: rename_expr(left, resolve), right: rename_expr(right, resolve)}

  defp rename_expr(%IR.Call{args: args} = call, resolve),
    do: %{call | args: Enum.map(args, &rename_expr(&1, resolve))}

  defp rename_expr(%IR.Tuple{elements: elements} = tuple, resolve),
    do: %{tuple | elements: Enum.map(elements, &rename_expr(&1, resolve))}

  defp rename_expr(%struct{} = term, resolve) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &rename_expr(&1, resolve))

  defp rename_expr(%IR.Cast{expr: inner} = cast, resolve),
    do: %{cast | expr: rename_expr(inner, resolve)}

  defp rename_expr(other, _resolve), do: other

  # ---------------------------------------------------------------------------
  # Linking: one flat program, as FlowLog's assembler builds it
  # ---------------------------------------------------------------------------

  @typedoc """
  The flat program as FlowLog's assembler links it, for whoever asks
  what a solve keeps (`Herbrand.Program.Manifest`): its relations, each
  rule as the keys of the relations it derives and reads, and the
  relations stated, read, written and limited, by key.
  """
  @type linked :: %{
          relations: [Program.declared()],
          rules: [%{heads: [String.t()], body: [String.t()]}],
          facts: MapSet.t(String.t()),
          inputs: %{String.t() => [{String.t(), String.t()}]},
          outputs: %{String.t() => [{String.t(), String.t()}]},
          limits: %{String.t() => non_neg_integer()},
          types: %{String.t() => IR.type()}
        }

  # A relation here is `%{key, name, fields}`: its name as written, and the
  # same in lower case, which is what references are matched on.
  @doc false
  @spec linked(IR.Program.t()) :: linked()
  def linked(%IR.Program{} = program) do
    # A demanded relation's rules are read with their guard: what a
    # solve keeps of a program follows what its rules read.
    flat = program |> instantiate() |> Herbrand.Pass.Demand.read()
    declared = declared(flat.relations)
    stated = for {%IR.Fact{relation: relation}, _origin} <- flat.facts, do: relation

    # Only here is a rule read as the rules FlowLog makes of it: whoever
    # asks for names alone does not pay for the rewriting.
    {rules, facts} =
      Enum.reduce(flat.rules, {[], stated}, fn {rule, _origin}, {rules, facts} ->
        {made, stated} = folded(rule)
        {made ++ rules, stated ++ facts}
      end)

    params = fn entries ->
      for {%{relation: name, params: params}, _origin} <- entries, do: {name, params}
    end

    rows = for {%IR.Limit{relation: name, rows: rows}, _origin} <- flat.limits, do: {name, rows}

    %{
      relations: flat.relations,
      rules: Enum.map(rules, &bound_rule(&1, declared)),
      facts: MapSet.new(facts, &bound(&1, declared)),
      inputs: directives(params.(flat.inputs), declared, ".input"),
      outputs: directives(params.(flat.outputs), declared, ".output"),
      limits: directives(rows, declared, ".limitsize"),
      types:
        for(
          {%IR.TypeDecl{name: name, type: type}, _origin} <- flat.types,
          into: %{},
          do: {name, type}
        )
    }
  end

  # The program's statements gathered as FlowLog's assembler gathers them:
  # top-level relations, each instance's, and every rule, fact and
  # directive with its references renamed to the flat program's names.
  defp flatten(statements) do
    indexed = Enum.with_index(statements)

    state = %{
      components:
        for({%IR.Component{} = component, index} <- indexed, into: %{}) do
          {component.name, {component, index}}
        end,
      top: [],
      # The top-level relations named with a dot: a module's private
      # relation is named with its module (`Herbrand.Link`), and is no
      # instance's.
      dotted:
        for(
          %IR.Relation{name: name} <- statements,
          String.contains?(name, "."),
          into: MapSet.new(),
          do: key(name)
        ),
      instantiated: [],
      refs: [],
      statements: [],
      bindings: [],
      type_decls:
        for({%IR.TypeDecl{} = decl, index} <- Enum.reverse(indexed), do: {decl, [index], []})
    }

    instances = top_instances(statements)

    Enum.reduce(indexed, state, fn
      {%IR.Relation{name: name, fields: fields, mode: mode, library: library} = declared, index},
      state ->
        relation = %{
          key: key(name),
          name: name,
          fields: fields,
          mode: mode,
          library: library,
          shared: declared.shared,
          prefer: declared.prefer,
          inline: declared.inline,
          demand: demand(declared.demand, ""),
          id: [index],
          via: []
        }

        %{state | top: [relation | state.top]}

      {%IR.Init{} = init, index}, state ->
        state
        |> instantiate("", instances, %{}, {init, [index]}, [], %{retype: & &1, open?: false})
        |> bind(init, [index], [], & &1)

      {%IR.TypeDecl{kind: :param, name: name}, index}, _state ->
        raise Error,
          kind: :type_parameter_outside,
          name: name,
          id: [index],
          message: "the type parameter `#{name}` is declared outside any component"

      {%IR.Component{}, _index}, state ->
        state

      {%IR.TypeDecl{}, _index}, state ->
        state

      {%IR.Include{unit: unit}, _index}, _state ->
        raise ArgumentError,
              "the program still includes #{inspect(unit)}; names resolve over a whole program"

      {statement, index}, state ->
        reference(state, statement, {[index], []}, & &1)
    end)
  end

  defp top_instances(statements),
    do: for(%IR.Init{name: name} <- statements, into: %{}, do: {key(name), name})

  # A rule, fact or directive, its relation references rewritten by
  # `resolve` to the names they have in the flat program. Each reference
  # is also kept under the statement's id, as spelled and as resolved.
  defp reference(state, statement, {id, via}, resolve) do
    state = %{state | statements: [{statement, id, via, resolve} | state.statements]}
    references(state, statement, id, resolve)
  rescue
    error in Error -> reraise %{error | id: error.id || id}, __STACKTRACE__
  end

  defp references(state, %IR.Rule{heads: heads, body: body}, id, resolve) do
    # An aggregate in a head's argument reads relations too.
    body =
      for {_how, relation} <- IR.body_references(body) ++ IR.head_references(heads),
          do: {relation, resolve.(relation)}

    heads = Enum.map(heads, &{&1.relation, resolve.(&1.relation)})
    refer(state, id, heads ++ body)
  end

  defp references(state, %{relation: relation}, id, resolve),
    do: refer(state, id, [{relation, resolve.(relation)}])

  # The rules FlowLog makes of one written rule, each as the relation it
  # derives and those it reads: one for each head and alternative, less
  # those a comparison of constants makes impossible. FlowLog drops such
  # a rule before it prunes, so an output all of whose rules are dropped
  # has nothing behind it and is dropped too, with whatever only those
  # rules read. A rule with nothing left to test is a fact of its
  # relation. `Herbrand.Check.Normal` makes FlowLog's rewrites.
  defp folded(%IR.Rule{} = rule) do
    # A linked program names no argument by its field: only a program
    # read before it is linked does, and only then is the rule rebuilt.
    if(named?(rule), do: unnamed(rule), else: rule)
    |> Normal.expand()
    |> Enum.reduce({[], []}, fn normal, {rules, facts} ->
      verdict =
        case Normal.substitute(normal) do
          {:ok, substituted} -> Normal.fold(substituted)
          # A rule the checker refuses: what it reads is what it names.
          {:error, _fault} -> :keep
        end

      case verdict do
        :drop ->
          {rules, facts}

        :fact ->
          {rules, [normal.relation | facts]}

        _keep_or_no_rows ->
          {[%{heads: [normal.relation], body: read(normal.body)} | rules], facts}
      end
    end)
  end

  # A rule with each atom's arguments as a list. The rewrites read which
  # variables an atom binds and what a comparison compares, and never
  # which column an argument stands in, so arguments named by field are
  # given in the order they are written.
  defp unnamed(%IR.Atom{args: args} = atom), do: %{atom | args: args |> IR.values() |> unnamed()}

  defp unnamed(%struct{} = node),
    do:
      struct(
        struct,
        node |> Map.from_struct() |> Map.new(fn {key, part} -> {key, unnamed(part)} end)
      )

  defp unnamed(list) when is_list(list), do: Enum.map(list, &unnamed/1)
  defp unnamed(leaf), do: leaf

  # Whether an atom of a rule, at any depth, names its arguments.
  defp named?(%IR.Rule{heads: heads, body: body}),
    do: Enum.any?(heads, &named_literal?/1) or Enum.any?(body, &named_literal?/1)

  defp named_literal?(%IR.Atom{args: {:named, _named}}), do: true
  defp named_literal?(%IR.Atom{args: args}), do: Enum.any?(args, &named_value?/1)
  defp named_literal?(%IR.Not{literal: literal}), do: named_literal?(literal)

  defp named_literal?(%IR.Or{alternatives: alternatives}),
    do: Enum.any?(alternatives, fn all -> Enum.any?(all, &named_literal?/1) end)

  defp named_literal?(%{left: left, right: right}),
    do: named_value?(left) or named_value?(right)

  defp named_value?(%IR.Aggregate{target: target, body: body}),
    do: (target != nil and named_value?(target)) or Enum.any?(body, &named_literal?/1)

  defp named_value?(value), do: value |> IR.parts() |> Enum.any?(&named_value?/1)

  # Every relation a rewritten body reads, an aggregate's included.
  defp read(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, relation, _args, _path} -> [relation]
      {:aggregate, _var, _op, _target, inner, _path} -> read(inner)
      {:compare, _op, _left, _right, _path} -> []
    end)
  end

  defp refer(state, id, references) do
    refs =
      Enum.reduce(references, state.refs, fn {spelled, resolved}, refs ->
        [{id, spelled, key(resolved)} | refs]
      end)

    %{state | refs: refs}
  end

  # One instance: the instances its component makes first, then its own
  # relations, then its rules, facts and directives. `given` reads a
  # type the instance gives a parameter in the scope the instance is
  # made in (`retype`), and says whether a parameter given nothing is
  # left open (a component read with no instance of it) or is a fault.
  defp instantiate(
         state,
         parent_prefix,
         enclosing_instances,
         enclosing_relations,
         made,
         making,
         given
       ) do
    {init, init_id} = made
    prefix = qualify(parent_prefix, init.name)
    members = members_of(state.components, init, init_id)
    body = Enum.map(members, &elem(&1, 0))
    {making, via} = making(making)

    if init.component in making do
      raise Error,
        kind: :circular_instantiation,
        name: init.component,
        id: init_id,
        message: "component `#{init.component}` instantiates itself (as `#{prefix}`)"
    end

    via = via ++ [init_id]

    scope = %{
      prefix: prefix,
      instance: init.name,
      relations: for(%IR.Relation{name: name} <- body, into: MapSet.new(), do: key(name)),
      types: for(%IR.TypeDecl{name: name} <- body, into: MapSet.new(), do: name),
      instances: for(%IR.Init{name: name} <- body, into: %{}, do: {key(name), name}),
      enclosing_instances: enclosing_instances,
      enclosing_relations: enclosing_relations,
      dotted: state.dotted
    }

    inner_instances =
      Enum.reduce(scope.instances, enclosing_instances, fn {key, name}, acc ->
        Map.put(acc, key, qualify(prefix, name))
      end)

    inner_relations =
      for %IR.Relation{name: name} <- body, reduce: enclosing_relations do
        acc -> Map.put(acc, key(name), qualify(prefix, name))
      end

    parameters = for {%IR.TypeDecl{kind: :param, name: name}, _id} <- members, do: name

    for {name, _type} <- init.types, name not in parameters do
      declared =
        if parameters == [],
          do: "",
          else: " (it has #{Enum.map_join(parameters, ", ", &"`#{&1}`")})"

      raise Error,
        kind: :type_parameter_unknown,
        name: name,
        id: init_id,
        message: "the component `#{init.component}` has no type parameter `#{name}`" <> declared
    end

    # An instance's types are declared ahead of those of the instances
    # it makes, which may be given them.
    state =
      for {%IR.TypeDecl{name: name, type: type} = decl, id} <- members, reduce: state do
        state ->
          scoped =
            case decl do
              # A parameter is, in an instance, an alias of the type the
              # instance gives it, read in the scope that makes the
              # instance, or of its own default, read in the component's.
              %IR.TypeDecl{kind: :param} ->
                %IR.TypeDecl{
                  name: qualify(prefix, name),
                  kind: :alias,
                  type: parameter(init, init_id, name, type, scope, given)
                }

              # A sealed type's makers are relations of the component's
              # scope, as its rules' are.
              _declared ->
                %{
                  decl
                  | name: qualify(prefix, name),
                    type: scoped_type(type, scope),
                    made_by: decl.made_by && Enum.map(decl.made_by, &scoped_relation(&1, scope))
                }
            end

          %{state | type_decls: [{scoped, id, via} | state.type_decls]}
      end

    state =
      for {%IR.Init{}, _id} = nested <- members, reduce: state do
        state ->
          making = {[init.component | making], via}
          inside = %{given | retype: &scoped_type(&1, scope)}
          instantiate(state, prefix, inner_instances, inner_relations, nested, making, inside)
      end

    state =
      for {%IR.Relation{name: name, fields: fields, mode: mode, library: library} = declared, id} <-
            members,
          reduce: state do
        state ->
          name = qualify(prefix, name)
          fields = Enum.map(fields, &%{&1 | type: scoped_column(&1.type, scope)})

          relation = %{
            key: key(name),
            name: name,
            fields: fields,
            mode: mode,
            library: library,
            # Only a top-level relation is shared between programs.
            shared: false,
            prefer: declared.prefer,
            inline: declared.inline,
            demand: demand(declared.demand, prefix),
            id: id,
            via: via
          }

          %{state | instantiated: [relation | state.instantiated]}
      end

    Enum.reduce(members, state, fn
      {%IR.Relation{}, _id}, state ->
        state

      {%IR.TypeDecl{}, _id}, state ->
        state

      {%IR.Init{} = nested, id}, state ->
        bind(state, nested, id, via, &scoped_relation(&1, scope))

      {%IR.Component{}, _id}, state ->
        state

      # A cast names a type of the component's scope, as a column does.
      {statement, id}, state ->
        statement = retype(statement, &scoped_type(&1, scope))
        reference(state, statement, {id, via}, &scoped_relation(&1, scope))
    end)
  end

  # The type an instance holds a parameter at.
  defp parameter(init, init_id, name, default, scope, given) do
    case List.keyfind(init.types, name, 0) do
      {^name, type} ->
        given.retype.(type)

      nil when default != nil ->
        scoped_type(default, scope)

      # A component read with no instance of it, for its names alone.
      nil when given.open? ->
        :symbol

      nil ->
        raise Error,
          kind: :type_parameter_missing,
          name: name,
          id: init_id,
          message:
            "the instance `#{init.name}` gives the component `#{init.component}` no type " <>
              "for its parameter `#{name}`"
    end
  end

  # A statement with the type of every cast in it rewritten by `fun`.
  defp retype(%IR.Rule{heads: heads, body: body} = rule, fun) do
    %{
      rule
      | heads: Enum.map(heads, &retype_atom(&1, fun)),
        body: Enum.map(body, &retype_literal(&1, fun))
    }
  end

  defp retype(%IR.Fact{args: args} = fact, fun), do: %{fact | args: retype_args(args, fun)}

  defp retype(%struct{} = directive, _fun) when struct in [IR.Input, IR.Output, IR.Limit],
    do: directive

  defp retype_atom(%IR.Atom{args: args} = atom, fun), do: %{atom | args: retype_args(args, fun)}

  defp retype_args({:named, named}, fun),
    do: {:named, for({field, value} <- named, do: {field, retype_expr(value, fun)})}

  defp retype_args(args, fun), do: Enum.map(args, &retype_expr(&1, fun))

  defp retype_literal(%IR.Atom{} = atom, fun), do: retype_atom(atom, fun)

  defp retype_literal(%IR.Not{literal: literal} = negation, fun),
    do: %{negation | literal: retype_literal(literal, fun)}

  defp retype_literal(%IR.Or{alternatives: alternatives} = disjunction, fun) do
    alternatives = Enum.map(alternatives, fn all -> Enum.map(all, &retype_literal(&1, fun)) end)
    %{disjunction | alternatives: alternatives}
  end

  defp retype_literal(%{left: left, right: right} = literal, fun),
    do: %{literal | left: retype_expr(left, fun), right: retype_expr(right, fun)}

  defp retype_expr(%IR.Cast{expr: inner, type: type} = cast, fun),
    do: %{cast | expr: retype_expr(inner, fun), type: fun.(type)}

  defp retype_expr(%IR.Aggregate{target: target, body: body} = aggregate, fun) do
    %{
      aggregate
      | target: target && retype_expr(target, fun),
        body: Enum.map(body, &retype_literal(&1, fun))
    }
  end

  defp retype_expr(expr, fun), do: IR.map_parts(expr, &retype_expr(&1, fun))

  # What an instance's bindings mean: a rule for each, among the
  # statements of the scope the instance is made in, at the instance.
  defp bind(state, %IR.Init{bindings: []}, _id, _via, _resolve), do: state

  defp bind(state, %IR.Init{} = init, id, via, resolve) do
    made =
      for {{member, relation}, at} <- Enum.with_index(init.bindings) do
        %{
          instance: init.name,
          component: init.component,
          member: member,
          relation: relation,
          # The names the two have in the flat program.
          bound: resolve.(init.name <> "." <> member),
          to: resolve.(relation),
          id: id ++ [{:bind, at}],
          via: via,
          # The instances a statement of the component is made through.
          inside: via ++ [id]
        }
      end

    state = %{state | bindings: Enum.reverse(made) ++ state.bindings}

    init
    |> binding_rules(members_of(state.components, init, id))
    |> Enum.reduce(state, fn {rule, at}, state ->
      reference(state, rule, {id ++ [{:bind, at}], via}, resolve)
    end)
  rescue
    error in Error -> reraise %{error | id: error.id || id}, __STACKTRACE__
  end

  # The rules an instance's bindings stand for, each with its binding's
  # place among them: `walk.edge(from, to) :- calls(from, to)` for
  # `edge: calls`, a variable for each column the component's `members`
  # declare for the relation, named as the column is. A binding of a
  # member the component does not declare stands for no rule
  # (`Herbrand.Check`, `:binding_unknown_member`).
  defp binding_rules(%IR.Init{name: instance, bindings: bindings}, members) do
    columns =
      for {%IR.Relation{name: name, fields: fields}, _id} <- members,
          into: %{},
          do: {key(name), Enum.map(fields, & &1.name)}

    for {{member, relation}, at} <- Enum.with_index(bindings),
        names = columns[key(member)] do
      vars = Enum.map(names, &%IR.Var{name: &1})

      rule = %IR.Rule{
        heads: [%IR.Atom{relation: instance <> "." <> member, args: vars}],
        body: [%IR.Atom{relation: relation, args: vars}]
      }

      {rule, at}
    end
  end

  defp members_of(components, init, init_id) do
    body(components, init.component, [])
  rescue
    error in Error -> reraise %{error | id: init_id}, __STACKTRACE__
  end

  # The components being made around an instance, and the instances
  # (their `Herbrand.IR.Init` ids, outermost first) it is made through.
  defp making([]), do: {[], []}
  defp making({components, via}), do: {components, via}

  # A component's statements, each with its id: its parent's, then its own.
  defp body(components, name, chain) do
    if name in chain do
      raise Error,
        kind: :circular_inheritance,
        name: name,
        message:
          "component `#{name}` inherits itself: #{Enum.join(Enum.reverse([name | chain]), " : ")}"
    end

    case components do
      %{^name => {%IR.Component{parent: nil, body: body}, index}} ->
        members(body, index)

      %{^name => {%IR.Component{parent: parent, body: body}, index}} ->
        body(components, parent, [name | chain]) ++ members(body, index)

      _ ->
        raise Error,
          kind: :unknown_component,
          name: name,
          message: "no component is named `#{name}`"
    end
  end

  defp members(body, index) do
    for {statement, member} <- Enum.with_index(body), do: {statement, [index, member]}
  end

  defp scoped_relation(name, scope) do
    case String.split(name, ".", parts: 2) do
      [head, rest] ->
        cond do
          spelled = scope.instances[key(head)] ->
            "#{scope.prefix}.#{spelled}.#{rest}"

          prefix = scope.enclosing_instances[key(head)] ->
            "#{prefix}.#{rest}"

          MapSet.member?(scope.dotted, key(name)) ->
            name

          true ->
            raise Error,
              kind: :unresolved_instance,
              name: name,
              message:
                "`#{name}` is read inside `#{scope.prefix}`, where no instance is named `#{head}`"
        end

      [bare] ->
        cond do
          MapSet.member?(scope.relations, key(bare)) -> qualify(scope.prefix, bare)
          qualified = scope.enclosing_relations[key(bare)] -> qualified
          true -> bare
        end
    end
  end

  defp scoped_column({lattice, type}, scope) when lattice in [:min, :max, :witness],
    do: {lattice, scoped_type(type, scope)}

  defp scoped_column(type, scope), do: scoped_type(type, scope)

  defp scoped_type({:tuple, fields}, scope),
    do: {:tuple, for({name, type} <- fields, do: {name, scoped_type(type, scope)})}

  defp scoped_type({:named, name}, scope) do
    case String.split(name, ".", parts: 2) do
      [head, rest] ->
        cond do
          spelled = scope.instances[key(head)] -> {:named, "#{scope.prefix}.#{spelled}.#{rest}"}
          prefix = scope.enclosing_instances[key(head)] -> {:named, "#{prefix}.#{rest}"}
          key(head) == key(scope.instance) -> {:named, "#{scope.prefix}.#{rest}"}
          true -> {:named, name}
        end

      [bare] ->
        if MapSet.member?(scope.types, bare),
          do: {:named, qualify(scope.prefix, bare)},
          else: {:named, bare}
    end
  end

  defp scoped_type({:union, constructors}, scope) do
    {:union,
     for {name, fields} <- constructors do
       {name, for({field, type} <- fields, do: {field, scoped_type(type, scope)})}
     end}
  end

  defp scoped_type({:list, element, max}, scope), do: {:list, scoped_type(element, scope), max}
  defp scoped_type(primitive, _scope) when is_atom(primitive), do: primitive

  # A demand relation is one of the scope that declares the relation.
  defp demand(nil, _prefix), do: nil

  defp demand({relation, columns}, prefix),
    do: %{relation: qualify(prefix, relation), spelled: relation, columns: columns}

  defp qualify("", name), do: name
  defp qualify(prefix, name), do: prefix <> "." <> name

  defp declared(relations) do
    Enum.reduce(relations, %{}, fn relation, declared ->
      if Map.has_key?(declared, relation.key) do
        raise Error,
          kind: :duplicate_relation,
          name: relation.name,
          message: "relation `#{relation.name}` is declared twice"
      end

      Map.put(declared, relation.key, relation)
    end)
  end

  defp bound_rule(%{heads: heads, body: body}, declared),
    do: %{
      heads: Enum.map(heads, &bound(&1, declared)),
      body: Enum.map(body, &bound(&1, declared))
    }

  defp bound(name, declared) do
    key = key(name)

    if not Map.has_key?(declared, key) do
      raise Error,
        kind: :undeclared_relation,
        name: name,
        message: "relation `#{name}` is used and never declared"
    end

    key
  end

  defp directives(entries, declared, directive) do
    Enum.reduce(entries, %{}, fn {name, value}, acc ->
      key = bound(name, declared)

      if Map.has_key?(acc, key) do
        raise Error,
          kind: :duplicate_directive,
          name: name,
          message: "relation `#{name}` has two `#{directive}` directives"
      end

      Map.put(acc, key, value)
    end)
  end
end
