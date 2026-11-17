defmodule Herbrand.Test.Demanded do
  @moduledoc """
  A generated program with one of its relations demanded
  (`relation r(...), demand: asked(key)`), for properties that hold a
  demanded program to the program without the demand: the second is
  what the first means, restricted to the keys asked for.

  The program is one of `Herbrand.Test.Generate.program/0`, so the
  demanded relation is one of whatever shape that generator makes:
  recursive or not, with a lattice column or without, read by negations
  and counts after it, limited or not. The demand relation is a new
  input, `asked__`, of one column.
  """

  alias Herbrand.IR
  alias Herbrand.Reference
  alias Herbrand.Test.Generate

  @asked "asked__"

  @type demanded :: %{
          written: IR.Program.t(),
          program: IR.Program.t(),
          inputs: Reference.rows(),
          relation: String.t(),
          key: non_neg_integer(),
          recursive?: boolean(),
          lattice?: boolean()
        }

  @doc "The name of the demand relation, an input of the demanded program."
  @spec asked() :: String.t()
  def asked, do: @asked

  @doc """
  A generator of programs with a relation demanded, or `:none` where the
  generated program has no relation to demand.
  """
  @spec program() :: StreamData.t(demanded() | :none)
  def program do
    StreamData.map({Generate.program(), StreamData.integer(0..255)}, fn {made, pick} ->
      demand(made.program, made.inputs, pick)
    end)
  end

  @doc """
  `program` with the relation `pick` chooses demanded by one of its
  columns: a derived relation of the top level, by a column that holds
  no lattice.
  """
  @spec demand(IR.Program.t(), Reference.rows(), non_neg_integer()) :: demanded() | :none
  def demand(%IR.Program{statements: statements} = program, inputs, pick) do
    inputs_named = for %IR.Input{relation: name} <- statements, do: name
    rules = for %IR.Rule{} = rule <- statements, do: rule
    derived = for %IR.Rule{heads: heads} <- rules, %IR.Atom{relation: name} <- heads, do: name

    sites =
      for %IR.Relation{name: name, fields: fields, inline: false, demand: nil} <- statements,
          name in derived and name not in inputs_named,
          {%IR.Field{type: type}, index} <- Enum.with_index(fields),
          not match?({lattice, _} when lattice in [:min, :max, :witness], type),
          do: {name, index}

    case sites do
      [] ->
        :none

      sites ->
        {name, index} = Enum.at(sites, rem(pick, length(sites)))
        relation = Enum.find(statements, &match?(%IR.Relation{name: ^name}, &1))
        %IR.Field{name: column, type: type} = Enum.at(relation.fields, index)

        demanded =
          Enum.flat_map(statements, fn
            %IR.Relation{name: ^name} = relation ->
              [
                %IR.Relation{
                  name: @asked,
                  fields: [%IR.Field{name: "k", type: type}],
                  mode: :mutable
                },
                %IR.Input{relation: @asked},
                %{relation | demand: {@asked, [column]}}
              ]

            statement ->
              [statement]
          end)

        %{
          written: program,
          program: %{program | statements: demanded},
          inputs: inputs,
          relation: name,
          key: index,
          recursive?: reaches?(name, name, rules),
          lattice?:
            Enum.any?(
              relation.fields,
              &match?(%IR.Field{type: {l, _}} when l in [:min, :max], &1)
            )
        }
    end
  end

  # Whether a rule of `from` reads `to`, itself or through other rules.
  defp reaches?(from, to, rules) do
    reads =
      Enum.reduce(rules, %{}, fn %IR.Rule{heads: heads, body: body}, reads ->
        read = for {_how, name} <- IR.body_references(body) ++ IR.head_references(heads), do: name

        Enum.reduce(heads, reads, fn %IR.Atom{relation: head}, reads ->
          Map.update(reads, head, read, &(read ++ &1))
        end)
      end)

    closure([from], reads, MapSet.new()) |> MapSet.member?(to)
  end

  defp closure([], _reads, seen), do: seen

  defp closure([name | rest], reads, seen) do
    next = for read <- Map.get(reads, name, []), not MapSet.member?(seen, read), do: read
    closure(next ++ rest, reads, Enum.reduce(next, seen, &MapSet.put(&2, &1)))
  end

  @doc "`rows` of the demanded relation whose key is one of `asked`."
  @spec restricted([Reference.row()], non_neg_integer(), [term()]) :: [Reference.row()]
  def restricted(rows, key, asked) do
    asked = MapSet.new(asked)
    Enum.filter(rows, &MapSet.member?(asked, Enum.at(&1, key)))
  end
end
