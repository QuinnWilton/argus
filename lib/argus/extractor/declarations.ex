defmodule Argus.Extractor.Declarations do
  @moduledoc """
  What an extractor outside argus declares
  (`c:Argus.Extractor.declarations/0`), read off the rule module that
  reads its relations.

  An extractor's relation is otherwise declared twice: to the rules, as
  an input relation of a rule module, and to argus, which must know
  which column is a function, an instruction or a union's value to
  write and read it. The rule module says all of that already, so the
  extractor answers what the module declares, and the two cannot differ:

      defmodule MyApp.Rules.Facts do
        use Herbrand.Rules
        include Argus.Rules.Types

        type callee :: known(func: func_id) | unknown()
        relation calls_to(site: instr_id, callee: callee), mode: :mutable
        input calls_to
      end

      defmodule MyApp.Extractor do
        @behaviour Argus.Extractor

        @impl true
        def relations, do: [:calls_to]

        @impl true
        def declarations, do: Argus.Extractor.Declarations.from_rules(MyApp.Rules.Facts, relations())

        @impl true
        def extract(module_data), do: %{calls_to: ...}
      end

  The rule module may be the program's entry or any module that links
  to the declarations (one that holds them and nothing else is the
  cheapest to link). The extractor calls it when it is asked, so neither
  module depends on the other when it is compiled.
  """

  alias Herbrand.IR

  # The nominal types of argus's rules that are kinds of a fact's column
  # (`t:Argus.Schema.field_type/0`), and `func_id`, whose column holds
  # a function.
  @kinds ~w[instr_id func_id label module_name]

  @doc """
  The declarations of `relations` as the program linked from the rule
  module `rules` declares them, with every union type their columns
  hold that argus's schema does not declare itself.

  A column's kind is its type in the rules: `instr_id`, `func_id`,
  `label` and `module_name` are themselves, a union is `{:value,
  type}`, and any other name for text or a number (a nominal or a closed
  type of the package's own) is `:symbol` or `:number`, which is what a
  fact file holds of it.

  Raises `ArgumentError` for a relation the program does not declare as
  an input, and for a column of a type no fact file holds (a list, a
  record, a boolean, a float). A module that does not link raises
  `Herbrand.Link.Error`, as it does where it is compiled.
  """
  @spec from_rules(module(), [atom()]) :: %{
          types: [Argus.Values.type()],
          relations: [%{name: atom(), fields: [{atom(), Argus.Schema.field_type()}]}]
        }
  def from_rules(rules, relations) when is_atom(rules) and is_list(relations) do
    %IR.Program{statements: statements} = Herbrand.Link.link!(rules)
    types = for %IR.TypeDecl{name: name} = decl <- statements, into: %{}, do: {name, decl}
    inputs = for %IR.Input{relation: name} <- statements, into: %{}, do: {name, true}

    declared =
      for %IR.Relation{name: name} = relation <- statements,
          is_map_key(inputs, name),
          into: %{},
          do: {name, relation}

    relations =
      for relation <- relations do
        name = Atom.to_string(relation)

        case declared do
          %{^name => %IR.Relation{fields: fields}} ->
            %{
              name: relation,
              fields:
                for %IR.Field{name: field, type: type} <- fields do
                  {String.to_atom(field), kind(type, types, "#{name}.#{field}")}
                end
            }

          _undeclared ->
            raise ArgumentError,
                  "#{inspect(rules)} declares no input relation `#{name}`: an extractor's " <>
                    "relation is declared there (`relation #{name}(...), mode: :mutable` and " <>
                    "`input #{name}`)"
        end
      end

    shipped = MapSet.new(Argus.Schema.types(), & &1.name)
    held = for %{fields: fields} <- relations, {_field, {:value, type}} <- fields, do: type

    %{
      types:
        held
        |> reached(types, [])
        |> Enum.reject(&MapSet.member?(shipped, &1.name)),
      relations: relations
    }
  end

  # Each union the columns hold and each one a field of those holds, once,
  # in the order they are first met.
  defp reached([], _types, seen), do: Enum.reverse(seen)

  defp reached([name | rest], types, seen) do
    if Enum.any?(seen, &(&1.name == name)) do
      reached(rest, types, seen)
    else
      %IR.TypeDecl{type: {:union, constructors}} = decl = Map.fetch!(types, Atom.to_string(name))

      type = %{
        name: name,
        constructors:
          for {constructor, fields} <- constructors do
            %{
              name: String.to_atom(constructor),
              fields:
                for {field, type} <- fields do
                  {String.to_atom(field), kind(type, types, "#{name}'s #{constructor}.#{field}")}
                end
            }
          end
      }

      type = if decl.limit, do: Map.put(type, :limit, decl.limit), else: type

      inner =
        for %{fields: fields} <- type.constructors, {_field, {:value, held}} <- fields, do: held

      reached(inner ++ rest, types, [type | seen])
    end
  end

  defp kind(:symbol, _types, _place), do: :symbol
  defp kind(:int32, _types, _place), do: :number
  defp kind(:int64, _types, _place), do: :int64
  defp kind({:named, name}, _types, _place) when name in @kinds, do: String.to_atom(name)

  defp kind({:named, name}, types, place) do
    case types do
      %{^name => %IR.TypeDecl{type: {:union, _constructors}}} -> {:value, String.to_atom(name)}
      %{^name => %IR.TypeDecl{type: type}} -> kind(type, types, place)
      _undeclared -> no_kind!({:named, name}, place)
    end
  end

  defp kind(type, _types, place), do: no_kind!(type, place)

  defp no_kind!(type, place) do
    spelled =
      case type do
        {:named, name} -> name
        other -> inspect(other)
      end

    raise ArgumentError,
          "`#{place}` is of the type `#{spelled}`, which no fact file holds: a column an " <>
            "extractor writes is text, a number, an instruction, a function, a label, a " <>
            "module's name or a union's value"
  end
end
