defmodule Argus.Extractor do
  @moduledoc """
  Behaviour for domain-specific fact extractors.

  Extractors receive one module's disassembly and return rows grouped by
  relation. The pipeline shares indexes and decoded facts between extractors;
  modules are processed concurrently.

  ## Implementing an extractor

      defmodule MyExtractor do
        @behaviour Argus.Extractor

        @impl true
        def relations, do: [:my_relation]

        @impl true
        def extract(module_data) do
          # Analyze module_data and return its rows, a list per row with
          # a cell for each column.
          %{my_relation: [["Demo:run/1#3", 2]]}
        end
      end

  ## What a cell holds

  A row has a cell for each of its relation's columns, in order, and a
  cell holds what its column is declared to hold
  (`t:Argus.Schema.field_type/0`, the schema's or `c:declarations/0`'s):

    * a column of text (`:symbol`, `:instr_id`, `:module_name`, a closed
      type's `{:one_of, type}`): the string;
    * a column of a number (`:number`, `:int64`, `:label`): the
      integer, in the range of the engine's type for it
      (`Argus.Values.number?/2`): 32 bits for a `:number`, negative ones
      among them (`-1` for none), 64 for an `:int64`, and not negative
      for a `:label` (`0` for no label);
    * a function's column (`:func_id`): the function's ID
      (`Argus.InstrId.func_id/3`);
    * a column of a union type (`{:value, type}`): the value.

  The pipeline spells the integers and the values as the text a fact
  file holds (`Argus.Values.encode/2`), where it takes the extractor's
  rows, and the extractor spells none of them. A cell of another kind
  than its column's (text that spells a number among them, or an
  integer in a column of text) fails the extractor on that module,
  recorded as an `extraction_error` row that names the relation, the
  column and the row, and costs no other producer's rows.

  A built-in analysis names its extractors in `extractors/0`. See the
  runnable extension in `examples/contributor/` and CONTRIBUTING.md for
  built-in registration.

  ## An extractor of a package's own

  A package outside argus hands its extractors with the rule module that
  reads their relations, and they run in the query graph beside argus's
  own, their rows kept in the store as argus's are:

      Argus.analyze(modules, {:rules, MyApp.Rules}, extractors: [MyExtractor])

  Such an extractor declares its relations (`c:declarations/0`), and the
  rule module has declared them already, as inputs: answer
  `Argus.Extractor.Declarations.from_rules/2`, and they are written
  once. `Argus.Analysis` ("With an extractor and options of its own")
  has the rest. For a facts directory with no graph, pass the extractors
  to `Argus.Pipeline.run/3` or `Argus.Debug.capture!/4`.
  """

  @typedoc """
  A reaching definition with the register it travels in: what feeds the
  read (an instruction's write, or the parameter that arrived in the
  register), the register, and the instruction that reads it.
  """
  @type reaching_use ::
          {Argus.InstrId.t() | {:param, non_neg_integer()}, String.t(), Argus.InstrId.t()}

  @typedoc """
  Disassembly and optional pipeline-provided indexes.

  Use `Argus.Extractor.Helpers` to access call sites, control-flow graphs,
  decoded facts, and debug info. These helpers reuse supplied data or build it
  when called on bare disassembly. Extractors needing decoded facts must be
  listed in `Argus.Pipeline.typed_readers/0`; their input relations belong in
  `Argus.Pipeline.typed_relations/0`.

  `installed_specs` is the run's memo of the specs installed on the code
  path, the pipeline's own. The pipeline
  reads `debug_info` only for extractors registered as debug-info readers.
  """
  @type module_data :: %{
          required(:module) => atom(),
          required(:exports) => list(),
          required(:attributes) => keyword(),
          required(:functions) => list(),
          optional(:imports) => list(),
          optional(:beam) => String.t() | binary(),
          optional(:line_table) => map(),
          optional(:call_sites) => [Argus.Extractor.CallSites.site()],
          optional(:cfg) => %{{String.t(), arity()} => Argus.Cfg.Function.t()},
          optional(:typed) => Argus.Facts.t() | nil,
          optional(:reaching) => MapSet.t(reaching_use()) | nil,
          optional(:origins_index) => map(),
          optional(:installed_specs) => term(),
          optional(:debug_info) => {:ok, tuple()} | :error
        }

  @doc """
  Relations `extract/1` can emit. Built-in relations must be declared in the schema and
  consumed by a rule; `Argus.ExtractorRelationsTest` checks this contract.
  """
  @callback relations() :: [atom()]

  @doc """
  The module's rows by relation, each cell what its column holds ("What
  a cell holds"): text, an integer or a value.
  """
  @callback extract(module_data()) :: Argus.Facts.raw()

  @doc """
  Whether a function-local extractor can emit facts for this name and arity.
  Returning false guarantees empty output for every body of that function.
  Omit this callback when function membership alone cannot rule out output.
  """
  @callback candidate?({atom(), arity()}) :: boolean()

  @doc """
  Whether the instructions can produce any facts, errors or imprecision from
  this local extractor. False must guarantee empty output. The graph tracks
  the body and producer code even when no function qualifies.
  """
  @callback candidate_instructions?([Argus.Instr.instr()]) :: boolean()

  @doc """
  What an extractor outside argus declares of its own: the relations it
  emits that the schema does not hold, each with its columns, and the
  union types those columns name (`Argus.Values`).

      def declarations do
        %{
          types: [
            %{name: :callee, constructors: [
              %{name: :known, fields: [mod: :symbol, name: :symbol, arity: :number]},
              %{name: :unknown, fields: []}
            ]}
          ],
          relations: [%{name: :calls_to, fields: [caller: :func_id, callee: {:value, :callee}]}]
        }
      end

  Where a column is declared of a union type, `extract/1` hands the
  value (`{:known, ":lists", "map", 2}`), and the pipeline writes its
  id, with the rows of its constructors under their given relations
  (`Argus.Values.encode/2`); where it is declared a number, the
  integer, which the pipeline writes in decimal ("What a cell holds").
  An extractor that declares nothing hands strings alone for its own
  relations, and the query graph does not run it: a program reads an
  extractor's relation there by its declaration.

  A column's kind is one of `t:Argus.Schema.field_type/0`: `:symbol`,
  `:number`, `:int64`, `:instr_id`, `:func_id` (the extractor hands the
  function's ID, `Argus.InstrId.func_id/3`), `:label`, `:module_name`,
  or `{:value, type}` for a union declared here or by argus's schema.

  The rule module that reads the relations declares them too, as its
  inputs. Rather than write them twice, answer what it says:

      def declarations, do: Argus.Extractor.Declarations.from_rules(MyApp.Rules.Facts, relations())
  """
  @callback declarations() :: %{
              optional(:types) => [Argus.Values.type()],
              optional(:relations) => [
                %{name: atom(), fields: [{atom(), Argus.Schema.field_type()}]}
              ]
            }

  @optional_callbacks candidate?: 1, candidate_instructions?: 1, declarations: 0
end
