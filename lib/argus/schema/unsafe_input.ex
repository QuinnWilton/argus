defmodule Argus.Schema.UnsafeInput do
  @moduledoc """
  Layer-2 facts for input converted into atoms, terms, or executable code. Exposed \
  through `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :decoded_origin,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the binary_to_term call"},
          {:func, :func_id, "containing function ID"},
          {:origin, {:one_of, :decoded_origin_kind},
           "artifact: a BEAM file's chunks or object code; build: a file under the " <>
             "project's build directories; file: a file at a path literals spell"},
          {:path, :symbol,
           "for file, the path as the code spells it, empty when no one literal does; " <>
             "else empty"}
        ],
        doc: """
        The bytes a `binary_to_term/1,2` call decodes come, on every path the module \
        shows, from a BEAM file's chunks or object code (`:beam_lib`, \
        `:code.get_object_code/1`), from a file whose path is made of the project's \
        own build directories and literals alone, or from a file whose path is made of \
        literals alone (`Argus.Extractors.DecodedOrigin`). A parameter of a function \
        callers outside the module can run, and a value whose making the walk does not \
        see, is none of them.
        """
      },
      %{
        name: :option_value,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the atom-creating call"},
          {:func, :func_id, "containing function ID"}
        ],
        doc: """
        The string an atom is made of at `id` is, on every reaching path, an option's \
        value: the second element of a list's pair whose first element the function \
        compares to literal atoms, or what a lookup in an option list (proplists, \
        Keyword) answers under a literal atom key (`Argus.Extractors.OptionValues`).
        """
      },
      %{
        name: :command_fixed,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the System.cmd call"},
          {:func, :func_id, "containing function ID"}
        ],
        doc: """
        A `System.cmd` call to a literal shell or interpreter whose arguments are \
        literal on every path, or to `mix` with a literal task that runs no code its \
        arguments name, through the module's local helpers' returns and a private \
        function's callers (`Argus.Extractor.Argv`). Covers only calls the function's \
        own body could not show fixed, which `code_execution` keeps.
        """
      },
      %{
        name: :command_static,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the System.cmd call"},
          {:func, :func_id, "containing function ID"}
        ],
        doc: """
        A `System.cmd` call whose own function shows that it runs a program its \
        arguments cannot turn into code: a literal program that is no shell or \
        interpreter, one handed arguments that are literal on every path, or `mix` \
        with a literal task that runs no code its arguments name \
        (`Argus.Extractor.Commands`). Such a call is no `code_execution`.
        """
      },
      %{
        name: :command_data_args,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the System.cmd call"},
          {:func, :func_id, "containing function ID"}
        ],
        doc: """
        A `System.cmd` call to a literal POSIX shell handed `-c` and a literal script, \
        on every path through the module's local helpers and a private function's \
        callers, that uses the positional parameters after it only as quoted \
        arguments of programs that do not run their arguments \
        (`Argus.Extractor.ShellScript`): the rest of the argument list is data, \
        not code.
        """
      },
      %{
        name: :verification_gated,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the binary_to_term call"},
          {:func, :func_id, "containing function ID"}
        ],
        doc: """
        The `binary_to_term` call is reached only when a cryptographic verification \
        the function performs succeeds: a boolean verify or constant-time compare \
        (`Plug.Crypto.secure_compare/2`, `:crypto.hash_equals/2`, `:crypto.verify`, \
        `:public_key.verify`) tested against `true`/`false`, or a MAC/HMAC digest \
        (`:crypto.mac`, `:crypto.hmac`) compared for equality against the supplied \
        digest, with the decode on the accepting edge (`Argus.Extractors.VerificationGate`). \
        A gated decode is re-ranked below an ungated one, never dropped: the secret's \
        strength and whether the gate covers these exact bytes stay unproven.
        """
      }
    ])
  end
end
