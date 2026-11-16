# One rule per relation, so the module is built from the schema rather
# than spelled out.
Module.create(
  Argus.Test.EveryRelation,
  quote do
    @moduledoc """
    Which relations of the facts hold a row: a program that reads every
    serialized relation of the schema the query graph hands a solve, so
    all of them but the ones only the in-process passes read
    (`Argus.Schema.in_process_only/0`) and `line_info`
    (`Argus.Graph.Relations.left_out/0`), which the graph refuses.
    """
    use Herbrand.Rules

    include Argus.Rules.Base
    include Argus.Rules.Layer2
    include Argus.Rules.Priors
    include Argus.Rules.Project
    relation nonempty(relation: symbol)
    output nonempty

    unquote_splicing(
      for relation <- Argus.Schema.all(),
          relation.name not in Argus.Schema.in_process_only(),
          relation.name not in Argus.Graph.Relations.left_out() do
        quote do
          rule nonempty(unquote(to_string(relation.name))), do: unquote({relation.name, [], []})
        end
      end
    )
  end,
  Macro.Env.location(__ENV__)
)
