defmodule Argus.Rules.Analyses.UnsafeInput.PathTraversal do
  @moduledoc """
  A browser-provided upload filename controls a filesystem path. Joining it to
  a chosen directory does not exclude separators or parent components. The
  extractor's leaf proof is deliberately narrower than generic containment.
  """

  use Herbrand.Rules

  relation upload_filename_path_traversal(
             id: instr_id,
             func: func_id,
             api: func_id,
             source: symbol,
             shape: upload_shape
           )

  output upload_filename_path_traversal

  rule upload_filename_path_traversal(id: id, func: func, api: api, source: source, shape: shape) do
    upload_path_use(id: id, func: func, api: api, source: source, shape: shape)
    called_from_api(func)
    not upload_path_leaf_safe(id, func, source)
  end
end
