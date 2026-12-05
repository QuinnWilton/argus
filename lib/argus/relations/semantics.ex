defmodule Argus.Relations.Semantics do
  @moduledoc false

  # What each BEAM instruction reads, writes and branches to, as facts: the
  # one reading of the instruction set.
  #
  # A *form* is an opcode, or an opcode and a name for the few tests and
  # BIFs that differ from their opcode's default (`sem_named`): the `raise`
  # BIF does not return, and the UTF-8 segment tests write their last
  # argument. Positions are operand positions as `Argus.Transcript.Layout`
  # lays an instruction out. A *mode* picks the items of a list operand:
  # `all` (and a scalar operand is its own one item), `even` and `odd` by
  # the item's index, `last`, and `notlast`.
  #
  # Two instructions are not read by position. `trim N, R` copies
  # `yN..y(N+R-1)` down to `y0..y(R-1)`, so what it reads and writes is
  # computed from its two counts. A `bs_match` holds a list of commands,
  # each reading its fields and, when it extracts (`sem_bs`), writing its
  # last.
  #
  # `Argus.Instr` is generated from these facts when argus is compiled, so
  # host code and rules read the instruction set one way. The rules that
  # derive `def`, `use` and the successor edges from them are in the test
  # suite, held against `Argus.Instr` on real modules.

  use Herbrand.Rules, library: true

  @doc "Every form this table reads. An instruction of no form here is unknown."
  relation sem_form(form: symbol)

  @doc """
  The number of operands an instruction of the form holds, for the forms
  whose instructions all hold the same number. A `test`, `bif` or
  `gc_bif` is printed in several shapes, which the layout tells apart.
  """
  relation sem_width(form: symbol, operands: number)

  @doc "How control leaves a form that does not fall through: `exit` the function, or `stop`."
  relation sem_flow(form: symbol, flow: symbol)

  @doc "An operand position whose registers the form reads."
  relation sem_use(form: symbol, pos: number, mode: symbol)

  @doc "An operand position whose registers the form writes."
  relation sem_def(form: symbol, pos: number, mode: symbol)

  @doc "An operand position holding labels the form may branch to."
  relation sem_target(form: symbol, pos: number, mode: symbol)

  @doc """
  A form that reads its arguments from `x0` up: as many registers as the
  count at `pos`, and `extra` more (the fun of `call_fun`, the module and
  function of `apply`).
  """
  relation sem_args(form: symbol, pos: number, extra: number)

  @doc "An `x` register the form writes that no operand names."
  relation sem_def_x(form: symbol, n: number)

  @doc "An `x` register the form reads that no operand names."
  relation sem_use_x(form: symbol, n: number)

  @doc "The form of an instruction of `op` whose first operand is the bare name `name`."
  relation sem_named(op: symbol, name: symbol, form: symbol)

  @doc "A `bs_match` command: one that extracts a segment into its last field, or a check."
  relation sem_bs(cmd: symbol, role: symbol)

  @doc """
  A comparison of two operands for equality or its negation, exact or
  not: the name of a `test` instruction, or of a guard BIF a `bif`
  instruction names (`role`). A walk that asks what a branch decided
  about a value asks first whether the branch compares it.
  """
  relation sem_equality(role: symbol, name: symbol)

  facts sem_equality: [
          {"test", "is_eq_exact"},
          {"test", "is_ne_exact"},
          {"test", "is_eq"},
          {"test", "is_ne"},
          {"bif", "=="},
          {"bif", "/="},
          {"bif", "=:="},
          {"bif", "=/="}
        ]

  facts sem_form: [
          {"label"},
          {"line"},
          {"executable_line"},
          {"debug_line"},
          {"func_info"},
          {"int_code_end"},
          {"on_load"},
          {"nif_start"},
          {"allocate"},
          {"allocate_heap"},
          {"test_heap"},
          {"deallocate"},
          {"trim"},
          {"init_yregs"},
          {"call"},
          {"call_only"},
          {"call_last"},
          {"call_ext"},
          {"call_ext_only"},
          {"call_ext_last"},
          {"call_fun"},
          {"call_fun2"},
          {"apply"},
          {"apply_last"},
          {"return"},
          {"move"},
          {"fmove"},
          {"fconv"},
          {"swap"},
          {"get_list"},
          {"get_hd"},
          {"get_tl"},
          {"put_list"},
          {"get_tuple_element"},
          {"set_tuple_element"},
          {"put_tuple2"},
          {"update_record"},
          {"put_map_assoc"},
          {"put_map_exact"},
          {"get_map_elements"},
          {"get_record_elements"},
          {"put_record"},
          {"make_fun3"},
          {"jump"},
          {"select_val"},
          {"select_tuple_arity"},
          {"badmatch"},
          {"case_end"},
          {"badrecord"},
          {"try_case_end"},
          {"if_end"},
          {"raw_raise"},
          {"try"},
          {"catch"},
          {"try_end"},
          {"try_case"},
          {"catch_end"},
          {"build_stacktrace"},
          {"send"},
          {"loop_rec"},
          {"loop_rec_end"},
          {"remove_message"},
          {"timeout"},
          {"wait"},
          {"wait_timeout"},
          {"recv_marker_reserve"},
          {"recv_marker_bind"},
          {"recv_marker_clear"},
          {"recv_marker_use"},
          {"bs_start_match4"},
          {"bs_get_tail"},
          {"bs_get_position"},
          {"bs_set_position"},
          {"bs_init_writable"},
          {"bs_create_bin"},
          {"bs_match"},
          {"test"},
          {"test:w"},
          {"bif"},
          {"bif:raise"},
          {"gc_bif"}
        ]

  facts sem_width: [
          {"label", 1},
          {"line", 1},
          {"executable_line", 2},
          {"debug_line", 4},
          {"func_info", 3},
          {"int_code_end", 0},
          {"on_load", 0},
          {"nif_start", 0},
          {"allocate", 2},
          {"allocate_heap", 3},
          {"test_heap", 2},
          {"deallocate", 1},
          {"trim", 2},
          {"init_yregs", 1},
          {"call", 2},
          {"call_only", 2},
          {"call_last", 3},
          {"call_ext", 2},
          {"call_ext_only", 2},
          {"call_ext_last", 3},
          {"call_fun", 1},
          {"call_fun2", 3},
          {"apply", 1},
          {"apply_last", 2},
          {"return", 0},
          {"move", 2},
          {"fmove", 2},
          {"fconv", 2},
          {"swap", 2},
          {"get_list", 3},
          {"get_hd", 2},
          {"get_tl", 2},
          {"put_list", 3},
          {"get_tuple_element", 3},
          {"set_tuple_element", 3},
          {"put_tuple2", 2},
          {"update_record", 5},
          {"put_map_assoc", 5},
          {"put_map_exact", 5},
          {"get_map_elements", 3},
          {"get_record_elements", 3},
          {"put_record", 5},
          {"make_fun3", 5},
          {"jump", 1},
          {"select_val", 3},
          {"select_tuple_arity", 3},
          {"badmatch", 1},
          {"case_end", 1},
          {"badrecord", 1},
          {"try_case_end", 1},
          {"if_end", 0},
          {"raw_raise", 0},
          {"try", 2},
          {"catch", 2},
          {"try_end", 1},
          {"try_case", 1},
          {"catch_end", 1},
          {"build_stacktrace", 0},
          {"send", 0},
          {"loop_rec", 2},
          {"loop_rec_end", 1},
          {"remove_message", 0},
          {"timeout", 0},
          {"wait", 1},
          {"wait_timeout", 2},
          {"recv_marker_reserve", 1},
          {"recv_marker_bind", 2},
          {"recv_marker_clear", 1},
          {"recv_marker_use", 1},
          {"bs_start_match4", 4},
          {"bs_get_tail", 3},
          {"bs_get_position", 3},
          {"bs_set_position", 2},
          {"bs_init_writable", 0},
          {"bs_create_bin", 6},
          {"bs_match", 3}
        ]

  # How control leaves an instruction that does not fall through.
  facts sem_flow: [
          {"func_info", "stop"},
          {"int_code_end", "stop"},
          {"call_only", "exit"},
          {"call_last", "exit"},
          {"call_ext_only", "exit"},
          {"call_ext_last", "exit"},
          {"apply_last", "exit"},
          {"return", "exit"},
          {"bif:raise", "stop"},
          {"jump", "stop"},
          {"select_val", "stop"},
          {"select_tuple_arity", "stop"},
          {"badmatch", "stop"},
          {"case_end", "stop"},
          {"badrecord", "stop"},
          {"try_case_end", "stop"},
          {"if_end", "stop"},
          {"loop_rec_end", "stop"},
          {"wait", "stop"}
        ]

  facts sem_named: [
          {"bif", "raise", "bif:raise"},
          {"test", "bs_get_utf8", "test:w"},
          {"test", "bs_get_utf16", "test:w"},
          {"test", "bs_get_utf32", "test:w"}
        ]

  facts sem_def: [
          {"init_yregs", 0, "all"},
          {"bif", 4, "all"},
          {"bif:raise", 4, "all"},
          {"gc_bif", 4, "all"},
          {"move", 1, "all"},
          {"fmove", 1, "all"},
          {"fconv", 1, "all"},
          {"swap", 0, "all"},
          {"swap", 1, "all"},
          {"get_list", 1, "all"},
          {"get_list", 2, "all"},
          {"get_hd", 1, "all"},
          {"get_tl", 1, "all"},
          {"put_list", 2, "all"},
          {"get_tuple_element", 2, "all"},
          {"put_tuple2", 0, "all"},
          {"update_record", 3, "all"},
          {"put_map_assoc", 2, "all"},
          {"put_map_exact", 2, "all"},
          {"get_map_elements", 2, "odd"},
          {"get_record_elements", 2, "odd"},
          {"put_record", 3, "all"},
          {"make_fun3", 3, "all"},
          {"test", 4, "all"},
          {"test:w", 3, "last"},
          {"try", 0, "all"},
          {"catch", 0, "all"},
          {"loop_rec", 1, "all"},
          {"recv_marker_reserve", 0, "all"},
          {"bs_start_match4", 3, "all"},
          {"bs_get_tail", 1, "all"},
          {"bs_get_position", 1, "all"},
          {"bs_create_bin", 4, "all"}
        ]

  facts sem_use: [
          {"call_fun2", 2, "all"},
          {"bif", 3, "all"},
          {"bif:raise", 3, "all"},
          {"gc_bif", 3, "all"},
          {"move", 0, "all"},
          {"fmove", 0, "all"},
          {"fconv", 0, "all"},
          {"swap", 0, "all"},
          {"swap", 1, "all"},
          {"get_list", 0, "all"},
          {"get_hd", 0, "all"},
          {"get_tl", 0, "all"},
          {"put_list", 0, "all"},
          {"put_list", 1, "all"},
          {"get_tuple_element", 0, "all"},
          {"set_tuple_element", 0, "all"},
          {"set_tuple_element", 1, "all"},
          {"put_tuple2", 1, "all"},
          {"update_record", 2, "all"},
          {"update_record", 4, "all"},
          {"put_map_assoc", 1, "all"},
          {"put_map_assoc", 4, "all"},
          {"put_map_exact", 1, "all"},
          {"put_map_exact", 4, "all"},
          {"get_map_elements", 1, "all"},
          {"get_map_elements", 2, "even"},
          {"get_record_elements", 1, "all"},
          {"get_record_elements", 2, "even"},
          {"put_record", 2, "all"},
          {"put_record", 4, "all"},
          {"make_fun3", 4, "all"},
          {"test", 3, "all"},
          {"test:w", 3, "notlast"},
          {"select_val", 0, "all"},
          {"select_tuple_arity", 0, "all"},
          {"badmatch", 0, "all"},
          {"case_end", 0, "all"},
          {"badrecord", 0, "all"},
          {"try_case_end", 0, "all"},
          {"try_end", 0, "all"},
          {"try_case", 0, "all"},
          {"catch_end", 0, "all"},
          {"wait_timeout", 1, "all"},
          {"recv_marker_bind", 0, "all"},
          {"recv_marker_bind", 1, "all"},
          {"recv_marker_clear", 0, "all"},
          {"recv_marker_use", 0, "all"},
          {"bs_start_match4", 2, "all"},
          {"bs_get_tail", 0, "all"},
          {"bs_get_position", 0, "all"},
          {"bs_set_position", 0, "all"},
          {"bs_set_position", 1, "all"},
          {"bs_create_bin", 5, "all"},
          {"bs_match", 1, "all"}
        ]

  facts sem_target: [
          {"bif", 1, "all"},
          {"bif:raise", 1, "all"},
          {"gc_bif", 1, "all"},
          {"put_map_assoc", 0, "all"},
          {"put_map_exact", 0, "all"},
          {"get_map_elements", 0, "all"},
          {"get_record_elements", 0, "all"},
          {"put_record", 0, "all"},
          {"test", 1, "all"},
          {"test:w", 1, "all"},
          {"jump", 0, "all"},
          {"select_val", 1, "all"},
          {"select_val", 2, "odd"},
          {"select_tuple_arity", 1, "all"},
          {"select_tuple_arity", 2, "odd"},
          {"try", 1, "all"},
          {"catch", 1, "all"},
          {"loop_rec", 0, "all"},
          {"loop_rec_end", 0, "all"},
          {"wait", 0, "all"},
          {"wait_timeout", 0, "all"},
          {"bs_start_match4", 0, "all"},
          {"bs_create_bin", 0, "all"},
          {"bs_match", 0, "all"}
        ]

  # A call's arguments travel in x0..x(arity + extra - 1), the arity an untagged operand.
  facts sem_args: [
          {"call", 0, 0},
          {"call_only", 0, 0},
          {"call_last", 0, 0},
          {"call_ext", 0, 0},
          {"call_ext_only", 0, 0},
          {"call_ext_last", 0, 0},
          {"call_fun", 0, 1},
          {"call_fun2", 1, 0},
          {"apply", 0, 2},
          {"apply_last", 0, 2}
        ]

  facts sem_def_x: [
          {"call", 0},
          {"call_ext", 0},
          {"call_fun", 0},
          {"call_fun2", 0},
          {"apply", 0},
          {"raw_raise", 0},
          {"try_case", 0},
          {"try_case", 1},
          {"try_case", 2},
          {"catch_end", 0},
          {"build_stacktrace", 0},
          {"send", 0},
          {"bs_init_writable", 0}
        ]

  facts sem_use_x: [
          {"return", 0},
          {"raw_raise", 0},
          {"raw_raise", 1},
          {"raw_raise", 2},
          {"catch_end", 0},
          {"build_stacktrace", 0},
          {"send", 0},
          {"send", 1},
          {"bs_init_writable", 0}
        ]

  facts sem_bs: [
          {"integer", "extract"},
          {"binary", "extract"},
          {"float", "extract"},
          {"get_tail", "extract"},
          {"utf8", "extract"},
          {"utf16", "extract"},
          {"utf32", "extract"},
          {"ensure_at_least", "check"},
          {"ensure_exactly", "check"},
          {"skip", "check"},
          {"=:=", "check"}
        ]
end
