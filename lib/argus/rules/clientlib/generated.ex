defmodule Argus.Rules.Clientlib.Generated do
  @moduledoc """
  Generated-code classification.
  `macro_written` requires every clause to come from a macro, generation marker, OTP
  header, or parser generator. `macro_generated` identifies the origin from
  first-clause metadata and alone cannot prove the whole function generated.
  `library_written` requires all clauses to come from outside the analyzed program.
  Project macros and analyzed libraries remain program code, where fixes are possible.
  Included by `Argus.Rules.Clientlib.Imports`; consumers trigger the Generated extractor.
  """

  use Herbrand.Rules

  relation library_written(func: func_id)

  rule library_written(f) do
    macro_written(f)
    macro_generated(f, by)
    not program_module(by)
  end

  @doc "A module the analyzed beams define."
  relation program_module(mod: module_name)

  rule program_module(m), do: function_def(mod: m)
end
