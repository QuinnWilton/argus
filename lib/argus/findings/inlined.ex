defmodule Argus.Findings.Inlined do
  @moduledoc false

  # One finding for one written instruction.
  #
  # The analyses read a straight-line private helper where it is called
  # (`Argus.Pipeline.Forwarders`), so a call written once in a helper is
  # an instruction of each caller, and what turns on its place is decided
  # caller by caller. Where several callers are reported alike for it,
  # that is one flaw in one line of source, not one for each caller:
  # `once/2` keeps the first such finding and makes each other caller a
  # related frame of it.
  #
  # Two findings are of one written instruction when their instructions
  # are the same instruction of the same helper, by the relation
  # `inlined` at depth 0, and alike when their analysis, kind, severity
  # and title are the same. A finding at a caller's own instruction, or
  # one with no instruction, is left as it is.
  #
  # A folded finding is still a finding at each of its callers, and what
  # a configuration leaves out it leaves out caller by caller
  # (`without/2`): ignoring the caller that happened to come first must
  # not hide the others, which nobody looked at.

  alias Argus.Findings
  alias Argus.InstrId

  @typedoc """
  The instructions that are a helper's, by ID: for each, the helper and
  the instruction's index there, as the `inlined` relation's rows of
  depth 0 hold them.
  """
  @type written :: %{optional(String.t()) => {helper :: String.t(), index :: String.t()}}

  @label "the same call, read here at another caller of the helper that makes it"

  @doc "The label of the frame a folded finding becomes."
  @spec label() :: String.t()
  def label, do: @label

  @doc """
  The depth-0 rows of `inlined` (`[instr, helper, idx, depth, at]`, each
  column as the facts hold it) as `t:written/0`.
  """
  @spec written([[String.t()]]) :: written()
  def written(rows) do
    for [instr, helper, index, "0", _at] <- rows, into: %{}, do: {instr, {helper, index}}
  end

  @doc """
  `findings` with those of one written instruction that are alike made
  one: the first stands, in the order given, and each other is a
  related frame of it, after its own.
  """
  @spec once([Findings.finding()], written()) :: [Findings.finding()]
  def once(findings, written) when map_size(written) == 0, do: findings

  def once(findings, written) do
    {kept, _first} =
      Enum.reduce(findings, {[], %{}}, fn finding, {kept, first} ->
        case key(finding, written) do
          nil ->
            {[finding | kept], first}

          key ->
            case first do
              %{^key => position} ->
                {List.update_at(kept, length(kept) - 1 - position, &beside(&1, finding)), first}

              _ ->
                {[finding | kept], Map.put(first, key, length(kept))}
            end
        end
      end)

    Enum.reverse(kept)
  end

  @doc """
  Every place `finding` is reported at: its own, and each caller folded
  into it (`once/2`), as what an `ignore: [findings: ...]` entry is
  matched against.
  """
  @spec places(Findings.finding()) :: [
          %{analysis: atom(), module: module() | nil, mfa: mfa() | nil}
        ]
  def places(%{analysis: analysis} = finding) do
    [
      %{analysis: analysis, module: finding.module, mfa: finding.mfa}
      | for(
          %{label: @label} = frame <- finding.related,
          do: %{analysis: analysis, module: frame.module, mfa: frame.mfa}
        )
    ]
  end

  @doc """
  `located` without the places `left_out?` says to leave out
  (`places/1`), or `nil` when it is left out at every one.

  A folded caller left out loses its frame. The finding's own place
  left out, the first caller that stays takes it: the finding is
  reported there, with the callers after it as its frames. What the
  finding says (its detail, its other frames) is as it was folded, the
  callers being reported alike.
  """
  @spec without(Argus.Located.t(), (map() -> boolean())) :: Argus.Located.t() | nil
  def without(%Argus.Located{finding: finding} = located, left_out?) do
    [own | folded] = places(finding)
    framed = pair(finding.related, located.related)

    {callers, others} = Enum.split_with(framed, fn {frame, _place} -> frame.label == @label end)

    staying =
      callers
      |> Enum.zip(folded)
      |> Enum.reject(fn {_framed, place} -> left_out?.(place) end)
      |> Enum.map(&elem(&1, 0))

    cond do
      not left_out?.(own) and length(staying) == length(callers) ->
        located

      not left_out?.(own) ->
        relate(located, finding, others ++ staying)

      staying == [] ->
        nil

      true ->
        [{frame, place} | rest] = staying

        promoted = %{
          finding
          | module: frame.module,
            mfa: frame.mfa,
            instr: frame.instr,
            to_instr: frame.to_instr,
            to_block: frame.to_block,
            at_source: frame.at_source
        }

        relate(
          %{located | file: place.file, line: place.line, end_line: place.end_line},
          promoted,
          others ++ rest
        )
    end
  end

  # A finding's frames beside their places, which a located finding
  # holds in step; one that holds none (not yet placed) has each nowhere.
  defp pair(frames, places) when length(frames) == length(places), do: Enum.zip(frames, places)
  defp pair(frames, _places), do: Enum.map(frames, &{&1, Argus.Located.nowhere()})

  defp relate(located, finding, framed) do
    {frames, places} = Enum.unzip(framed)
    %{located | finding: %{finding | related: frames}, related: places}
  end

  defp key(%{instr: %InstrId{} = instr} = finding, written) do
    with {helper, index} <- Map.get(written, InstrId.format(instr)) do
      {finding.analysis, finding.kind, finding.severity, finding.title, helper, index}
    end
  end

  defp key(_finding, _written), do: nil

  defp beside(first, other) do
    frame = %{
      label: @label,
      module: other.module,
      mfa: other.mfa,
      instr: other.instr,
      to_instr: nil,
      to_block: nil,
      at_source: other.at_source
    }

    %{first | related: first.related ++ [frame]}
  end
end
