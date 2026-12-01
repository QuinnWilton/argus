defmodule Argus.Rules.Analyses.UnsafeInput.Verification do
  @moduledoc """
  JOSE returns a verdict alongside a payload even when signature verification
  fails. OTP's verification APIs return a boolean. These contracts are documented
  by https://jose.hexdocs.pm/JOSE.JWT.html#verify/2,
  https://jose.hexdocs.pm/JOSE.JWS.html#verify/2, and the OTP crypto/public_key APIs.
  called_from_api is unsafe_input's shared export-reach relation.
  """

  use Herbrand.Rules

  relation verification_payload_api(api: func_id), private: true

  facts verification_payload_api: [
          {{:mfa, "JOSE.JWT", "verify", 2}},
          {{:mfa, "JOSE.JWT", "verify_strict", 3}},
          {{:mfa, "JOSE.JWS", "verify", 2}},
          {{:mfa, "JOSE.JWS", "verify_strict", 3}}
        ]

  relation verification_boolean_api(api: func_id), private: true

  facts verification_boolean_api: [
          {{:mfa, ":crypto", "verify", 5}},
          {{:mfa, ":crypto", "verify", 6}},
          {{:mfa, ":public_key", "verify", 4}},
          {{:mfa, ":public_key", "verify", 5}}
        ]

  @doc """
  A payload (or one of its fields) is consumed. Extracting it, checking its shape,
  raising with it, and forwarding the original result do not establish acceptance.
  """
  relation verification_payload_used(id: instr_id, func: func_id, use: instr_id), private: true

  rule verification_payload_used(id, func, use) do
    security_result_use(id: id, func: func, use: use, path: "tuple:1", kind: "value")
  end

  rule verification_payload_used(id, func, use) do
    security_result_use(id: id, func: func, use: use, path: path, kind: "value")
    matches?(path, "^tuple:1/.*")
  end

  @doc """
  Passing both the original verdict and payload to the same operation preserves
  the recipient's ability to enforce the verdict. This says nothing about a later
  operation that consumes the payload alone, or a verdict from another invocation.
  """
  relation verification_verdict_forwarded(id: instr_id, func: func_id, use: instr_id),
    private: true

  rule verification_verdict_forwarded(id, func, use) do
    security_result_use(id: id, func: func, use: use, path: "tuple:0", kind: "value")
  end

  @doc """
  The exact invocation's true verdict is required before this payload use on every
  path. A tuple-arity test, another verification, or a check after use is not enough.
  """
  relation verification_succeeded_before_use(id: instr_id, func: func_id, use: instr_id),
    private: true

  rule verification_succeeded_before_use(id, func, use) do
    security_result_precondition(id: id, func: func, use: use, path: "tuple:0", value: "true")
  end

  # These APIs guarantee tuple element zero is boolean. Excluding false therefore
  # establishes true, including Elixir's `if valid` false/nil select-default shape.
  rule verification_succeeded_before_use(id, func, use) do
    security_result(id, func, api)
    verification_payload_api(api)
    security_result_exclusion(id: id, func: func, use: use, path: "tuple:0", value: "false")
  end

  @doc """
  A live function consumes an unverified payload or definitely discards a scalar
  verification verdict. Scalar results whose fate is unknown remain unreported.
  """
  relation unchecked_crypto_use(
             id: instr_id,
             func: func_id,
             api: func_id,
             use: instr_id,
             kind: symbol
           ),
           private: true

  rule unchecked_crypto_use(id: id, func: func, api: api, use: use, kind: "payload") do
    security_result(id, func, api)
    verification_payload_api(api)
    called_from_api(func)
    verification_payload_used(id, func, use)
    not verification_succeeded_before_use(id, func, use)
    not verification_verdict_forwarded(id, func, use)
  end

  rule unchecked_crypto_use(id: id, func: func, api: api, use: use, kind: "discarded") do
    security_result(id, func, api)
    verification_boolean_api(api)
    called_from_api(func)
    security_result_discarded(id, func, use)
  end

  @doc """
  The finding builder keys on the verification invocation, retaining a concrete
  unprotected use as a secondary source anchor.
  """
  relation unchecked_crypto_verification(
             id: instr_id,
             func: func_id,
             api: func_id,
             use: instr_id,
             kind: symbol
           )

  output unchecked_crypto_verification

  rule unchecked_crypto_verification(id: id, func: func, api: api, use: use, kind: kind) do
    unchecked_crypto_use(id: id, func: func, api: api, use: use, kind: kind)
  end

  # ── Authenticated payloads ─────────────────────────────────────────

  @doc """
  An API whose success payload, element 1 of its `{:ok, payload}` result, holds only
  bytes or a term a holder of the server's key wrote: it is returned only when the
  AEAD tag or the MAC verifies (Plug.Crypto.MessageEncryptor, MessageVerifier,
  Plug.Crypto.verify/decrypt, Phoenix.Token). Element 1 of a failure is an atom
  reason. This says nothing of whether the key holder meant the payload for this use:
  a token minted for one purpose and accepted for another is still the server's.
  """
  relation authenticated_payload_api(api: func_id)

  facts authenticated_payload_api: [
          {{:mfa, "Plug.Crypto.MessageEncryptor", "decrypt", 3}},
          {{:mfa, "Plug.Crypto.MessageEncryptor", "decrypt", 4}},
          {{:mfa, "Plug.Crypto.MessageVerifier", "verify", 2}},
          {{:mfa, "Plug.Crypto", "verify", 3}},
          {{:mfa, "Plug.Crypto", "verify", 4}},
          {{:mfa, "Plug.Crypto", "decrypt", 3}},
          {{:mfa, "Plug.Crypto", "decrypt", 4}},
          {{:mfa, "Phoenix.Token", "verify", 3}},
          {{:mfa, "Phoenix.Token", "verify", 4}},
          {{:mfa, "Phoenix.Token", "decrypt", 3}},
          {{:mfa, "Phoenix.Token", "decrypt", 4}}
        ]

  @doc "The payload's path in the result: element 1, or a field projected out of it."
  relation authenticated_payload_path(path: symbol)

  rule authenticated_payload_path(path) do
    decoded_bytes_value(param: -1, callee: {:function, api}, path: path)
    authenticated_payload_api(api)
    (path = "tuple:1") or matches?(path, "tuple:1/.*")
  end
end
