defmodule Argus.Rules.Analyses.UnsafeInput.HtmlInjection do
  @moduledoc """
  Render assigns carry stored labels as well as reflected request data. Follow
  actual parameter provenance from an exported API, rather than requiring an HTTP
  request source or treating unrelated regex escaping as HTML safety.
  """

  use Herbrand.Rules

  instance html_source = ParamReach

  rule html_source.seed(func, param, id) do
    html_output_site(id: id, func: func, pos: pos)
    call_arg_param(id: id, func: func, arg_pos: pos, param_pos: param)
  end

  relation html_has_external_input(id: symbol), private: true

  rule html_has_external_input(id) do
    html_source.reaches(func: func, target: id)
    outside_api(func)
  end

  relation unescaped_html_from_input(id: instr_id, func: func_id, api: func_id)
  output unescaped_html_from_input

  rule unescaped_html_from_input(id, func, api) do
    html_output_site(id: id, func: func, api: api, pos: pos)
    html_has_external_input(id)
    not html_input_escaped(id, func, pos)
  end
end
