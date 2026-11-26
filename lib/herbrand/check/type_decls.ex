defmodule Herbrand.Check.TypeDecls do
  @moduledoc false

  # The program's type declarations, checked: each name declared once and
  # resolved, a union's constructors and a list's element, what a closed
  # or sealed type holds, and the bounds a type gives its values. With
  # them, a column's type resolved for whoever checks a relation.

  import Herbrand.Check.Report, only: [diagnostic: 4]

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Values.Schema

  # ---------------------------------------------------------------------------
  # Types
  # ---------------------------------------------------------------------------

  @typedoc "The types a program declares, by what is asked of them: resolved, and by name."
  @type registry :: map()

  # FlowLog registers types in order, the top level's and then each
  # instance's, and a type names only what is registered before it.
  # Union and list types are not FlowLog's: each is known by name before
  # anything is resolved, since one may hold itself and a record may
  # hold one declared after it, and their fields are resolved last.
  @doc false
  @spec types([{IR.TypeDecl.t(), map()}], Herbrand.Check.Report.ctx()) ::
          {registry(), [Herbrand.Diagnostic.t()]}
  def types(decls, ctx) do
    init = %{
      names: %{},
      tuples: %{},
      parents: %{},
      members: %{},
      sealed: %{},
      constructors: %{},
      lists: %{},
      own: %{}
    }

    {types, early} = Enum.reduce(decls, {init, []}, &declare_value(&1, &2, ctx))

    {types, faults} =
      Enum.reduce(decls, {types, early}, fn {%IR.TypeDecl{name: name} = decl, origin},
                                            {types, faults} ->
        key = Herbrand.Name.key(name)

        cond do
          # A union or list type of a component was reported, and one of
          # the top level is registered already.
          Schema.declares?(decl) and (origin.via != [] or types.own[key] == origin.id) ->
            {types, faults}

          is_map_key(types.names, key) ->
            fault = %{
              code: :duplicate_type,
              message: "type `#{name}` is declared twice",
              at: {[], name}
            }

            {types, [diagnostic(:error, fault, origin, ctx) | faults]}

          true ->
            case register(decl, key, types) do
              {:ok, types} ->
                {types, faults}

              {:error, unknown} ->
                fault = unknown_type(unknown, name, types)
                {types, [diagnostic(:error, fault, origin, ctx) | faults]}
            end
        end
      end)

    {types, faults} = Enum.reduce(decls, {types, faults}, &fields(&1, &2, ctx))
    {types, Enum.reverse(faults)}
  end

  defp declare_value({%IR.TypeDecl{name: name, type: type} = decl, origin}, {types, faults}, ctx) do
    key = Herbrand.Name.key(name)

    cond do
      not Schema.declares?(decl) ->
        {types, faults}

      origin.via != [] ->
        local = name |> String.split(".") |> List.last()

        fault = %{
          code: :value_type_in_component,
          message: "the #{value_kind(type)} type `#{local}` is declared in a component",
          at: {[], local},
          notes: [
            "a union or a list type is one type of the whole program, declared at the top " <>
              "level: an instance's relations may hold its values"
          ]
        }

        {types, [diagnostic(:error, fault, origin, ctx) | faults]}

      is_map_key(types.names, key) ->
        {types, faults}

      true ->
        data = {elem(type, 0), name}
        entry = %{name: name, tid: {:type, name}, data: data}

        {%{
           types
           | names: Map.put(types.names, key, entry),
             own: Map.put(types.own, key, origin.id)
         }, faults}
    end
  end

  defp value_kind({:union, _constructors}), do: "union"
  defp value_kind({:list, _element, _max}), do: "list"

  # The fields of a union's constructors and a list's element, once
  # every type has its name.
  defp fields({%IR.TypeDecl{name: name, type: type} = decl, origin}, {types, faults}, ctx) do
    key = Herbrand.Name.key(name)

    if Schema.declares?(decl) and types.own[key] == origin.id do
      {types, found} = value_fields(name, type, types)
      {types, Enum.reverse(Enum.map(found, &diagnostic(:error, &1, origin, ctx)), faults)}
    else
      {types, faults}
    end
  end

  defp value_fields(name, {:list, element, _max}, types) do
    case resolve(element, types) do
      {:ok, resolved} ->
        {%{types | lists: Map.put(types.lists, {:list, name}, resolved)}, []}

      {:error, unknown} ->
        {types, [field_type(unknown, "an element of `#{name}`", name, types)]}
    end
  end

  defp value_fields(name, {:union, []}, types) do
    fault = %{
      code: :union_without_constructor,
      message: "the union type `#{name}` has no constructor",
      at: {[], name},
      notes: ["a value of a union type is one of its constructors"]
    }

    {types, [fault]}
  end

  defp value_fields(name, {:union, constructors}, types) do
    Enum.reduce(constructors, {types, []}, fn {constructor, fields}, {types, faults} ->
      key = Herbrand.Name.key(constructor)
      names = Enum.map(fields, &elem(&1, 0))

      twice =
        for field <- Enum.uniq(names -- Enum.uniq(names)) do
          %{
            code: :field_twice,
            message:
              "the constructor `#{constructor}` of `#{name}` names the field `#{field}` twice",
            at: {[], field}
          }
        end

      {resolved, unknown} =
        Enum.reduce(fields, {[], []}, fn {field, type}, {resolved, unknown} ->
          case resolve(type, types) do
            {:ok, found} ->
              {[Map.put(found, :name, field) | resolved], unknown}

            {:error, missing} ->
              what = "the field `#{field}` of `#{constructor}`"
              fill = %{name: field, data: :symbol, tid: :symbol}
              {[fill | resolved], [field_type(missing, what, name, types) | unknown]}
          end
        end)

      declared = Map.get(types.constructors, key, [])

      # Two unions may each declare a constructor of one name: a term
      # is of the union its place asks for (`Herbrand.Values.Resolve`).
      if Enum.any?(declared, &(&1.type == {:union, name})) do
        fault = %{
          code: :constructor_twice,
          message: "the constructor `#{constructor}` is declared twice",
          at: {[], constructor},
          notes: ["`#{name}` declares it twice"]
        }

        {types, faults ++ [fault | twice] ++ Enum.reverse(unknown)}
      else
        entry = %{
          name: constructor,
          type: {:union, name},
          tid: {:type, name},
          fields: Enum.reverse(resolved)
        }

        {%{types | constructors: Map.put(types.constructors, key, declared ++ [entry])},
         faults ++ twice ++ Enum.reverse(unknown)}
      end
    end)
  end

  @doc false
  @spec field_type(term(), String.t(), String.t(), registry()) :: Herbrand.Check.Report.fault()
  def field_type({:inline, _what} = inline, _held, declaring, types),
    do: unknown_type(inline, declaring, types)

  def field_type(unknown, held, _declaring, types) when is_binary(unknown) do
    %{
      code: :unknown_type,
      message: "no type is named `#{unknown}`",
      at: {[], unknown},
      label: "the type of #{held}",
      help: Types.nearest(unknown, type_names(types))
    }
  end

  defp unknown_type({:inline, what}, declaring, _types) do
    %{
      code: :type_in_place,
      message: "#{what} type is written in place in `#{declaring}`",
      at: {[], declaring},
      notes: [
        "a union or a list type is declared at the top level and known by its name: " <>
          "declare it, and name it here"
      ]
    }
  end

  defp unknown_type({:closed, why}, declaring, _types) do
    %{
      code: :closed_declaration,
      message: "the closed type `#{declaring}` #{why}",
      at: {[], declaring},
      notes: [
        ~s|a closed type is `type name :: one_of("a", "b")`: a subtype of `symbol` and the | <>
          "strings a program may write where it is held"
      ]
    }
  end

  defp unknown_type({:subtype, parent}, declaring, _types) do
    %{
      code: :subtype_of_value,
      message: "`#{declaring}` is declared a subtype of `#{parent}`, a union or list type",
      at: {[], declaring},
      notes: ["a union or list type has no subtypes; an alias (`type a :: b`) is the same type"]
    }
  end

  defp unknown_type(unknown, declaring, types) do
    if Herbrand.Name.key(unknown) == Herbrand.Name.key(declaring) do
      %{
        code: :recursive_type,
        message: "the type `#{declaring}` is declared in terms of itself",
        at: {[], unknown},
        notes: ["a record and a subtype cannot hold themselves: a union and a list can"]
      }
    else
      %{
        code: :unknown_type,
        message: "no type is named `#{unknown}`",
        at: {[], unknown},
        help: Types.nearest(unknown, type_names(types)),
        notes: ["a type names only types declared before it"]
      }
    end
  end

  defp type_names(types),
    do: for({_key, %{name: name}} <- types.names, do: name) ++ ["symbol", "number", "int64"]

  defp register(%IR.TypeDecl{name: name, kind: :alias, type: {:tuple, fields}}, key, types) do
    with {:ok, resolved} <- resolve_all(Enum.map(fields, &elem(&1, 1)), types) do
      tid = {:type, name}
      entry = %{name: name, tid: tid, data: {:tuple, Enum.map(resolved, & &1.data)}}

      {:ok,
       %{
         types
         | names: Map.put(types.names, key, entry),
           tuples: Map.put(types.tuples, tid, Enum.map(resolved, & &1.tid))
       }}
    end
  end

  defp register(%IR.TypeDecl{name: name, kind: :alias, type: type}, key, types) do
    with {:ok, resolved} <- resolve(type, types) do
      {:ok, %{types | names: Map.put(types.names, key, Map.put(resolved, :name, name))}}
    end
  end

  defp register(%IR.TypeDecl{name: name, kind: :subtype, type: type} = decl, key, types) do
    with {:ok, parent} <- resolve(type, types),
         :ok <- no_value(parent),
         :ok <- closed(decl, parent) do
      tid = {:type, name}

      members =
        if decl.members,
          do: Map.put(types.members, tid, decl.members),
          else: types.members

      # A sealed type's makers, each by its relation's key.
      sealed =
        if decl.made_by,
          do: Map.put(types.sealed, tid, Enum.map(decl.made_by, &Herbrand.Name.key/1)),
          else: types.sealed

      {:ok,
       %{
         types
         | names: Map.put(types.names, key, %{name: name, tid: tid, data: parent.data}),
           parents: Map.put(types.parents, tid, parent.tid),
           members: members,
           sealed: sealed
       }}
    end
  end

  # A closed type lists strings, at least one and each once, and is a
  # subtype of `symbol` itself: its members are what it adds.
  defp closed(%IR.TypeDecl{members: nil}, _parent), do: :ok

  defp closed(%IR.TypeDecl{members: members}, parent) do
    cond do
      parent.tid != :symbol ->
        {:error,
         {:closed,
          "is a subtype of `#{Types.name(parent.tid)}`, and only a subtype of `symbol` lists its members"}}

      not is_list(members) or members == [] or not Enum.all?(members, &is_binary/1) ->
        {:error, {:closed, "lists no members, or one that is not a string"}}

      members != Enum.uniq(members) ->
        [twice | _] = members -- Enum.uniq(members)
        {:error, {:closed, "lists `#{inspect(twice)}` twice"}}

      true ->
        :ok
    end
  end

  defp no_value(%{data: {kind, name}}) when kind in [:union, :list],
    do: {:error, {:subtype, name}}

  defp no_value(_parent), do: :ok

  defp resolve_all(types, registry) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case resolve(type, registry) do
        {:ok, resolved} -> {:cont, {:ok, [resolved | acc]}}
        {:error, _unknown} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, resolved} -> {:ok, Enum.reverse(resolved)}
      error -> error
    end
  end

  # A type as a declaration names it, by structure and by name.
  @doc false
  @spec resolve(IR.type(), registry()) :: {:ok, map()} | {:error, term()}
  def resolve({lattice, type}, registry) when lattice in [:min, :max, :witness],
    do: resolve(type, registry)

  def resolve({:named, name}, registry) do
    with :error <- Map.fetch(registry.names, Herbrand.Name.key(name)), do: {:error, name}
  end

  def resolve({:tuple, fields}, registry) do
    with {:ok, resolved} <- resolve_all(Enum.map(fields, &elem(&1, 1)), registry) do
      {:ok,
       %{
         data: {:tuple, Enum.map(resolved, & &1.data)},
         tid: {:inline, Enum.map(resolved, & &1.tid)}
       }}
    end
  end

  def resolve({:union, _constructors}, _registry), do: {:error, {:inline, "a union"}}
  def resolve({:list, _element, _max}, _registry), do: {:error, {:inline, "a list"}}

  def resolve(primitive, _registry) when is_atom(primitive),
    do: {:ok, %{data: primitive, tid: primitive}}

  # A bound that bounds nothing a solve could build: a list's length
  # held to no element or to more than an id's low byte counts
  # (`Herbrand.Values`), no value of a type allowed, and a limit on a
  # type that has no values of its own to count.
  @doc false
  @spec bounds([{IR.TypeDecl.t(), map()}], Herbrand.Check.Report.ctx()) :: [
          Herbrand.Diagnostic.t()
        ]
  def bounds(decls, ctx) do
    for {%IR.TypeDecl{name: name, type: type, bound: limit} = decl, origin} <- decls,
        fault <- bound_faults(name, type, limit, Schema.declares?(decl)) do
      diagnostic(:error, fault, origin, ctx)
    end
  end

  defp bound_faults(name, type, limit, declares?) do
    max =
      case type do
        {:list, _element, max} when is_integer(max) and max not in 1..254 ->
          [
            %{
              code: :list_max,
              message: "the list type `#{name}` bounds its length at #{max}",
              at: {[], name},
              notes: [
                "`max:` is from 1 to 254: an engine that holds a list as an id keeps the " <>
                  "list's length in a byte of it"
              ],
              help:
                "bound it at 254 or fewer, or limit how many lists a solve builds " <>
                  "(`type #{name} :: list(...), bound: n`)"
            }
          ]

        _other ->
          []
      end

    limit =
      cond do
        limit == nil ->
          []

        not declares? ->
          [
            %{
              code: :bound_type,
              message: "`#{name}` bounds its values, and is neither a union nor a list type",
              at: {[], name},
              notes: [
                "`bound:` counts the values a solve builds of a union or a list type, where " <>
                  "it is declared; any other type's values are not built"
              ],
              help: "limit a relation's rows with `limit relation, n`"
            }
          ]

        limit < 1 ->
          [
            %{
              code: :bound_value,
              message: "the type `#{name}` bounds its values at #{limit}",
              at: {[], name},
              notes: ["a type with a bound has at least one value in a solve"],
              help: "give `bound:` a number of values from 1"
            }
          ]

        true ->
          []
      end

    max ++ limit
  end

  # A relation or a type named as lowering names a constructor's
  # relations and what it makes beside them.
  @doc false
  @spec reserved(map(), registry(), Herbrand.Check.Report.ctx()) :: [Herbrand.Diagnostic.t()]
  def reserved(flat, %{own: own, names: names}, ctx) do
    ranged? =
      Enum.any?(flat.rules, fn {rule, _origin} ->
        Pass.Range.used?(%IR.Program{statements: [rule]})
      end)

    if map_size(own) == 0 and not ranged?, do: [], else: reserved(flat, own, names, ctx)
  end

  defp reserved(flat, own, names, ctx) do
    prefixes =
      [{"herbrand__", nil}] ++
        for {key, _id} <- Enum.sort(own), do: {key <> "__", names[key].name}

    declared =
      for(
        relation <- flat.relations,
        do: {"relation", relation.name, %{id: relation.id, via: relation.via}}
      ) ++ for({%IR.TypeDecl{name: name}, origin} <- flat.types, do: {"type", name, origin})

    constructors(flat, ctx) ++
      lowered_alike(flat, own, names, ctx) ++
      for {what, name, origin} <- declared,
          {_prefix, type} <-
            Enum.filter(prefixes, &String.starts_with?(Herbrand.Name.key(name), elem(&1, 0)))
            |> Enum.take(1) do
        fault = %{
          code: :reserved_name,
          message:
            "#{what} `#{name}` has a name that lowering " <>
              cond do
                type -> "the type `#{type}` makes"
                map_size(own) == 0 -> "a range makes"
                true -> "union values and lists makes"
              end,
          at: {[], name},
          notes: [
            if map_size(own) == 0 do
              "a range is lowered to relations named `herbrand__...`, for an engine whose " <>
                "functions give one value each"
            else
              "an engine that holds a value as an id holds each constructor as relations named " <>
                "`type__constructor...`, and what it makes beside them is named `herbrand__...`"
            end
          ],
          help: "name `#{name}` otherwise"
        }

        diagnostic(:error, fault, origin, ctx)
      end
  end

  # A constructor named as lowering names what it makes beside a
  # constructor's relation: `type__ids` counts a type's values, and what
  # follows two underscores after a constructor's name says which of its
  # relations one is (`type__constructor__given`).
  defp constructors(flat, ctx) do
    for {%IR.TypeDecl{name: type, type: {:union, constructors}}, origin} <- flat.types,
        {name, _fields} <- constructors,
        Herbrand.Name.key(name) == "ids" or String.contains?(name, "__") do
      fault = %{
        code: :reserved_name,
        message:
          "constructor `#{name}` of `#{type}` has a name that lowering the type `#{type}` makes",
        at: {[], name},
        notes: [
          "an engine that holds a value as an id holds each constructor as relations named " <>
            "`type__constructor...`, and counts a type's values in `type__ids`"
        ],
        help: "name `#{name}` otherwise, with no two underscores together"
      }

      diagnostic(:error, fault, origin, ctx)
    end
  end

  # A relation that lowering makes relations for (one with a preference
  # or a witness column) under the name of a union or list type: both
  # are lowered to relations named `name__...`.
  defp lowered_alike(flat, own, names, ctx) do
    for relation <- flat.relations,
        is_map_key(own, Herbrand.Name.key(relation.name)),
        relation.prefer != nil or
          Enum.any?(relation.fields, &match?(%IR.Field{type: {:witness, _type}}, &1)) do
      type = names[Herbrand.Name.key(relation.name)].name

      fault = %{
        code: :reserved_name,
        message:
          "relation `#{relation.name}` has the name of the type `#{type}`, and lowering " <>
            "names what it makes for each `#{Herbrand.Name.key(relation.name)}__...`",
        at: {[], relation.name},
        notes: [
          "a relation with a preference or a witness column is lowered to relations named " <>
            "for it, and so are a union's constructors and a list's cells"
        ],
        help: "name `#{relation.name}` otherwise"
      }

      diagnostic(:error, fault, %{id: relation.id, via: relation.via}, ctx)
    end
  end
end
