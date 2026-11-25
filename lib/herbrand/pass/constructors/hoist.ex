defmodule Herbrand.Pass.Constructors.Hoist do
  @moduledoc false

  # Values built once for each row of the atom that binds them, ahead of
  # the rule that holds them.

  import Herbrand.Name, only: [key: 1]
  import Herbrand.Pass.Constructors.Made, only: [variable: 1]

  alias Herbrand.IR
  alias Herbrand.Pass.Constructors.Context
  alias Herbrand.Pass.Constructors.Levels
  alias Herbrand.Pass.Constructors.Lowering
  alias Herbrand.Pass.Constructors.Term
  alias Herbrand.Values.Schema

  # A rule that builds a value derives the constructor's row beside its
  # own, once for every derivation. In a recursion that puts the
  # constructor's relation inside the recursion too: every rule there
  # that takes such a value apart joins a relation that is still
  # growing, round after round. Where one positive atom of the body,
  # outside that recursion, binds every variable of the term, the value
  # is the same for every derivation that shares that atom's row, so it
  # is built once for each row of the atom, by a rule of its own at the
  # atom's level, and the rule that holds it only computes the id:
  #
  #     rule reaches(f, {:result, c}, x) do      source__result(id, call) :-
  #       call_result(c, f, g)                     call_result(call, _, _),
  #       returns(g, x)                            id = as(hash("source.result", call) ..., source).
  #     end
  #                                              reaches(f, result, x) :-
  #                                                call_result(c, f, g),
  #                                                returns(g, x),
  #                                                result = as(hash("source.result", c) ..., source).
  #
  # Of several atoms that bind the term's variables the one at the
  # lowest level builds it. Two rules that build one constructor's
  # values from one atom's rows are served by one rule. Two kinds of
  # atom bind nothing for this, and a term only they bind is built
  # where its rule derives:
  #
  #   * an atom of the recursion the rule's head is in. Its rows are as
  #     many as the recursion derives, each would be hashed again to
  #     build the same few values, and the constructor's relation would
  #     be no further outside the recursion than the rule's own head
  #     puts it;
  #   * an atom of a lattice relation, or of one with a preference. Its
  #     rows are final only after its recursion, and a value built from
  #     them at its level would be read by rounds that see rows which
  #     are not (`Herbrand.Pass.Constructors.Levels`, "complete").
  #
  # That builds the value for rows of the atom the rest of the body may
  # not hold. A constructor's relation is a function of its id, read
  # only by an id some relation's row holds, so a row no relation's
  # value stands for changes no answer (`docs/herbrand/semantics.md`,
  # "Identity"). Such a row is counted where values are counted, so a
  # type with a `bound:` and a list are built where the rule derives,
  # as before; and it may share an id with another value, which the
  # solve says as it says any collision.
  #
  # It is done only for a constructor some recursion takes apart: one
  # whose relation a rule with its head in a recursion reads
  # (`Herbrand.Pass.Constructors.Plan`). For any other constructor
  # nothing joins the relation
  # while it grows, so a value built ahead buys nothing, and it costs a
  # row for every row of the binding atom where the rules derive few
  # (a site built from every call of a program, for the handful a
  # finding points at): such a value is built where its rule derives,
  # the constructor's row beside the rule's own. A test of a value's
  # constructor alone (`{:result, _}`) reads the id and no relation,
  # and takes nothing apart.
  #
  # The heads that build a value, split: the rules that build one ahead
  # of the rule, each with its level, and the heads the rule keeps.
  @doc false
  @spec split([IR.Atom.t()], [IR.literal()], Lowering.t()) ::
          {[Lowering.entry()], [IR.Atom.t()]}
  def split(heads, body, %Lowering{} = state) do
    {hoisted, kept} =
      Enum.reduce(heads, {[], []}, fn head, {hoisted, kept} ->
        case hoisted(head, body, state) do
          nil -> {hoisted, [head | kept]}
          ahead -> {[ahead | hoisted], kept}
        end
      end)

    {Enum.reverse(hoisted), Enum.reverse(kept)}
  end

  defp hoisted(
         %IR.Atom{relation: {:build, constructor}, args: [id | columns]} = head,
         body,
         state
       ) do
    names = for %IR.Var{name: name} <- columns, uniq: true, do: name

    plain? =
      is_struct(id, IR.Var) and names != [] and constructor.name != Schema.cell() and
        not Context.limited?(state.ctx, constructor) and
        Enum.all?(columns, &(is_struct(&1, IR.Var) or Term.constant?(&1)))

    computed =
      Enum.find(body, &match?(%IR.Compare{op: :eq, left: ^id, right: %IR.Cast{}}, &1))

    binding =
      for %IR.Atom{relation: relation, args: args} = atom when is_binary(relation) <- body,
          not Levels.settles?(state.ctx.relations[key(relation)]),
          not inside?(relation, state),
          bound = for(%IR.Var{name: name} <- args, do: name),
          names -- bound == [],
          Enum.all?(
            args,
            &(is_struct(&1, IR.Var) or is_struct(&1, IR.Wildcard) or Term.constant?(&1))
          ) do
        {Map.get(state.ctx.level, key(relation), 0), atom}
      end

    with true <- plain? and computed != nil and apart?(constructor, state.ctx.apart),
         [_ | _] <- binding do
      {level, atom} = Enum.min_by(binding, &elem(&1, 0))

      # Named by the constructor's columns, so that two rules that
      # build one value from one atom build it by one rule.
      renamed =
        columns
        |> Enum.zip(Schema.columns(state.ctx.schema, constructor))
        |> Enum.reduce(%{id.name => "id"}, fn
          {%IR.Var{name: name}, %{name: column}}, renamed ->
            Map.put_new(renamed, name, variable(column))

          {_constant, _column}, renamed ->
            renamed
        end)

      rename = fn
        %IR.Var{name: name} = var when is_map_key(renamed, name) ->
          %{var | name: Map.fetch!(renamed, name)}

        %IR.Var{} ->
          %IR.Wildcard{}

        other ->
          other
      end

      {:hoisted, level,
       %IR.Rule{
         heads: [%{head | args: Enum.map(head.args, rename)}],
         body: [
           %{atom | args: Enum.map(atom.args, rename)},
           %{computed | left: rename.(id), right: rename_parts(computed.right, rename)}
         ]
       }}
    else
      _not -> nil
    end
  end

  defp apart?(_constructor, :every), do: true
  defp apart?(constructor, apart), do: MapSet.member?(apart, constructor)

  # Whether a relation is in the recursion the rule's head is in.
  defp inside?(relation, state) do
    %IR.Rule{heads: [%IR.Atom{relation: head} | _]} = state.rule
    recursion = Context.recursion(state.ctx, head)
    recursion != nil and Context.recursion(state.ctx, relation) == recursion
  end

  defp rename_parts(%IR.Var{} = var, rename), do: rename.(var)
  defp rename_parts(value, rename), do: IR.map_parts(value, &rename_parts(&1, rename))
end
