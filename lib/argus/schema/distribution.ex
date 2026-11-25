defmodule Argus.Schema.Distribution do
  @moduledoc """
  Layer-2 facts for process registries, `:global`, RPC, and cross-node operations. \
  Exposed through `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :process_register,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID"},
          {:func, :func_id, "containing function ID"},
          {:name, :symbol, "registered name atom"},
          {:method, :symbol, "registration method (register, start_link, start)"}
        ],
        doc: "Process name registration."
      },
      %{
        name: :node_list_arg,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based position of the node-list argument"},
          {:nodes, {:one_of, :node_list}, "local | cluster | unknown"}
        ],
        doc: """
        Which nodes a `:global` call's node-list argument names: `local` for a list \
        of only the local node, `cluster` for one that holds the connected nodes, \
        `unknown` for anything else (`Argus.Extractor.Resolve.node_list/3`).
        """
      }
    ])
  end
end
