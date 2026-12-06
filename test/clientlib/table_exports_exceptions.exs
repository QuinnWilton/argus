# The calls a table names that the toolchain running the test may not
# export (test/clientlib/table_exports_test.exs), by reason. A call is
# spelled as the test's failure spells it.
#
# `since` says the toolchain a call first exists on, as
# `elixir: "1.20.0"` or `otp: 29`: on an older one the call may be
# missing, and from that toolchain on it must be exported like any
# other. `until` says the toolchain a call is gone from: a module an
# older compiler wrote still calls it, and argus reads such modules, so
# the row stays though no supported toolchain exports the function.
# Either way the test fails where a call is exported on a toolchain the
# entry says lacks it.
[
  %{
    reason:
      "Elixir 1.20 gave `File.read` and `File.read!` their options. A module an " <>
        "older Elixir compiled calls neither.",
    since: [elixir: "1.20.0"],
    calls: [
      "File.read/2",
      "File.read!/2"
    ]
  },
  %{
    reason:
      "Elixir 1.20 compiles `x in enumerable`, where the right side is no literal " <>
        "list or range, to `Enum.__in__/2`; an older Elixir writes `Enum.member?/2`.",
    since: [elixir: "1.20.0"],
    calls: ["Enum.__in__/2"]
  },
  %{
    reason: "OTP 29 gave `:supervisor` a `stop/1,3` of its own.",
    since: [otp: 29],
    calls: [":supervisor.stop/any"]
  },
  %{
    reason:
      "A derived `Inspect` compiled by Elixir up to 1.18 hands the fields it keeps to " <>
        "`inspect/4`, which 1.19 renamed `inspect_as_struct/4`. A project's dependencies " <>
        "and the corpus hold modules compiled so (sequin, by Elixir 1.18.2): without the " <>
        "rows every field such a module hides is reported as printed (measured: " <>
        "seventeen false `unredacted_secret` findings in the milestone's sequin checkouts).",
    until: [elixir: "1.19.0"],
    calls: [
      "Inspect.Any.inspect/4",
      "Inspect.Map.inspect/4"
    ]
  }
]
