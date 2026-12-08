defmodule Argus.Rules.Analyses.Exposure do
  @moduledoc """
  Secret exposure through inspect output or TLS connections without peer
  authentication.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Tooling

  # Whether a schema hides any of its fields from `inspect/1`.
  type awareness :: one_of("aware", "unaware")

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # Secrets printed by Inspect
  #
  # Ecto fields may reach logs, changeset errors, and crash reports unless redacted or
  # excluded by derived Inspect. Secret classification is a field-name heuristic.
  # Severity depends on the value's kind: credential, password hash, or expiring token.

  @doc """
  A schema field named for a secret is printed in full by inspect/1: into
  log lines, changeset errors and crash reports.
  """
  relation printed_secret(mod: module_name, field: symbol, kind: symbol)

  rule printed_secret(mod, field, kind) do
    holds_secret(mod: mod, field: field, kind: kind)
    not hidden_from_inspect(mod, field)
  end

  relation secret_kind(fragment: symbol, kind: symbol)

  # Third-party credentials — leaking one hands over another system.
  facts secret_kind: [
          {"api_key", "credential"},
          {"apikey", "credential"},
          {"secret", "credential"},
          {"private_key", "credential"},
          {"client_secret", "credential"},
          {"smtp_password", "credential"},
          {"access_key", "credential"}
        ]

  # Authentication material for this system.
  facts secret_kind: [{"password", "password"}, {"passwd", "password"}]

  # Bearer material, usually with a lifetime.
  facts secret_kind: [
          {"access_token", "token"},
          {"refresh_token", "token"},
          {"auth_token", "token"},
          {"session_token", "token"}
        ]

  @doc """
  The field name suggests a secret of `kind`, excluding metadata about secrets. A name
  may match multiple kinds.
  """
  relation named_for_secret(mod: module_name, field: symbol, kind: symbol)

  rule named_for_secret(mod, field, kind) do
    schema_field(mod: mod, field: field)
    secret_kind(fragment, kind)
    contains?(field, fragment)
    not secret_boolean(mod, field)
    not secret_metadata(field)
  end

  # A token-named schema's `token` field is treated as a bearer secret. Bare token fields
  # elsewhere are ambiguous and left to the classifier.
  rule named_for_secret(mod, ":token", "token") do
    schema_field(mod: mod, field: ":token")
    not secret_boolean(mod, ":token")
    matches?(mod, ".*Token")
  end

  @doc """
  A known boolean schema field is a policy or status flag, not credential
  material. Keep string, custom and unknown types: their names may denote values.
  """
  relation secret_boolean(mod: module_name, field: symbol)

  rule secret_boolean(mod, field), do: schema_field(mod, field, "boolean")

  @doc """
  Exclude secret metadata fields by suffix, such as sent_at, expires_at, or changed_at;
  they describe the secret rather than contain it.
  """
  relation secret_metadata(field: symbol)

  rule secret_metadata(field) do
    schema_field(field: field)
    matches?(field, ".*_(at|on|date|time|count|expires|expiry|expiration|ttl|set|length|version)")
  end

  # A suffix that names or describes the secret holds that, not the secret: its id (a
  # JWT's jti, a belongs_to's foreign key), its kind or scopes, a public part of it (a
  # prefix, a hint, the last four, a fingerprint), or where it is kept (a name, a path).
  # A suffix for the value itself (raw, encrypted, a hash or digest) does not match, so
  # the field stays a secret of its kind.
  rule secret_metadata(field) do
    schema_field(field: field)

    matches?(
      field,
      ".*_(jti|id|ids|uuid|type|kind|scope|scopes|prefix|hint|last4|last_four|fingerprint|name|label|path)"
    )
  end

  @doc """
  A kind's severity, the least rank the most severe. Each kind has a rank of its own,
  so a field that matches several secret patterns has one most severe kind and one
  finding.
  """
  relation secret_rank(kind: symbol, rank: number)

  facts secret_rank: [{"credential", 1}, {"password", 2}, {"token", 3}]

  @doc """
  The field holds a secret, of the most severe kind its name names: the least rank,
  and the kind that has it.
  """
  relation holds_secret(mod: module_name, field: symbol, rank: min(number), kind: witness(symbol))

  rule holds_secret(mod: mod, field: field, rank: rank, kind: kind) do
    named_for_secret(mod, field, kind)
    secret_rank(kind, rank)
  end

  @doc """
  Fields hidden from inspect/1. A visible derived Inspect implementation determines the
  complete field list, overriding `redact: true`. Without a visible derive, trust the
  Ecto redaction flag.
  """
  relation hidden_from_inspect(mod: module_name, field: symbol)

  rule hidden_from_inspect(mod, field) do
    redacted_field(mod, field)
    not inspect_derived(mod)
  end

  rule hidden_from_inspect(mod, field), do: derive_hides(mod, field)

  @doc "The schema's own derived Inspect leaves the field out."
  relation derive_hides(mod: module_name, field: symbol)

  rule derive_hides(mod, field) do
    inspect_derived(mod)
    schema_field(mod: mod, field: field)
    not inspect_shows(mod, field)
  end

  @doc """
  Identify a schema-owned Inspect derive so fixes target its field list. Ecto's
  generated derive hides exactly redacted fields; a derive hiding unredacted fields, or
  present without redacted fields, is treated as the schema's own.
  """
  relation hides_unredacted(mod: module_name)

  rule hides_unredacted(mod) do
    derive_hides(mod, field)
    not redacted_field(mod, field)
  end

  @doc "The schema's derived Inspect shows a field marked `redact: true`."
  relation shows_redacted(mod: module_name)

  rule shows_redacted(mod) do
    redacted_field(mod, field)
    inspect_shows(mod, field)
  end

  @doc "The schema derives Inspect itself, not through Ecto's redaction."
  relation own_derive(mod: module_name)

  rule own_derive(mod) do
    inspect_derived(mod)
    hides_unredacted(mod)
  end

  rule own_derive(mod) do
    inspect_derived(mod)
    shows_redacted(mod)
  end

  rule own_derive(mod) do
    inspect_derived(mod)
    schema_field(mod: mod)
    not redacted_field(mod: mod)
  end

  @doc """
  The schema's fix goes into its own derive's list ("derive") or its
  fields' `redact: true` ("redact").
  """
  relation hides_via(mod: module_name, via: symbol), prefer: [by: [:mod]]

  rule hides_via(mod, "derive"), do: own_derive(mod)
  rule hides_via(mod, "redact"), tier: 1, do: schema_field(mod: mod)

  @doc """
  Existing redaction indicates a deliberate distinction: the schema hides some fields
  but still exposes this secret. Preserve that context in the finding.
  """
  relation schema_redacts_something(mod: module_name), inline: true

  rule schema_redacts_something(mod), do: hidden_from_inspect(mod: mod)

  @doc """
  Anchor at the schema's __schema__/1, or the outermost embedding schema with source
  lines when the schema is lineless. Locate the field by name from that anchor.
  """
  relation schema_anchor(mod: module_name, anchor: module_name)

  rule schema_anchor(mod, mod) do
    schema_field(mod: mod)
    not lineless_schema(mod)
  end

  rule schema_anchor(mod, anchor) do
    lineless_schema(mod)
    embedded_in(mod, parent)
    schema_anchor(parent, anchor)
  end

  @doc "The lineless schema `child` is embedded by `parent`."
  relation embedded_in(child: module_name, parent: module_name)

  rule embedded_in(child, parent) do
    lineless_schema(child)
    schema_field(mod: parent, type: type)
    (type = "embeds_one " <> child) or (type = "embeds_many " <> child)
  end

  # A lineless schema no schema of the run embeds keeps its own anchor.
  rule schema_anchor(mod, mod) do
    lineless_schema(mod)
    not embedded_in(child: mod)
  end

  @doc """
  The report adds whether the schema hides any field ("aware"), where
  the fix goes (`via`), and the line the field is anchored on.
  """
  relation unredacted_secret(
             mod: module_name,
             field: symbol,
             kind: symbol,
             aware: awareness,
             via: symbol,
             anchor: module_name
           ),
           prefer: [by: [:mod]]

  output unredacted_secret

  rule unredacted_secret(
         mod: mod,
         field: field,
         kind: kind,
         aware: "aware",
         via: via,
         anchor: anchor
       ) do
    printed_secret(mod, field, kind)
    schema_redacts_something(mod)
    hides_via(mod, via)
    schema_anchor(mod, anchor)
  end

  rule unredacted_secret(
         mod: mod,
         field: field,
         kind: kind,
         aware: "unaware",
         via: via,
         anchor: anchor
       ),
       tier: 1 do
    printed_secret(mod, field, kind)
    hides_via(mod, via)
    schema_anchor(mod, anchor)
  end

  # Optional secret classification
  #
  # With priors enabled, report otherwise unclassified fields when total secret
  # probability is at least 0.9. Sum credential, password, and token probabilities;
  # report the most likely kind. Keep these heuristic findings separate so structural
  # output is unchanged.

  @doc "A schema field a model judges a secret is printed in full by inspect/1."
  relation printed_inferred_secret(
             mod: module_name,
             field: symbol,
             kind: symbol,
             permille: number
           )

  rule printed_inferred_secret(mod: mod, field: field, kind: kind, permille: p) do
    model_names_secret(mod: mod, field: field, kind: kind, permille: p)
    not hidden_from_inspect(mod, field)
  end

  # The least confidence, in thousandths, at which the prior's word makes
  # a field a secret. The question's calibration
  # (`Argus.Priors.Questions.Sensitivity`) found the fields that hold one
  # to score above it, and the ones only named for one (a key's id, a
  # public key) below.
  @secret_permille 900

  @doc """
  A schema field the priors' classifier judges a secret with `permille`
  in a thousand, and whose name the table does not name.
  """
  relation model_names_secret(mod: module_name, field: symbol, kind: symbol, permille: number)

  rule model_names_secret(mod: mod, field: field, kind: detail, permille: p) do
    prior_sensitive(
      subject_kind: "schema_field",
      mod: mod,
      name: field,
      kind: "secret",
      detail: detail,
      permille: p
    )

    schema_field(mod: mod, field: field)
    p >= @secret_permille
    not secret_boolean(mod, field)
    not named_for_secret(mod: mod, field: field)
  end

  relation unredacted_secret_inferred(
             mod: module_name,
             field: symbol,
             kind: symbol,
             aware: awareness,
             via: symbol,
             permille: number,
             anchor: module_name
           ),
           prefer: [by: [:mod]]

  output unredacted_secret_inferred

  rule unredacted_secret_inferred(
         mod: mod,
         field: field,
         kind: kind,
         aware: "aware",
         via: via,
         permille: p,
         anchor: anchor
       ) do
    printed_inferred_secret(mod: mod, field: field, kind: kind, permille: p)
    schema_redacts_something(mod)
    hides_via(mod, via)
    schema_anchor(mod, anchor)
  end

  rule unredacted_secret_inferred(
         mod: mod,
         field: field,
         kind: kind,
         aware: "unaware",
         via: via,
         permille: p,
         anchor: anchor
       ),
       tier: 1 do
    printed_inferred_secret(mod: mod, field: field, kind: kind, permille: p)
    hides_via(mod, via)
    schema_anchor(mod, anchor)
  end

  # TLS without peer verification
  #
  # Detect disabled verification and known option lists that omit it. Encryption alone
  # does not authenticate the peer. Missing `verify` uses the library default; Erlang
  # :ssl clients before OTP 26 defaulted to no verification.

  # ── Verification disabled outright ───────────────────────────────

  # Suppress separately built verify_none settings when the module also names
  # verify_peer, treating it as a configurable choice. This is intentionally module-wide.
  # A client's literal connect options are checked independently because another
  # connection's settings cannot change them.

  @doc """
  A TLS setting tells a client to verify nothing, and its module offers no
  verified connection that a choice could put in its place.
  """
  relation unverified_tls(func: func_id, setting: instr_id)

  rule unverified_tls(func, setting) do
    turns_off_verification(setting, func)
    not module_offers_verification(func)
    not server_setting(setting, func)
  end

  # A client's connect whose own options, written into the call, turn
  # verification off: no other setting of the module can replace them.
  rule unverified_tls(func, connect) do
    turns_off_verification(connect, func)
    literal_client_connect(connect, func)
  end

  relation disables_verification(func: func_id, id: instr_id)
  output disables_verification

  rule disables_verification(func, id), do: unverified_tls(func, id)

  @doc "The setting at `setting` in `func` gives `verify: :verify_none`."
  relation turns_off_verification(setting: instr_id, func: func_id)

  rule turns_off_verification(setting, func), do: tls_verification(setting, func, "none")

  @doc "`func`'s module offers a verified connection (module_can_verify)."
  relation module_offers_verification(func: func_id)

  rule module_offers_verification(func) do
    in_module(func, mod)
    module_can_verify(mod)
  end

  @doc "Some function of `mod` sets `verify: :verify_peer`."
  relation module_can_verify(mod: module_name)

  rule module_can_verify(mod) do
    tls_verification(func: func, setting: "peer")
    in_module(func, mod)
  end

  @doc """
  Server-only verify_none settings disable client-certificate requests and are exempt.
  Settings also used by client connects, returned, or stored remain reportable.
  """
  relation server_setting(setting: instr_id, func: func_id)

  rule server_setting(setting, func), do: tls_server_side(setting, func)

  @doc """
  A client :ssl.connect/2,3,4 with literal options. Its verify_none is checked
  independently of other verified connections in the module.
  """
  relation literal_client_connect(connect: instr_id, func: func_id)

  rule literal_client_connect(connect, func) do
    literal_connect(connect, func, api)
    client_connect_api(api)
  end

  relation client_connect_api(api: func_id)

  facts client_connect_api: [
          {{:mfa, ":ssl", "connect", 2}},
          {{:mfa, ":ssl", "connect", 3}},
          {{:mfa, ":ssl", "connect", 4}}
        ]

  @doc "A TLS connect through `api` whose options are a literal list in the call."
  relation literal_connect(connect: instr_id, func: func_id, api: func_id), inline: true

  rule literal_connect(connect, func, api) do
    tls_connect(id: connect, func: func, api: api, options: "literal")
  end

  # Verification defaults
  #
  # Check only literal client-connect option lists. Runtime-built options may enable
  # verification outside the extractor's view. Server-side omission concerns client
  # certificates and is excluded.

  @doc """
  A fully specified TLS option list omits verify. Peer verification then depends on the
  library default; :ssl did not verify by default before OTP 26.
  """
  relation unstated_verification(func: func_id, connect: instr_id, api: func_id)

  rule unstated_verification(func, connect, api) do
    literal_connect(connect, func, api)
    leaves_out_verify(connect, func)
    not server_setting(connect, func)
  end

  relation relies_on_default_verification(func: func_id, id: instr_id, api: func_id)
  output relies_on_default_verification

  rule relies_on_default_verification(func, id, api), do: unstated_verification(func, id, api)

  @doc "The options at `connect` in `func` never mention `verify`."
  relation leaves_out_verify(connect: instr_id, func: func_id), inline: true

  rule leaves_out_verify(connect, func), do: tls_verification(connect, func, "absent")
end
