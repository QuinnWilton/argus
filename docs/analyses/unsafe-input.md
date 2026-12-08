# Unsafe input

[Bug-class catalog](../bug-classes.md)

This analysis connects external entry points to operations that can exhaust resources,
execute code, run subprocesses, alter SQL or HTML syntax, or use upload filenames as
filesystem paths.
It also checks whether cryptographic verification results are enforced. A call path is weaker evidence than tracked data flow. Inspect the
proximity and value evidence before interpreting a finding as exploitable input flow.

Recognized entries include Plug/controller requests, selected LiveView and channel
callbacks, Oban jobs, Broadway messages, ThousandIsland socket data and WebSock frames.
A process that opens a raw TCP, UDP or SSL socket in an active mode (not `active:
false`, so the defaults count) takes its peer's bytes in `handle_info/2`, a socket data
entry; so does a module with the `acceptor` behaviour, whose pool accepts the socket
for it. Only designated parameters carry external data. Callback names and behaviours determine
coverage; not every public endpoint, hook or authentication boundary is understood.

## Evidence and severity

`sink_reachable` identifies a request path. `sink_without_request_path` uses the
sink-specific fallback described below.

A sink handed as a capture to a call that runs it on each element of a collection
(`Enum.map(names, &String.to_atom/1)`, `:lists.map(fun erlang:binary_to_term/1, Bins)`)
is a call of the sink there, on the collection's data. A sink whose check reads its
argument's value (a literal command or template) is recognized only where it is called.

A client's `GenServer.call` or `cast` carries its parameters into the handler of that
call's server: the module the call names, or the callback module of the process
points-to resolves its pid to. A message sent to a server's name or pid (`send/2`,
`Process.send/3`) reaches its `handle_info/2` the same way. A message goes to its own
call's or send's server, not to every server the client's function calls.

| Proximity | Evidence | Usual severity |
|---|---|---|
| `flow` | A request parameter contributes to the sink argument. | error |
| `direct` | The sink is in the entry function. | error |
| `rendered` | Template assigns contribute to the converted value. | warning |
| `adjacent` | The entry calls the sink function. | warning |
| `transitive` | A longer call path reaches it. | info |

Code execution and subprocesses stay at least warning regardless of distance. Optional
value-source priors can lower some severities and mark the evidence heuristic; they do
not prove that a value is trusted. Missing flow facts are not evidence of safety.
Wrappers, returned values, higher-order calls and unsupported propagators can reduce a
flow to a path. A route frame does not establish whether authentication protects it.

## Unbounded atom creation

`sink=atom`

Converting arbitrary strings or lists to atoms can exhaust the node's atom table.
Recognized finite sets, literal membership checks, integer ranges and bounded
combinations can suppress the finding. Existing-atom conversions are not creation
sinks. Prefer an explicit mapping when the accepted names are finite.

Bounds must cover every relevant path. Fixed table lookups retain their finite
vocabulary, including every possible fallback. Guard alternatives can retain
correlations between token characters, with deterministic limits that discard a
proof when exhausted. Private helpers inherit finite arguments only when every
direct caller establishes the bound and the helper cannot escape as a function.
Finite return summaries cover every returning branch; unknown returns remain
unbounded. A validator of the module, a function that returns only when its argument
is in a literal set and raises (or never returns) otherwise, bounds that argument past
a call to it, through helpers that call it too; `Enum.each(names, &validate!/1)` bounds
every element of the list for a sink run on each. A check that answers instead of
raising, a validator in another module, a predicate (`Enum.all?/2`) or a set
difference (`MapSet.difference/2` against the allowed set) is not read as one. Numeric equality counts integer and float alternatives separately;
composite numeric equality remains conservative. Cardinalities account for
combinations, and feeding generated atoms
back into the same conversion can defeat an apparent existing-atom bound.
Constructed finite proper lists retain their vocabulary through `Enum.reverse/1`;
cardinality and list-size budgets bound that proof. Protocol dispatch requires
builtin input evidence: a finite custom struct does not make its `Enumerable` or
`String.Chars` implementation independent of external state.

A separate sequence proof carries character alphabets through recursive private
helpers and tuple fields. A later length guard can establish a finite vocabulary
at `list_to_atom/1`. This proof concerns successful character conversion only:
numeric guards alone do not establish a finite set of floating-point values.
Unknown callers, unsupported control flow, and exhausted proof budgets retain
the warning.

Request call paths do not by themselves make configured atoms request-selected.
The existing-atom check follows the argument's provenance; mutable LiveView socket
data remains conservative. Generated parser state, separate fields of configuration
objects, and relationships between grammar actions and token buffers can require
facts beyond these bounds and may still produce warnings.

Without a request path, caller-derived input through a public API is reported at
warning. Runtime callbacks and known internal values are treated differently from
library entry points. So are callbacks the build runs on what a party already running
code in it wrote: an EEx, LiveView tag or Phoenix template engine's, handed a template's
source at compile time; a Mix SCM's, task's or compiler's, handed a dependency's
metadata that its publisher's code is compiled beside; a compiler hook
(`@on_definition`, `@after_compile`, `@after_verify`), handed the module being
compiled; and the hidden helpers such a module's callbacks call. None of them roots the
export reach a code sink is reported from either. An engine's runtime helpers stay
entry points, and so does a documented function that compiles a template (older
LiveView's `TagEngine.compile/2`). Priors may lower this fallback to info. The finding
lists the exports whose callers' argument reaches the conversion.

An option's value is lowered to info, its `source` `option`
(`Argus.Extractors.OptionValues`): the converted string is, on every path, the value of
an option list's `{key, value}` entry the function matches by a literal atom key
(mochiweb's `parse_options([{name, L} | Rest], State)`, erlsom's `getOptions/2`), or
what a lookup in an option list under a literal atom key answers
(`proplists:get_value/2`, `Keyword.get/2`). A map lookup (`Map.get(event, :type)`)
reads any map's field, a decoded message's too, and keeps the warning. A library's
user sets an option as configuration more often than it carries outside data; a caller filling the option from a request is the
same exhaustion, which is why it is still reported. A list of tagged events the
function dispatches on by tag has the same shape and is read the same way. The value
must be read in the converting function itself: an option handed to a helper that
converts it keeps the warning.

The name of an atom that exists, read back into an atom
(`String.to_atom(Atom.to_string(a))`, `list_to_atom(atom_to_list(a))`), is that atom:
the conversion makes none, whoever chose `a`, so it is no sink. A private helper
inherits this from callers that each hand it such a name. A name written as Latin-1
and read as UTF-8 can name another atom and keeps the weaker existing-atom bound
above. Names that reach the conversion as text from elsewhere, such as a function
name parsed out of an ID string, are not recognized.

## Unbounded decompression

`sink=decompression`

Supported zlib APIs can allocate the expanded output before code checks its size.
A small compressed input can therefore consume excessive memory. Bound expansion
while streaming, rather than checking the size only after full decompression.

The detector excludes bounded-chunk APIs, but does not prove that a loop using them
enforces a total output limit. Zip/tar extraction and unmodeled wrappers are outside
this sink list. With no request path, caller-derived data is a warning whether it
comes from a network response or another external source.

An exported decoder is judged by the calls the program makes to it, where it makes
some: when every one hands the decoded parameter a literal (a module attribute built
at compile time, such as an embedded tree's gzipped payload), the bytes are the
program's own and neither decompression nor deserialization is reported. One call with
other bytes, a fun of the decoder handed on, or no call in the program at all keeps
the finding. What the decoded argument is made of is Dependence's answer; a value it
does not see beside the parameter, such as a received message, is a known limit.

## Deserialization

`sink=deserialization`

binary_to_term is classified by its options:

| Safety | Meaning | Severity without a request path |
|---|---|---|
| `unsafe` | No literal safe option. | error |
| `atoms_only` | A literal option list contains safe. | warning |
| `dynamic` | The options cannot be read. | error |

The safe option does not validate an application's expected term shape or exclude
all executable terms. Validate the decoded representation and use a suitable
non-executable decoder when handling untrusted terms. Recognized Plug.Crypto
non-executable/safe decoders are excluded from the term-safety finding. They remain
subject to the separate compressed-allocation check below.

Local recursive validators can clear this warning when their bytecode proves that
only inert scalars, recursively checked list heads and tails, every tuple element,
and map keys and values can be accepted. The accepted verdict must protect the
exact decoded result on every accepted path. Rejected error envelopes can be
forwarded unchanged, but projecting or consuming their rejected payload is not
certified. Unknown exception paths fail the proof. Unsupported validation remains
unknown. A `[:safe]` warning therefore does not
establish that validation is absent or that a decoded function reaches execution.
Review the accepted success payload and the treatment of rejected values separately.

Unlike atom creation, the fallback reports deserialization even without caller-input
evidence. Trusted files and internally stored terms can therefore be reported. The
program's own literals are not (see decompression above). A deserialization reported
without a literal `:safe` covers the call's compressed-ETF allocation too; the
compressed-ETF finding below is left out at that call, and the deserialization finding
says so.
Request-path severity still follows proximity, so a distant request path can have
lower severity than the no-request fallback. This is the current grading behaviour,
not a statement that adding a request path makes decoding safer.

`secret_gated_decode` · **warning**

A `binary_to_term` the function reaches only on the accepting edge of a cryptographic
verification it performs itself is re-ranked below an ungated decode, never dropped:
a signature verify (`:crypto.verify/5,6`, `:public_key.verify/4,5`) tested in an `if`,
a `case` or a comparison, a constant-time compare (`Plug.Crypto.secure_compare/2`,
`:crypto.hash_equals/2`) of a `:crypto.mac` digest the function computes
(through a `Base` encoding too), or such a digest compared for equality with the
supplied one. A constant-time compare of anything else gates nothing: a checksum the
sender computes, or a token checked before decoding another value. The bytes carried a signature only a holder of the secret can
make; the secret's strength, the comparison, and whether the gate covers these exact
bytes remain unproven, unlike an authenticated-payload API's. A gate in another
function, or a decode handed to `Enum.map` as a capture, is not recognized and keeps
the ungated finding.

## A beam's terms and the build's files

`artifact_decode` · **info**

A deserialization no request reaches whose bytes are, on every path, a BEAM file's
chunks or object code (`:beam_lib.chunks/2,3`, `:beam_lib.all_chunks/1`,
`:code.get_object_code/1`), or a file whose path is made of the project's build
directories (`Mix.Project.manifest_path/0` and kin) and literals alone, is reported
here rather than as a deserialization. A beam's literal table, attributes, debug info
and docs legitimately name atoms the node has not made and hold funs, so `:safe`
cannot decode them: the question is whether the analyzed code is trusted, and the
remedy is to analyze untrusted beams in a short-lived VM. A build file is as trusted
as the build, since whoever writes the build directory already runs code through it.

`Argus.Extractors.DecodedOrigin` follows the bytes through the module: structural
instructions, the runtime's pure calls and decompressors, local helpers' returns,
private functions' callers and the closures supported higher-order calls run. A value
from a read, a dependency's call, an unresolved fun, a message or an exception, or a
parameter of a function callers outside the module can run, keeps the deserialization
finding. A request path keeps it too: a beam a request hands in is the request's.

A checksum compared before decoding is not treated as provenance: whoever can write
the bytes can write a matching checksum. Only a keyed check (a MAC or an authenticated
decryption) establishes who wrote them.

## A file at a fixed path

`fixed_file_decode` · the deserialization's own severity

A deserialization no request reaches whose bytes are, on every path, a file read whole
(`File.read/1,2`, `File.read!/1,2`, `:file.read_file/1,2`) at a path made of literals alone
is reported as that, not as a caller's input: erlang_quic's interop client saves a
session ticket to `/tmp/session_ticket.dat` and decodes it on the next run. The
program chooses the file, not what is in it. Its bytes are whoever last wrote the
path, and anyone who can write it, or replace the file between the program's own
write and its read, chooses the term, so the finding keeps the deserialization's
severity and names that risk instead of stepping down as the program's own data. A
path under a directory every local user can write (`/tmp/`, `/var/tmp/`, `/dev/shm/`)
says so. The remedy is a directory only the service's user can write, or a signature
checked before decoding, as well as `[:safe]` and a validated shape.

## Compressed ETF allocation

`compressed_etf_from_input` · **warning**

ETF decoders can expand compressed input before checking the decoded term.
Neither `[:safe]` nor an executable-term rejection wrapper bounds this allocation.
The finding follows caller-derived bytes to a decoder, including supported local
delegates. A cap on compressed input length alone does not establish safety.
Captured and exported delegates retain their own entry points even when their
direct callers reject compressed input.

A check must reject the compressed ETF prefix `<<131, 80, _::binary>>` for the
same bytes before decoding on every path. Supported local predicates can establish
that proof when compressed input cannot produce the result the caller accepts.
Checks after decoding, on another binary, or on only one incoming path do not clear
the finding. Uncompressed input should also have a size cap; this rule specifically
checks the compressed allocation risk.

## Unenforced cryptographic verification

`unchecked_crypto_verification` · **error**

JOSE returns a verification boolean alongside the payload, including when the
signature is invalid. Matching the tuple shape and using the payload does not
enforce that boolean. The detector requires a successful verdict from the same
invocation before the particular payload use on every path.

It distinguishes payload consumption from forwarding a complete result, passing
the verdict and payload together, and raising with the payload. A later use without
the verdict is still checked. Supported OTP boolean-returning verification APIs
are also reported when their results are provably discarded. Unknown result fate
is not treated as proof of discard, and validation inside unknown helpers remains
outside this local result-use model.

## Dynamic code execution

`sink=code`

The sink list includes supported Code and EEx evaluation/compilation APIs (eval and
compile of a string, and eval of a quoted AST). Request-controlled input can execute
with the node's privileges. This check intentionally requires no proven input flow:
reachability from an export keeps the finding, since an evaluator receives its code
through state the trace cannot always follow. Where the trace does reach the source
argument, the finding is the stronger `code_caller_fed` tier ("of a caller's input"),
the same two-tier split the subprocess and decompression sinks use; otherwise it stays
the bare reachable-from-exports case. Literal EEx sources are excluded.

Without a request path, reachability from an export is an error before optional
re-tiering. Code execution never falls below warning through distance, priors or
tooling classification. An administrative endpoint still needs an explicit trust
boundary; the analysis does not model its authorization policy.

## Subprocess execution

`sink=command`

`System.cmd/2,3`, `:os.cmd/1,2` and `System.shell/1,2` run a program on the host,
not code in the node. A call is a finding where data reaches what runs: the program
`System.cmd` runs and the arguments it hands a shell or interpreter, or the whole
command line `:os.cmd` and `System.shell` hand a shell. A literal program that runs
none of its arguments, a fully literal command line, and a shell or interpreter handed
literal arguments on every path (`mix` handed a task that runs no code included) are
no sink.

A shell handed `-c` and a literal script runs nothing the arguments after the script
say, where the script uses them only as double-quoted arguments of programs that do not
run their arguments: `sh -c 'kill -0 "$1"' sh pid` runs `kill`, whatever `pid` holds.
A positional parameter as a command word (`"$@" &`), unquoted, handed to `eval`,
`exec`, `trap`, a shell, an interpreter or a wrapper such as `env` or `xargs`, or a
script with command substitution, a here-document, an alias or a change of `PATH` or
directory, leaves the arguments code.

Without a request path, the finding requires that an exported function's caller hands
in what runs (or a function the program makes a fun of, which runs with whatever its
holder hands it), and is an error: it is a flow, not reachability. A program found on
the PATH or named by configuration, run with literal arguments, is no finding. A
request's flow is an error; a request's path to a subprocess is a warning where
anything reaches what it runs, and no finding where the program and script are made of
literals, the environment and configuration alone.

Option injection into an otherwise literal command (`git "$@"` or `System.cmd("tar",
args)` handed `--to-command`), and `env:` entries such as `LD_PRELOAD`, are not
covered. Port spawns are outside the list.

## Runtime template sources

`runtime_template_evaluation` · **warning**

Content returned by a runtime callback can reach EEx evaluation through supported
same-module helpers. This finding identifies a template trust boundary even without
a modeled web entry. Callback-produced content is not necessarily attacker-controlled.
Literal template source and dynamic binding values are distinct: bindings alone do
not create this finding.

The rules carry literal branch requirements through call arguments. A call passing
`false` to an evaluation flag can therefore exclude a sink guarded by that flag;
an unknown flag cannot. Unknown callback results remain runtime sources, while a
resolved callback returning only literal content does not. Unsupported external
helper returns, nested higher-order evaluation paths and more complex branch
conditions limit coverage.

## SQL construction

`sql_injection` · **error**

The statement argument is separate from bound parameters at known SQL APIs. The
analysis tracks binary and iodata construction, supported same-module returns and
mapping callbacks, retaining each interpolated value's lexical context. Quoted
identifiers, SQL string literals, dollar-quoted blocks and comments have separate
findings and safety requirements.

Generated Ecto Repo `query` and `query!` implementations are recognized as API
boundaries only when they forward the statement unchanged to the adapter.
The analysis checks SQL construction at calls to those wrappers, including
their generated default-argument shims. A similarly named function alone is
not an SQL sink, and a generated function that constructs SQL remains reportable.

Doubling double quotes only protects a surrounding PostgreSQL identifier, and only
at a recognized PostgreSQL boundary. It cannot protect the enclosing dollar delimiter.
A supported generated delimiter is safe only when its selected candidate is absent
from the same wrapped body; the body still needs correct inner identifier quoting.
Query-comment validation must reject both null bytes and `*/` for the same comment
before execution or persistence in supported Postgrex stream options. Merely calling
a predicate, checking another value, or rescuing a rejecting exception and continuing
does not establish this proof.

The symbolic construction walk is bounded and is not a complete SQL parser. Arbitrary
external helper returns, unmodeled database APIs and dynamic query builders can hide
flows. Unknown database dialects do not inherit PostgreSQL-specific escaping proofs.

## Raw HTML

`unescaped_html_from_input` · **warning**

Caller-derived text reaches a supported raw HTML output without a matching escaping
proof. Render assigns include stored user-authored labels as well as request values.
The finding does not establish that every caller supplies attacker-controlled text.

Escaping must apply to the actual emitted bytes. Regex escaping is unrelated to HTML
escaping. Known HTML escaping can protect text content, including supported static
highlighting around escaped text, but does not establish safety in script or attribute
contexts. Phoenix's `html_escape` passes existing `{:safe, value}` tuples through;
its name alone is therefore not a proof that arbitrary input was escaped.

Supported same-module returns and every direct caller of a private helper can
establish a proof for the whole output. A JavaScript string inside a script needs
its exact quote, backslash and newline escaping in the correct order, plus closing
script-tag protection. Separately escaped fragments cannot establish this proof
if their concatenation introduces a closing tag. External renderer names, including
QR/SVG libraries, do not establish safety without a proof of their returned bytes.
Replacing bytes in existing markup can change its parser context, so highlighting
proofs require escaped plain text before adding markup. A custom `String.Chars`
implementation can return a safe tuple despite its specification; only a proven
binary value establishes the binary protocol implementation's identity behavior.

An exported render function can receive arbitrary assigns. One safe event handler
or a default value does not protect a field that caller-provided assigns can
override. Neither configuration field names nor developer-documentation labels
establish a trust boundary.

Computed content types and response bodies returned through unsupported helpers,
as well as collection results from another module, currently limit this rule.
The AshAdmin advisory is covered; the Oaskit and Hexpm XSS advisory shapes are not
claimed covered by this implementation.

## Upload filenames in filesystem paths

`upload_filename_path_traversal` · **error**

The browser supplies an upload entry's `client_name`, independently of the temporary
path created by the server. The analysis follows that exact field from a supported
LiveView upload callback into filesystem paths. Joining it to a trusted directory does
not prevent `..` or embedded separators from selecting another path.

Using `Path.basename` as the final component can clear supported file-leaf operations.
It is not a general containment proof: directory operations, later components or suffixes,
unknown alternatives and symlink behavior require separate reasoning. Server-generated
names avoid trusting the client's filename. Unmodeled upload APIs and forwarding a
callback value to sinks in unsupported helpers limit coverage.

## Children that outlive requests

`unbounded_children_from_request` · **warning**

A request can start children under a supervisor with no recognized finite cap,
without waiting for them to finish, by a path that passes no admission control
the analysis reads. Repeated requests can then accumulate processes.

The finding says what was established and no more: the request reaches the start,
the supervisor sets no `max_children`, the request does not wait the child out,
and on at least one path from the request to the start no admission control of a
kind listed below stands. It does not say that nothing bounds the children: a limit
of a kind the analysis does not evaluate may.

A start is not reported where every path from the request to it passes one of:

| Control | Read as |
|---|---|
| A count compared with a bound | A branch on `<`, `>=`, `>` or `=<` with the start on the side where the count is below the other operand. The count is a `:counters` or `:atomics` cell, an ETS counter updated (`:ets.update_counter/3,4`), a table's size or `:ets.select_count/2`, a supervisor's `count_children/1` or the length of its `which_children/1` (`Task.Supervisor.children/1`), or a `Registry.count*`, directly or through a map key, `length/1` or arithmetic. |
| A semaphore asked | A branch on `Semaphore.acquire/2`, the start where it answered `true`. |
| A pool's worker held | The start inside a fun handed to `:poolboy.transaction/2,3`, `NimblePool.checkout!/3,4`, `Semaphore.call/3` or `:jobs.run/2`, and to nothing else. |
| An admission function's answer | A branch on what a function of the program answered (`:ok`, `true`, a `{:ok, _}` tuple, or any answer but `false` and `nil`), where that function gives the answer only on the admitting side of a count or a semaphore of its own, and every answer it gives is an atom or a tagged tuple. |

The control may be in the function that starts, or around a call on the way
down: each call edge is asked whether every site of it is under one. A control
on one of two paths admits nothing, and neither does one above a loop: a control
admits one pass of what it guards, so a limiter asked once before a start for
each element of a list the request names bounds nothing. The start is then asked
for a control under the loop (a fun the function builds, but for one a pool's
checkout runs, or a function that calls itself).

What a recognized control does not establish: that the count is of the children
this request starts, that the bound it is compared with is finite (a literal that
is no number is refused; a configured value is not read), or that a slot taken is
given back. Not evaluated, and so still reported: a comparison for equality, a
rate limit (it bounds arrivals in a window, not what runs at once), a limiter that
keeps its count in a process's state, an admission function that answers through
a tail call, and a limit enforced outside the program.

Task streams enumerated by the request's own process and starts followed by a
recognized wait for child exit are excluded. Detached enumeration, a timeout or an
early reply can break that lifetime bound. The analysis recognizes selected cap
locations, a DynamicSupervisor's and a Task.Supervisor's spec alike, and a cap a call
reads at start (`max_children: Config.pool_size()`) as one; unread cap options are
unknown, not evidence of no cap. Dynamic supervisor identities can limit the finding.

## Implementation

[Rules](https://github.com/QuinnWilton/argus/blob/main/lib/argus/rules/analyses/unsafe_input.ex) · [Output schema and finding builder](https://github.com/QuinnWilton/argus/blob/main/lib/argus/analyses/unsafe_input.ex).
