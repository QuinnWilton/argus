defmodule Argus.Analyses.UnsafeInput do
  @moduledoc false

  # Attacker-shaped data reaching a sink.
  #
  # Tracks atom creation, deserialization, decompression, code execution and
  # subprocesses, with separate rules for compressed ETF allocation,
  # cryptographic verdicts, runtime templates, SQL construction, raw HTML and
  # upload filesystem paths.
  # The general sink findings describe how exposed each operation is:
  #
  # - `sink_reachable(id, func, api, sink, entry, kind, proximity, source,
  #   permille)` — the
  #   sink is reachable from a request-handling callback (a Plug, a
  #   controller action, a LiveView, a Channel, an Oban job, a Broadway
  #   pipeline, a ThousandIsland or WebSock handler). Proximity is
  #   the triage signal: `flow` means request data provably reaches the
  #   sink's argument — a parameter of the entry, through destructuring,
  #   string building and forwarding, however far; `direct` means the sink
  #   is in the callback itself, operating on the request; `adjacent` one
  #   call away; `transitive` anywhere else in the callback's cone, a path
  #   rather than a proven flow. An adjacent or transitive atom or
  #   deserialization sink whose argument is made of the application's
  #   configuration alone (`Application.get_env/3` and kin, and nothing
  #   the extractors see come from elsewhere) is not reported: the host's
  #   config is its code. `source` and `permille` are the value
  #   prior's, as below; `safety` is a deserialization's option class.
  # - `sink_without_request_path(id, func, api, sink, source, permille)`
  #   — no request reaches it: atom creation, decompression and
  #   subprocesses of what an exported function's caller hands in (a
  #   subprocess's program, a shell's script or an interpreter's arguments),
  #   code execution reachable from an exported function, and every
  #   deserialization without `:safe`.
  #   A deserialization of an authenticated decryption's or MAC check's
  #   success payload (`Plug.Crypto`, `Phoenix.Token`; clientlib's
  #   `Argus.Rules.Analyses.UnsafeInput.Verification`) is no sink here or above: only the server's
  #   key could have written its bytes. With priors on, `source` is what the model says the
  #   converted value is when it is sure, at `permille`, that it is not outside data
  #   (`Argus.Priors.Questions.ValueSource`, asked of atoms, deserializations and code execution);
  #   the finding then steps down and says so.
  # - An atom no request reaches made of an option's value
  #   (`Argus.Extractors.OptionValues`: the value of an option list's `{key,
  #   value}` entry the function matches by key, or a proplists or Keyword
  #   lookup under a literal atom key) is reported at info, its `source` `option`: a library's user
  #   sets an option as configuration more often than it carries outside
  #   data, but a caller may fill it from a request.
  # - `artifact_decode(id, func, api, origin, safety)` — a deserialization
  #   no request reaches whose bytes are, on every path, a BEAM file's
  #   chunks (`artifact`) or a file under the build directories (`build`)
  #   (`Argus.Extractors.DecodedOrigin`): reported here, at info, instead of
  #   as a deserialization. `:safe` cannot decode a beam's terms; the
  #   remedy is a short-lived VM.
  # - `fixed_file_decode(id, func, api, path, safety)` — a deserialization
  #   no request reaches whose bytes are, on every path, a file at a path
  #   the program's literals spell (`decoded_origin`'s `file`). The program
  #   chooses the file and not its contents: whoever can write the path, or
  #   swap the file between the program's write and its read, chooses the
  #   term. Reported at the deserialization's own severity, naming that
  #   risk, rather than stepped down as the program's own data.
  # - `secret_gated_decode(id, func, api, safety)` — a deserialization
  #   reached only when a cryptographic verification the function itself
  #   performs succeeds (`Argus.Extractors.VerificationGate`): a boolean
  #   verify or constant-time compare, or a MAC/HMAC digest matched against
  #   the supplied one, with the decode on the accepting edge. The bytes
  #   carried a signature or MAC checked against a server-held secret, so
  #   only a party with that secret can supply bytes that pass: re-ranked to
  #   a warning below an ungated decode, never dropped. Weaker than an
  #   authenticated-payload API, whose key and comparison the library
  #   guarantees (`server_authored_bytes`, still no sink); a hand-rolled
  #   gate leaves the secret's strength and whether it covers these exact
  #   bytes unproven.
  # - `sink_endpoint(sink, verb, path, plug)` — the HTTP route a sink is
  #   reachable from, when the router literal names one.
  # - `unbounded_children_from_request(supervisor, child, via, kind)` —
  #   `start_child` on an uncapped DynamicSupervisor, reachable from a
  #   request by a path no admission control admits: processes an
  #   outside party can create, under no limit argus found.
  #
  # Severity follows proximity, calibrated against hand-verified findings:
  # every direct finding in the corpus was real (livebook's `tag`, taken
  # straight from the client payload), adjacent was mixed, and every
  # transitive hit sourced its data from storage rather than the request.
  # A proven flow is an error at any distance; a path that the flow
  # summaries could not confirm keeps the proximity it had, since the
  # summaries do not follow every shape (an unknown external helper's return
  # or an unresolved callback) and their silence is not evidence.
  # A sink no request reaches is reported by export reachability alone,
  # at a severity its kind gives: deserialization is an
  # error, code execution an error, atom creation and decompression a
  # warning. A subprocess an exported function's caller chooses is an error:
  # a flow from the API's parameters to what runs, not reachability.
  #
  # A subprocess (`System.cmd`, `:os.cmd`, `System.shell`) runs a program on
  # the host rather than code in the node, and is reported only where data
  # reaches what runs. A request's path to one whose program and script are
  # made of literals, the environment and the configuration alone is no
  # finding.

  @behaviour Argus.Analysis

  alias Argus.Analyses.UnsafeInput.CodeInjection
  alias Argus.Analyses.UnsafeInput.EtfAllocation
  alias Argus.Analyses.UnsafeInput.HtmlInjection
  alias Argus.Analyses.UnsafeInput.PathTraversal
  alias Argus.Analyses.UnsafeInput.SqlInjection
  alias Argus.Analyses.UnsafeInput.Verification
  alias Argus.Findings

  @impl true
  def name, do: :unsafe_input

  @impl true
  def description,
    do: "unsafe input, injection, compressed allocation and unenforced cryptographic verification"

  @impl true
  def rules, do: Argus.Rules.Analyses.UnsafeInput

  @impl true
  def extractors,
    do: [
      Argus.Extractors.Arguments,
      Argus.Extractors.CallVerdicts,
      Argus.Extractors.OTP,
      Argus.Extractors.ParamFlow,
      Argus.Extractors.EtfAllocation,
      Argus.Extractors.TermValidation,
      Argus.Extractors.ResultChecks,
      # A decode reached only when a verification the function performs
      # succeeds (verification_gated): re-ranked below an ungated decode.
      Argus.Extractors.VerificationGate,
      Argus.Extractors.CodeInjection,
      Argus.Extractors.SqlInjection,
      Argus.Extractors.Generated,
      Argus.Extractors.HtmlInjection,
      Argus.Extractors.PathTraversal,
      Argus.Extractors.Router,
      Argus.Extractors.Supervision,
      # A start every path reaches through an admission control
      # (admitted_start, admitted_call and their kin).
      Argus.Extractors.Admission,
      # A start whose caller waits for the child's :DOWN (awaits_child_exit).
      Argus.Extractors.Monitor,
      # Where a start hands its fun to a new process (process_start):
      # runs_elsewhere's edges, off a request's own stack. The server a
      # client's call reaches comes from the points-to stage
      # (call_site_target), which reads the next three too.
      Argus.Extractors.TermFlow,
      Argus.Extractors.ErrorHandling,
      Argus.Extractors.ProcessRegistry,
      Argus.Extractors.GenStatem,
      Argus.Extractors.Endpoint,
      # What a call's arguments are made of whatever the callee
      # (call_arg_reads): whether a caller's input reaches an atom.
      Argus.Extractors.Dependence,
      # A process that makes a socket active (socket_active): its
      # handle_info/2 takes a peer's bytes, no runtime callback.
      Argus.Extractors.Tooling,
      # Exports the docs hide (doc_hidden): no way in for a caller's data.
      Argus.Extractors.Docs,
      # Calls a quote names (quoted_call): generated code's, not a beam's.
      Argus.Extractors.Quoted,
      # Bytes decoded from a beam's chunks or the build (decoded_origin).
      Argus.Extractors.DecodedOrigin,
      # An atom made of an option's value (option_value): stepped down.
      Argus.Extractors.OptionValues
    ]

  @sink_fields [
    {:id, :symbol, "instruction ID of the sink call"},
    {:func, :symbol, "function containing the sink"},
    {:api, :symbol, "the function called"},
    {:sink, {:value, :sink},
     "what the sink does: `makes_atom()`, `runs_code()`, `runs_command()`, `inflates()`, or " <>
       "`decodes(safety)` with its option class (unsafe | atoms_only | dynamic)"}
  ]

  # Keyed on the site, not the (site, entry) pair: a sink reachable from
  # forty controllers is one bug in one place, and reporting it forty
  # times buries it.
  @impl true
  def output_relations do
    [
      %{
        name: :sink_reachable,
        fields:
          @sink_fields ++
            [
              {:entry, :symbol, "a request-handling callback that reaches it"},
              {:kind, :symbol, "which surface the entry belongs to"},
              {:proximity, :symbol, "flow | rendered | direct | adjacent | transitive"},
              {:source, :symbol,
               "what the sink's function reads, when a prior says (request | storage | config | internal | passthrough | constant), else empty"},
              {:permille, :number, "the prior's probability in thousandths, else 0"}
            ],
        key: [:id],
        doc: "A sink reachable from request-shaped input."
      },
      %{
        name: :sink_without_request_path,
        fields:
          @sink_fields ++
            [
              {:source, :symbol,
               "what the converted value is, when a prior is sure it is not outside data " <>
                 "(configured | code | stored | cluster | operator), or option for an atom " <>
                 "made of an option's value (option_value), else empty"},
              {:permille, :number,
               "the prior's probability that the value is not outside data, in thousandths, else 0"}
            ],
        doc: "A sink no request reaches: live code, but not attacker-reachable."
      },
      %{
        name: :code_caller_fed,
        fields:
          @sink_fields ++
            [
              {:source, :symbol,
               "what the evaluated source is, when a prior is sure it is not outside data " <>
                 "(configured | code | stored | cluster | operator), else empty"},
              {:permille, :number,
               "the prior's probability that the source is not outside data, in thousandths, else 0"}
            ],
        key: [:id],
        doc:
          "A code sink no request reaches whose evaluated source a caller's data decides: " <>
            "the stronger, exploitability-validated tier of code execution."
      },
      %{
        name: :secret_gated_decode,
        fields: [
          {:id, :symbol, "instruction ID of the binary_to_term call"},
          {:func, :symbol, "function containing it"},
          {:api, :symbol, "the function called"},
          {:safety, :symbol,
           "its option class: unsafe | atoms_only | dynamic (the gate does not change it)"}
        ],
        key: [:id],
        doc:
          "A deserialization reachable only when a cryptographic verification the " <>
            "function performs succeeds: re-ranked below an ungated decode, never dropped."
      },
      %{
        name: :artifact_decode,
        fields: [
          {:id, :symbol, "instruction ID of the binary_to_term call"},
          {:func, :symbol, "function containing it"},
          {:api, :symbol, "the function called"},
          {:origin, :symbol,
           "artifact | build; artifact: a BEAM file's chunks or object code, build: a " <>
             "file under the project's build directories"},
          {:safety, :symbol, "unsafe | atoms_only | dynamic, its option class"}
        ],
        key: [:id],
        doc:
          "A deserialization no request reaches of a BEAM file's own terms, or of a file " <>
            "in the build directories: the analyzed code's bytes or the build's."
      },
      %{
        name: :fixed_file_decode,
        fields: [
          {:id, :symbol, "instruction ID of the binary_to_term call"},
          {:func, :symbol, "function containing it"},
          {:api, :symbol, "the function called"},
          {:path, :symbol, "the file's path as the code spells it, empty when no literal does"},
          {:safety, :symbol, "unsafe | atoms_only | dynamic, its option class"}
        ],
        key: [:id],
        doc:
          "A deserialization no request reaches of a file at a path the program's " <>
            "literals spell: whoever can write that path chooses the term."
      },
      %{
        name: :sink_export,
        fields: [
          {:sink, :symbol, "the sink site"},
          {:export, :symbol, "an exported function"},
          {:via, :symbol,
           "input | calls; input: its caller's argument reaches the sink's, calls: it " <>
             "calls into the sink's function within six calls, a call path only"}
        ],
        key: [:sink, :export],
        evidence: %{of: :sink_without_request_path, on: [sink: :id], limit: 3},
        doc:
          "Exported functions whose callers' input reaches a sink no request reaches, or, " <>
            "where none does, that call into it within six calls, attached to its finding."
      },
      %{
        name: :code_caller_export,
        fields: [
          {:sink, :symbol, "the code sink site"},
          {:export, :symbol, "an exported function"},
          {:via, :symbol, "input | calls, as in sink_export"}
        ],
        key: [:sink, :export],
        evidence: %{of: :code_caller_fed, on: [sink: :id], limit: 3},
        doc:
          "sink_export's rows for a code sink a caller's input reaches, attached to its finding."
      },
      %{
        name: :sink_endpoint,
        fields: [
          {:sink, :symbol, "the sink site"},
          {:verb, :symbol, "the HTTP method"},
          {:path, :symbol, "the route path"},
          {:plug, :symbol, "the controller or LiveView"}
        ],
        key: [:sink, :verb, :path],
        evidence: %{of: :sink_reachable, on: [sink: :id]},
        doc: "The HTTP endpoints from which an unsafe sink is reachable, attached to its finding."
      },
      %{
        name: :unbounded_children_from_request,
        fields: [
          {:supervisor, :symbol, "the uncapped DynamicSupervisor"},
          {:child, :symbol, "the module being started"},
          {:via, :symbol, "the function calling start_child"},
          {:kind, :symbol, "the entry surface"}
        ],
        key: [:supervisor, :child],
        doc: "start_child on an uncapped DynamicSupervisor, reachable from a request."
      },
      Argus.Findings.Tooling.relation()
    ] ++
      EtfAllocation.output_relations() ++
      Verification.output_relations() ++
      CodeInjection.output_relations() ++
      SqlInjection.output_relations() ++
      HtmlInjection.output_relations() ++ PathTraversal.output_relations()
  end

  @atom_help [
    "validate the value against an explicit allowlist before converting it",
    "String.to_existing_atom/1, or a pattern match on the accepted values, " <>
      "turns unbounded input into a bounded set"
  ]

  @code_help [
    "dispatch on an allowlist of known modules and functions rather than " <>
      "names built from data"
  ]

  @command_help [
    "run a fixed program with an argument list (`System.cmd/3` with a literal " <>
      "executable) rather than a shell command line",
    "hand outside data to a fixed `sh -c` script as a positional parameter, quoted " <>
      "(`\"$1\"`), never as the script, the program or an interpreter's code",
    "or check the program against an allowlist"
  ]

  @command_risk " If outside data chooses the program, a shell's script or an " <>
                  "interpreter's arguments, whoever supplies it runs commands on the " <>
                  "host with the node's operating-system privileges."

  # Said where a decode without a literal :safe is reported: the
  # compressed-ETF finding at the same call is left out
  # (`unsafe_decode_reported` in Argus.Rules.Analyses.UnsafeInput), and :safe alone would
  # not bound this.
  @compressed_risk " Compressed ETF (`<<131, 80, ...>>`) also inflates in full " <>
                     "before anything checks it, with :safe or without."

  @compressed_help "reject compressed ETF (`<<131, 80, _::binary>>`) from outside before " <>
                     "decoding it"

  @inflate_help [
    "inflate in bounded chunks (`:zlib.safeInflate/2` or `inflateChunk/2`) and stop past a cap",
    "or refuse a body whose size the transport has not already bounded"
  ]

  @inflate_risk " A few hundred bytes of compressed (or layered) input can " <>
                  "inflate to gigabytes, and the whole output is built in the " <>
                  "process's heap before anything can look at its size — the " <>
                  "shape of Bandit's and Tesla's advisories."

  @impl true
  def kind(:sink_reachable, [_, _, _, sink, _, surface, proximity, _, _]),
    do: "#{sink_kind(sink)}/#{reach_kind(proximity)}/#{surface}"

  def kind(:sink_without_request_path, [_, _, _, sink, _, _]), do: sink_kind(sink)
  def kind(:secret_gated_decode, [_, _, _, safety]), do: sink_kind({:decodes, safety})
  def kind(:artifact_decode, [_, _, _, where, _]), do: where
  def kind(:fixed_file_decode, [_, _, _, _, safety]), do: sink_kind({:decodes, safety})

  def kind(:sql_injection, [_, _, context])
      when context in ["identifier", "dollar_quote", "comment", "string"],
      do: context

  def kind(:sql_injection, _row), do: "statement"
  def kind(_relation, _row), do: nil

  # A sink as a kind names it: a deserialization by how safe its options
  # are, since each has a title of its own.
  defp sink_kind({:makes_atom}), do: "atom"
  defp sink_kind({:runs_code}), do: "code"
  defp sink_kind({:runs_command}), do: "command"
  defp sink_kind({:inflates}), do: "decompression"
  defp sink_kind({:decodes, "unsafe"}), do: "deserialization"
  defp sink_kind({:decodes, "atoms_only"}), do: "deserialization_safe"
  defp sink_kind({:decodes, "dynamic"}), do: "deserialization_dynamic"

  defp reach_kind("flow"), do: "fed"
  defp reach_kind(proximity) when proximity in ["direct", "adjacent", "rendered"], do: proximity
  defp reach_kind(_), do: "transitive"

  @impl true
  def finding(:sink_reachable, [
        id,
        func,
        api,
        {:inflates},
        entry,
        kind,
        proximity,
        source,
        p
      ]) do
    Findings.new(
      severity(proximity),
      "Unbounded decompression #{reached(proximity)} #{surface(kind)}",
      route(func, Findings.api_name(api), entry, proximity, kind) <> @inflate_risk,
      [at: Findings.at_instr(id)] ++
        route_opts(proximity, "inflated with no size bound here", @inflate_help)
    )
    |> retier(func, proximity, source, p)
    |> requested()
  end

  def finding(:sink_reachable, [
        id,
        func,
        api,
        {:decodes, safety},
        entry,
        kind,
        proximity,
        source,
        p
      ]) do
    Findings.new(
      severity(proximity),
      "#{deserialization_title(safety)} #{reached(proximity)} #{surface(kind)}",
      route(
        func,
        "#{Findings.api_name(api)} #{deserialization_how(safety)}",
        entry,
        proximity,
        kind
      ) <>
        " " <> deserialization_risk(safety),
      [at: Findings.at_instr(id)] ++
        route_opts(proximity, "decoded here", deserialization_help(safety))
    )
    |> retier(func, proximity, source, p)
    |> requested()
  end

  def finding(:sink_reachable, [id, func, api, {:runs_code}, entry, kind, proximity, source, p]) do
    Findings.new(
      code_severity(proximity),
      "Dynamic code execution #{reached(proximity)} #{surface(kind)}",
      route(func, Findings.api_name(api), entry, proximity, kind) <>
        " If any part of that argument is caller-influenced this is arbitrary " <>
        "code execution inside the node, with the full privileges of the VM.",
      [at: Findings.at_instr(id)] ++ route_opts(proximity, "evaluated here", @code_help)
    )
    |> retier(func, proximity, source, p)
    |> at_least(:warning)
    |> requested()
  end

  def finding(:sink_reachable, [id, func, api, {:runs_command}, entry, kind, proximity, source, p]) do
    Findings.new(
      code_severity(proximity),
      "Subprocess execution #{reached(proximity)} #{surface(kind)}",
      route(func, Findings.api_name(api), entry, proximity, kind) <> @command_risk,
      [at: Findings.at_instr(id)] ++
        route_opts(proximity, "runs a subprocess here", @command_help)
    )
    |> retier(func, proximity, source, p)
    |> at_least(:warning)
    |> requested()
  end

  def finding(:sink_reachable, [id, func, api, {:makes_atom}, entry, kind, proximity, source, p]) do
    Findings.new(
      severity(proximity),
      "Unbounded atom creation #{reached(proximity)} #{surface(kind)}",
      route(func, atom_api(api), entry, proximity, kind) <>
        " The atom table is fixed-size and never garbage collected. If " <>
        "caller-influenced values reach this conversion, every new atom " <>
        "permanently consumes a slot until the node aborts, killing every " <>
        "process on it.",
      [at: Findings.at_instr(id)] ++
        route_opts(proximity, "atom interned from a string here", @atom_help)
    )
    |> retier(func, proximity, source, p)
    |> requested()
  end

  def finding(:sink_without_request_path, [id, func, api, {:makes_atom}, "option", _p]) do
    Findings.new(
      :info,
      "Dynamic atom creation reachable from an exported function",
      "#{func} calls #{atom_api(api)} on an option's value: the second element of an " <>
        "option list's `{key, value}` entry it matches by key, or what a lookup under a " <>
        "literal atom key answers. A library's user sets an option as configuration " <>
        "more often than it carries outside data, but a caller that fills it from a " <>
        "request makes every new value a permanent slot in the atom table, which is " <>
        "never garbage collected, until the node dies.",
      at: Findings.at_instr(id),
      at_label: "an option's value interned as an atom here",
      help: ["take the option as an atom, or match it against the values it may take"]
    )
  end

  def finding(:sink_without_request_path, [id, func, api, {:makes_atom}, source, p]) do
    Findings.new(
      :warning,
      "Dynamic atom creation reachable from an exported function",
      "#{func} calls #{atom_api(api)}, and the module's public surface reaches it. " <>
        "The BEAM atom table is never garbage collected (default cap 1,048,576 " <>
        "entries); if caller-influenced input reaches this call, every new " <>
        "value permanently consumes a slot until the node dies.",
      at: Findings.at_instr(id),
      at_label: "atom interned from a string here",
      help: @atom_help
    )
    |> trusted_value("the string it makes an atom of", source, p)
  end

  def finding(:sink_without_request_path, [id, func, api, {:decodes, safety}, source, p]) do
    Findings.new(
      deserialization_severity(safety),
      deserialization_title(safety),
      "#{func} deserializes with #{Findings.api_name(api)} #{deserialization_how(safety)}. " <>
        deserialization_risk(safety),
      at: Findings.at_instr(id),
      at_label: "decoded here",
      help: deserialization_help(safety)
    )
    |> trusted_value("what it decodes", source, p)
  end

  def finding(:sink_without_request_path, [id, func, api, {:inflates}, _source, _p]) do
    Findings.new(
      :warning,
      "Unbounded decompression of a caller's input",
      "#{func} calls #{Findings.api_name(api)} on data an exported function's caller hands in." <>
        @inflate_risk,
      at: Findings.at_instr(id),
      at_label: "inflated with no size bound here",
      help: @inflate_help
    )
  end

  def finding(:sink_without_request_path, [id, func, api, {:runs_command}, source, p]) do
    Findings.new(
      :error,
      "Subprocess execution of a caller's input",
      "#{func} calls #{Findings.api_name(api)}, and what an exported function's caller hands in reaches " <>
        "what it runs: the program, a shell's script or an interpreter's arguments." <>
        @command_risk,
      at: Findings.at_instr(id),
      at_label: "runs a subprocess here",
      help: @command_help
    )
    |> trusted_value("the command it runs", source, p)
    |> Map.put(:floor, :warning)
  end

  def finding(:sink_without_request_path, [id, func, api, {:runs_code}, source, p]) do
    Findings.new(
      :error,
      "Dynamic code execution reachable from exports",
      "#{func} calls #{Findings.api_name(api)}, reachable from an exported function. If any " <>
        "caller-controlled data flows into that call, it is arbitrary code " <>
        "execution inside the node.",
      at: Findings.at_instr(id),
      at_label: "evaluated here",
      help: @code_help
    )
    |> trusted_value("the source it evaluates", source, p)
    |> Map.put(:floor, :warning)
  end

  def finding(:code_caller_fed, [id, func, api, {:runs_code}, source, p]) do
    Findings.new(
      :error,
      "Dynamic code execution of a caller's input",
      "#{func} calls #{Findings.api_name(api)}, and what an exported function's caller hands in reaches " <>
        "the source it evaluates: arbitrary code execution inside the node.",
      at: Findings.at_instr(id),
      at_label: "evaluated here",
      help: @code_help
    )
    |> trusted_value("the source it evaluates", source, p)
    |> Map.put(:floor, :warning)
  end

  def finding(:secret_gated_decode, [id, func, api, safety]) do
    Findings.new(
      :warning,
      "#{deserialization_title(safety)}, behind a signature check",
      "#{func} deserializes with #{Findings.api_name(api)} #{deserialization_how(safety)}, and the decode " <>
        "is reached only when a cryptographic verification this function performs " <>
        "succeeds — a boolean verify or constant-time compare, or a MAC/HMAC digest " <>
        "matched against the supplied one. The bytes therefore carried a signature or " <>
        "MAC checked against a server-held secret, so only a party with that secret can " <>
        "supply bytes that pass: this is exploitable with the signing secret, not by an " <>
        "arbitrary sender. The gate is why this is not the stronger ungated finding. It " <>
        "does not clear the decode: the analysis has not established that the secret is " <>
        "strong, that the comparison is constant-time, or that the gate covers these " <>
        "exact bytes — if the secret is weak, absent or shared, the decode is as exposed " <>
        "as an ungated one. " <> deserialization_risk(safety),
      at: Findings.at_instr(id),
      at_label: "decoded here, on the verification's accepting path",
      help: [
        "decode with `[:safe]` and validate the decoded shape, so even a holder of the " <>
          "secret cannot intern atoms or materialize funs, ports and references",
        "confirm the signing secret is strong and not a default, and that the verified " <>
          "bytes are the ones decoded"
      ]
    )
  end

  def finding(:artifact_decode, [id, func, api, "artifact", safety]) do
    Findings.new(
      :info,
      "binary_to_term of a BEAM file's chunks",
      "#{func} decodes bytes it read from a BEAM file's chunks or object code, with " <>
        "#{Findings.api_name(api)} #{deserialization_how(safety)}. They are the analyzed module's own terms, " <>
        "which can name atoms this node has not made and hold funs, so :safe cannot " <>
        "decode them all. Decoding them runs the beam author's terms through this node: " <>
        "a crafted beam can fill the atom table or plant funs. The defence is where the " <>
        "analysis runs, not an option.",
      at: Findings.at_instr(id),
      at_label: "a beam's terms decoded here",
      help: [
        "analyze BEAM files from outside in a separate, short-lived VM (an escript, a " <>
          "peer node), never in a long-running node that serves anything"
      ]
    )
  end

  def finding(:artifact_decode, [id, func, api, "build", safety]) do
    Findings.new(
      :info,
      "binary_to_term of a file in the build directory",
      "#{func} decodes, with #{Findings.api_name(api)} #{deserialization_how(safety)}, a file whose path " <>
        "is made of the project's build directories (`Mix.Project.manifest_path/0` and " <>
        "kin) and literals alone. Whoever can write there can already run code through " <>
        "the build, so the bytes are as trusted as the build itself; a build directory " <>
        "others can write to is not.",
      at: Findings.at_instr(id),
      at_label: "a build file decoded here",
      help: [
        "keep the build directory writable only by the user who runs the build",
        "or decode with `[:safe]` where the file can hold only atoms the code names"
      ]
    )
  end

  def finding(:fixed_file_decode, [id, func, api, path, safety]) do
    file = if path == "", do: "a file at a path its literals spell", else: "`#{path}`"

    Findings.new(
      deserialization_severity(safety),
      "#{deserialization_title(safety)} on a file another process can replace",
      "#{func} decodes #{file} with #{Findings.api_name(api)} #{deserialization_how(safety)}. The program " <>
        "chooses the file, not what is in it: the bytes are whoever last wrote that " <>
        "path, and anyone who can write it, or replace it between the program's own " <>
        "write and this read, chooses the term." <>
        shared_directory(path) <> " " <> deserialization_risk(safety),
      at: Findings.at_instr(id),
      at_label: "a file's bytes decoded here",
      help:
        [
          "keep the file where only the service's own user can write (not a shared " <>
            "directory such as /tmp), or sign it and check the signature before decoding"
        ] ++ deserialization_help(safety)
    )
  end

  # What is established: a request reaches the start, the supervisor has
  # no cap of its own, the request does not wait the child out, and some
  # path from the request passes no admission control argus recognizes
  # (`Argus.Extractors.Admission`). That nothing else bounds the children
  # is not established, and the prose does not say it (issue 19). It is
  # a warning for the same reason: a limit argus did not evaluate may
  # bound the starts, so the finding is a place to look and not a defect
  # shown.
  def finding(:unbounded_children_from_request, [sup, child, via, kind]) do
    Findings.new(
      :warning,
      "Request starts children under a supervisor with no child limit",
      "#{via} calls DynamicSupervisor.start_child/2 against #{sup}, and #{via} " <>
        "is reachable from a #{kind} entry point. #{sup} sets no max_children, " <>
        "so it takes the default of :infinity and never refuses a start itself. " <>
        "On at least one path from that entry point to the start, argus found no " <>
        "admission control of a kind it reads: a count compared with a bound " <>
        "(a :counters or :atomics cell, an ETS counter, the supervisor's own " <>
        "count of children) with the start on the side below the bound, a " <>
        "semaphore asked first, or a pool's worker held around the start. " <>
        "A limit of another kind was not evaluated: a rate limiter, a limiter " <>
        "process the request calls, a bound enforced before the request " <>
        "reaches this node. If nothing bounds the starts, the number of live " <>
        "#{child} processes follows the number of requests that arrive, each " <>
        "costs a PID, a mailbox and a heap, and the node runs out of memory " <>
        "looking like ordinary load.",
      at: Findings.at_func(via),
      at_label: "starts a child per request, under no supervisor-level limit",
      related: [Findings.related("supervisor", Findings.at_module(sup))],
      help: [
        "set `max_children` on #{sup}, and decide what start_child returning " <>
          "`{:error, :max_children}` means for the caller: refusing one request is " <>
          "what stops it becoming an outage for all",
        "or bound the starts where argus can read it: compare a count with a limit " <>
          "on every path to the start, and start only below it",
        "if a limit argus does not evaluate already bounds them, ignore this finding " <>
          "for #{via}"
      ]
    )
  end

  def finding(:compressed_etf_from_input, row),
    do: EtfAllocation.finding(:compressed_etf_from_input, row)

  def finding(:unchecked_crypto_verification, row),
    do: Verification.finding(:unchecked_crypto_verification, row)

  def finding(:runtime_template_evaluation, row),
    do: CodeInjection.finding(:runtime_template_evaluation, row)

  def finding(:sql_injection, row), do: SqlInjection.finding(:sql_injection, row)

  def finding(:unescaped_html_from_input, row),
    do: HtmlInjection.finding(:unescaped_html_from_input, row)

  def finding(:upload_filename_path_traversal, row),
    do: PathTraversal.finding(:upload_filename_path_traversal, row)

  # The endpoint rather than the callback is the question a reader asks
  # next: a path is something they can try. It does NOT say whether the
  # route is authenticated — Phoenix compiles pipe_through into the
  # router's dispatch as control flow, not into the route table.
  @impl true
  # A data path and a call path read alike as "reachable from"; the
  # label says which one the row is.
  def evidence(:sink_export, [_sink, export, "input"]) do
    Findings.related(
      "#{export} is exported, and what its caller hands in reaches this call",
      Findings.at_func(export)
    )
  end

  def evidence(:sink_export, [_sink, export, _calls]) do
    Findings.related(
      "#{export} is exported and calls into this function (a call path, not a data flow)",
      Findings.at_func(export)
    )
  end

  def evidence(:code_caller_export, row), do: evidence(:sink_export, row)

  def evidence(:sink_endpoint, [_sink, verb, path, plug]) do
    Findings.related("reachable from #{String.upcase(verb)} #{path}", Findings.at_module(plug))
  end

  # A path row whose sink function, the model says, reads storage,
  # configuration or the system's own state: the path is real, the data
  # is probably not the request. A heuristic finding (`Findings.heuristic/3`)
  # that says what was read and how sure the model was. A function
  # the model calls passthrough or request-reading is left as it is —
  # the first says nothing, the second was unmeasured in calibration.
  @downgrading ~w(storage config internal constant)

  defp retier(attrs, func, proximity, source, p)
       when proximity in ["adjacent", "transitive"] and source in @downgrading do
    Findings.heuristic(attrs, p, "#{func} reads #{source}, not the request")
  end

  defp retier(attrs, _func, _proximity, _source, _p), do: attrs

  # A sink no request reaches whose value, the model is sure, is not
  # outside data: a heuristic finding a step down that says what the
  # value is (`Argus.Priors.Questions.ValueSource`). No prior, no change.
  @value_kinds %{
    "configured" => "a name or setting the operator configures",
    "code" => "text from the program's own code",
    "stored" => "data the program stored itself",
    "cluster" => "a message from the program's own cluster",
    "operator" => "a developer's or administrator's input to a tool"
  }

  defp trusted_value(attrs, _what, "", _p), do: attrs

  defp trusted_value(attrs, what, source, p) when is_map_key(@value_kinds, source) do
    Findings.heuristic(
      attrs,
      p,
      "#{what} is #{@value_kinds[source]}, not outside data"
    )
  end

  # What the options said, and what that leaves open. [:safe] stops new
  # atoms and references to unloaded modules; a fun referencing a loaded
  # module decodes fine and runs when the term is used (Paginator
  # CVE-2020-15150 was RCE through [:safe]), so it downgrades and does
  # not clear — only a term-walking decoder such as
  # Plug.Crypto.non_executable_binary_to_term/2 does.
  defp deserialization_title("atoms_only"),
    do: "binary_to_term with [:safe] may admit executable terms"

  defp deserialization_title("dynamic"), do: "binary_to_term with options not known statically"
  defp deserialization_title("unsafe"), do: "binary_to_term without :safe"

  @shared_directories ["/tmp/", "/var/tmp/", "/dev/shm/", "/private/tmp/"]

  defp shared_directory(path) do
    case Enum.find(@shared_directories, &String.starts_with?(path, &1)) do
      nil -> ""
      dir -> " #{dir} is writable by every local user, so any of them can."
    end
  end

  defp deserialization_severity("atoms_only"), do: :warning
  defp deserialization_severity(safety) when safety in ["unsafe", "dynamic"], do: :error

  defp deserialization_how("atoms_only"), do: "with a literal [:safe] option"
  defp deserialization_how("dynamic"), do: "with options computed at runtime"
  defp deserialization_how("unsafe"), do: "without the :safe option"

  defp deserialization_risk("atoms_only") do
    "[:safe] refuses new atoms and references to unloaded modules, which " <>
      "takes atom-table exhaustion off the table. It does not refuse a fun " <>
      "that references a module already loaded. Calling such a value, or " <>
      "enumerating it through a function-based protocol, can execute it — the " <>
      "shape of Paginator's CVE-2020-15150. This finding does not establish " <>
      "that a decoded function reaches an execution site. A recursive validator " <>
      "may already reject executable terms; no supported complete validation is proven here."
  end

  defp deserialization_risk("dynamic") do
    "Whether :safe is among them cannot be seen here. Without it, untrusted " <>
      "bytes intern unbounded atoms and materialize funs, ports and " <>
      "references. With :safe, executable terms still require validation before use; " <>
      "validation does not prevent atom creation when :safe is missing." <> @compressed_risk
  end

  defp deserialization_risk("unsafe") do
    "Untrusted bytes can intern unbounded atoms and materialize funs, ports, " <>
      "and references — a well-known denial-of-service vector, and on the " <>
      "BEAM the strongest of the three sinks." <> @compressed_risk
  end

  defp deserialization_help("atoms_only") do
    [
      "validate the decoded shape before using it",
      "or decode with `Plug.Crypto.non_executable_binary_to_term/2`"
    ]
  end

  defp deserialization_help("dynamic") do
    ["pass `[:safe]` as a literal and validate the decoded shape", @compressed_help]
  end

  defp deserialization_help("unsafe") do
    [
      "pass `[:safe]` and validate the decoded shape — :safe alone still admits arbitrary nested terms",
      @compressed_help
    ]
  end

  # The compiled form of String.to_atom/1 and List.to_atom/1 is what the
  # facts see; the reader sees the source.
  defp atom_api(":erlang:binary_to_atom/" <> _ = api),
    do: "String.to_atom (compiled to #{Findings.api_name(api)})"

  defp atom_api(":erlang:list_to_atom/" <> _ = api),
    do: "List.to_atom (compiled to #{Findings.api_name(api)})"

  defp atom_api(api), do: Findings.api_name(api)

  defp severity("flow"), do: :error
  defp severity("direct"), do: :error
  defp severity("adjacent"), do: :warning
  defp severity("rendered"), do: :warning
  defp severity(_transitive), do: :info

  # Code execution, and a subprocess, a request reaches is never below
  # :warning, whatever the distance and whatever a prior says the
  # function reads. The other sinks' tiers step down with distance
  # because a path is not a flow and the transitive rows read storage; a
  # code sink has no bound a program writes and no value test, so reach
  # from a request is itself the finding (a subprocess's, where something
  # reaches what it runs: `fixed_command_path` in Argus.Rules.Analyses.UnsafeInput). An
  # admin-only route is no exception: argus cannot see `pipe_through`,
  # and an administrator's token reaching code on the host is an
  # escalation past the application's own authority (akkoma's ConfigDB
  # evaluated posted config three ways). `floor:` holds it there
  # past the tooling step too (Argus.Findings.Tooling), as a request's
  # every sink is. So is code execution no request reaches: a value prior
  # takes it to `:warning` at most, and the tooling step no further.
  defp code_severity(proximity), do: at_least(severity(proximity), :warning)

  # A sink a request reaches is the deployed system's, whatever its
  # module's name or path says (a release task an operator's rpc runs, an
  # exam platform's `Test` context): the tooling step does not move it
  # (`floor:`, Argus.Findings.Tooling).
  defp requested(%{severity: severity} = attrs), do: Map.put(attrs, :floor, severity)

  defp at_least(%{severity: severity} = attrs, floor),
    do: %{attrs | severity: at_least(severity, floor)}

  defp at_least(:info, :warning), do: :warning
  defp at_least(severity, _floor), do: severity

  defp reached("flow"), do: "fed by request data from"
  defp reached("direct"), do: "directly inside"
  defp reached("adjacent"), do: "one call from"
  defp reached("rendered"), do: "made of a template's assigns, rendered from"
  defp reached(_), do: "transitively reachable from"

  # How the sink and the entry relate, in one sentence. A flow is a claim
  # about the data; a path is a claim about the calls. When the entry is
  # the sink's own function there is no second party to name.
  defp route(func, api, func, "flow", kind) do
    "#{func} calls #{api} with its own request data — through destructuring, " <>
      "string construction and forwarding, a flow rather than a path — from " <>
      "#{surface(kind)}."
  end

  defp route(func, api, entry, "flow", kind) do
    "#{func} calls #{api}, and #{entry} hands its request data into that " <>
      "argument — through destructuring, string construction and forwarding, " <>
      "a flow rather than a path — from #{surface(kind)}."
  end

  defp route(func, api, entry, "rendered", kind) do
    "#{func} calls #{api} on what its template is rendered with — the " <>
      "assigns the controller hands it, per request: the request's params " <>
      "and the rows it looked up, of the requester's choosing — and " <>
      "#{entry} reaches it from #{surface(kind)}."
  end

  defp route(func, api, func, _proximity, kind) do
    "#{func} calls #{api} from #{surface(kind)}."
  end

  defp route(func, api, entry, _proximity, kind) do
    "#{func} calls #{api}, and #{entry} reaches it from #{surface(kind)}."
  end

  defp route_opts("flow", _label, help) do
    [at_label: "request data reaches this call's argument", help: help]
  end

  defp route_opts("rendered", _label, help) do
    [at_label: "a template's assigns reach this call's argument", help: help]
  end

  defp route_opts(_proximity, label, help), do: [at_label: label, help: help]

  defp surface("plug"), do: "a Plug (HTTP request)"
  defp surface("controller"), do: "a Phoenix controller action (HTTP request)"
  defp surface("live_view"), do: "a LiveView callback"
  defp surface("live_component"), do: "a LiveComponent event"
  defp surface("channel"), do: "a Phoenix Channel (websocket)"
  defp surface("oban_job"), do: "an Oban job"
  defp surface("broadway"), do: "a Broadway pipeline message"
  defp surface("socket"), do: "a ThousandIsland handler (socket data)"
  defp surface("raw_socket"), do: "a socket handler (socket data)"
  defp surface("acceptor_socket"), do: "an acceptor-pool socket handler (socket data)"
  defp surface("websocket"), do: "a WebSock handler (websocket frame)"
  defp surface(other), do: other
end
