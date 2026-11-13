defmodule Argus.Rules.Analyses.UnsafeInput.EtfAllocation do
  @moduledoc """
  Compressed ETF materializes its entire output before safe/non-executable term
  checks run. Encoded-input size limits do not bound that output. Only a proof
  excluding the compressed prefix of these same bytes clears this finding.
  """

  use Herbrand.Rules

  instance etf_source = ParamReach

  rule etf_source.seed(func, param, id) do
    etf_decode_site(id: id, func: func)
    call_arg_param(id: id, func: func, arg_pos: 0, param_pos: param)
  end

  @doc """
  An exported decoder every call of which the program hands a literal is judged by
  those calls (`literal_fed`, analyses/unsafe_input.dl).
  """
  relation etf_has_external_input(id: symbol)

  rule etf_has_external_input(id) do
    etf_source.reaches(func, q, id)
    etf_outside_param(func, q, p)
    not literal_fed(func, p)
  end

  @doc """
  A parameter of the program's API that caller-derived bytes reach, with its position
  spelled as Dependence spells it.
  """
  relation etf_outside_param(func: func_id, pos: number, param: symbol)

  rule etf_outside_param(f, q, to_string(q)) do
    etf_source.reaches(func: f, pos: q)
    outside_api(f)
  end

  relation compressed_etf_from_input(id: instr_id, func: func_id, api: symbol)
  output compressed_etf_from_input

  rule compressed_etf_from_input(id, func, api) do
    etf_decode_site(id, func, api)
    etf_has_external_input(id)
    not etf_compression_rejected(id, func)
    not unsafe_decode_reported(id)
  end
end
