defmodule Argus.Rules.Clientlib.CryptoTables do
  @moduledoc """
  The calls of a hand-rolled verification, as facts: what the host's
  walk of what a verdict gates reads
  (`Argus.Extractors.VerificationGate`).

  The signature verifications that answer a boolean are
  `verification_boolean_api` (`Argus.Rules.Analyses.UnsafeInput.Verification`),
  which the rules read and the walk reads too. The walk reads its
  tables when argus is compiled, and a fact a package adds does not
  reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both.
  """

  use Herbrand.Rules, library: true

  @doc "A constant-time comparison: a verdict only where what it compares is a MAC's digest."
  relation secure_compare_api(mod: symbol, name: symbol, arity: number)

  facts secure_compare_api: [{"Plug.Crypto", "secure_compare", 2}, {":crypto", "hash_equals", 2}]

  @doc """
  A call that produces a MAC's digest, which an equality check
  compares with the digest supplied: the hand-rolled HMAC gate.
  """
  relation mac_api(mod: symbol, name: symbol, arity: number)

  facts mac_api: [
          {":crypto", "mac", 3},
          {":crypto", "mac", 4},
          {":crypto", "hmac", 3},
          {":crypto", "hmac", 4}
        ]
end
