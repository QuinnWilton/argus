defmodule Argus.Schema.OwnedResources do
  @moduledoc """
  Layer-2 facts for process-owned resources: ETS tables and operations, ports, and \
  controlled sockets. Exposed through `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :ets_new,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the :ets.new/2 call"},
          {:func, :func_id, "containing function ID"},
          {:name, :symbol, "table name atom (or \"dynamic\")"}
        ],
        doc: "ETS table creation point."
      },
      %{
        name: :ets_option,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID (same as ets_new)"},
          {:key, :symbol, "option category"},
          {:value, :symbol, "option value as string"}
        ],
        doc: "Parsed option from :ets.new/2."
      },
      %{
        name: :ets_options_known,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID (same as ets_new)"}
        ],
        doc: """
        An `:ets.new/2` whose complete options list is known. Only then does a missing \
        `ets_option` row prove an option absent. Partial or runtime lists have no row \
        here; an unreadable `keypos` is `dynamic`, never the default.
        """
      },
      %{
        name: :ets_operation_param,
        layer: 2,
        fields: [
          {:id, :instr_id, "the ETS operation"},
          {:pos, :number, "0-based parameter of the enclosing function that is the table"}
        ],
        doc: "The table operand of an ETS operation is the function's own parameter."
      },
      %{
        name: :ets_operation,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID"},
          {:func, :func_id, "containing function ID"},
          {:table_ref, :symbol, "table name atom (or \"dynamic\")"},
          {:operation, :symbol, "ETS function name"},
          {:kind, {:one_of, :ets_op_kind},
           "read, write or delete, or unknown for a call that is none of them"}
        ],
        doc: "ETS read/write/delete operation."
      },
      %{
        name: :ets_read_when_present,
        layer: 2,
        fields: [
          {:read, :instr_id, "the read (an ets_operation of kind read)"},
          {:witness, :instr_id,
           "the first :ets.whereis/1 of the same named table in the function, or else the first instruction that makes it"}
        ],
        doc: """
        An ETS read reached only after confirming the table exists or creating it, \
        directly or through a same-module ensure helper. Every path must establish \
        presence; reads on an unchecked or still-absent path have no row.
        """
      },
      %{
        name: :ets_made_when_absent,
        layer: 2,
        fields: [
          {:func, :func_id, "the function that makes the table"},
          {:name, :symbol, "the named table's atom"},
          {:witness, :instr_id,
           "the first :ets.whereis/1 or :ets.info/1,2 of the table in the function"}
        ],
        doc: """
        Every creation of a named table in the function follows a lookup of that same \
        table returning `:undefined`. Includes same-module creation helpers. A creation \
        reachable without the absence check removes the row.
        """
      },
      %{
        name: :ets_written_when_found,
        layer: 2,
        fields: [
          {:read, :instr_id,
           "a lookup, match, match_object, select or member (an ets_operation)"},
          {:write, :instr_id, "an ets_operation of kind write in the same function"}
        ],
        doc: """
        No path from the side of a test of the read's answer that found no row reaches \
        the write: the write follows the read only where it found the row \
        (`Argus.Extractor.AnswerSides`). An upsert refused only while the table is full \
        and the key is new writes there; a claim writes where the read found none. A \
        read whose answer is not tested first has no rows.
        """
      },
      %{
        name: :handle_dropped,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call that opens the handle"},
          {:func, :func_id, "containing function ID"},
          {:api, :func_id, "the opening function called (`:file.open/2`)"},
          {:drop, :instr_id, "the first instruction at which some path drops the handle"}
        ],
        doc: """
        A file, socket, or port handle dropped on some non-raising path without being \
        closed or transferred. Reading, writing, sending data, or testing the handle \
        does not transfer ownership. Error-result paths that never extract a handle are \
        excluded. The resource remains owned until the process exits \
        (`Argus.Extractors.Handles`).
        """
      }
    ])
  end
end
