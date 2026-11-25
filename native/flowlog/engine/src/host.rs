//! What every engine shares, whatever its program: the relation tables'
//! shape, decoding a fact line into columns, collecting a commit's output
//! deltas, and the server that speaks argus's protocol (`main`). A program
//! is a [`Dataflow`]: a compiled engine's `glue.rs`, generated per program,
//! or the tool's generic engine, which reads the program when it starts.
//!
//! The BEAM opens the engine as a port without stdio (`:nouse_stdio`), so
//! requests arrive on file descriptor 3 and replies leave on 4, each a
//! 4-byte big-endian length and a JSON object. Standard output and error go
//! to the log file named by `--log` (or nowhere), so nothing the runtime
//! prints can be mistaken for a reply.
//!
//! A commit names, for each input relation whose rows changed, a file
//! holding all of its rows (the tab-separated lines argus writes). The
//! engine diffs it against the rows it holds, stages the lines the
//! relation gained and lost, and advances the dataflow by one epoch: only
//! the derivations those lines touch are recomputed. The first commit names
//! every input. Every output a commit changed is written, whole and sorted,
//! into the commit's output directory; the first commit, and one that asks
//! (`"rewrite": true`), writes them all.
//!
//! A commit a relation's `.limitsize` stops is refused (`"kind":
//! "limitsize"`), and has still ended: every loop was cut at a round, and
//! what the engine derived by then is written. The reply's `stopped` names
//! the outputs written, their rows, and each output's standing (`whole`,
//! `prefix`, `bound`, or `withheld`, which is not written): what a reader
//! may conclude from each is the fork's `docs/design/limitsize.md`. The
//! engine takes no commit after it.
//!
//! A `usage` request answers the memory the engine holds now and has held
//! at most (`memory`), which a benchmark reads after a solve.
//!
//! The engine exits as soon as the port closes, whatever it is doing: a
//! reader thread watches the request descriptor, so a BEAM that timed a
//! solve out, died or halted never leaves an engine running.

use std::fs;
use std::fs::File;
use std::io::Read;
use std::io::Write;
use std::os::fd::FromRawFd;
use std::path::Path;
use std::sync::mpsc;
use std::time::Instant;

use flowlog_runtime::limit::Standing;
use rustc_hash::FxHashSet;
use serde_json::Value;
use serde_json::json;

/// A column's type at the engine's boundary: a symbol, one of FlowLog's
/// numeric types, or a 128-bit id. A number is written as Rust writes it,
/// an integer in decimal and a float as [`push_float`] does; an id is
/// written as the decimal number its bits spell.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Column {
    Symbol,
    Int8,
    Int16,
    Int32,
    Int64,
    UInt8,
    UInt16,
    UInt32,
    UInt64,
    Float32,
    Float64,
    Id128,
}

impl Column {
    /// Every column type, in the order of [`Column::name`]'s table.
    pub const ALL: [Column; 12] = [
        Column::Symbol,
        Column::Int8,
        Column::Int16,
        Column::Int32,
        Column::Int64,
        Column::UInt8,
        Column::UInt16,
        Column::UInt32,
        Column::UInt64,
        Column::Float32,
        Column::Float64,
        Column::Id128,
    ];

    /// The type's name in a manifest: FlowLog's own, except `number` for an
    /// `int32`, as argus's schema calls it.
    pub fn name(self) -> &'static str {
        match self {
            Column::Symbol => "symbol",
            Column::Int8 => "int8",
            Column::Int16 => "int16",
            Column::Int32 => "number",
            Column::Int64 => "int64",
            Column::UInt8 => "uint8",
            Column::UInt16 => "uint16",
            Column::UInt32 => "uint32",
            Column::UInt64 => "uint64",
            Column::Float32 => "f32",
            Column::Float64 => "f64",
            Column::Id128 => "id128",
        }
    }

    /// The type named `name` in a manifest.
    pub fn named(name: &str) -> Option<Self> {
        Column::ALL.into_iter().find(|column| column.name() == name)
    }

    /// What a field of this type is, for a row that does not parse.
    fn what(self) -> &'static str {
        match self {
            Column::Symbol => "a symbol",
            Column::Int8 => "an 8-bit integer",
            Column::Int16 => "a 16-bit integer",
            Column::Int32 => "a 32-bit integer",
            Column::Int64 => "a 64-bit integer",
            Column::UInt8 => "an 8-bit unsigned integer",
            Column::UInt16 => "a 16-bit unsigned integer",
            Column::UInt32 => "a 32-bit unsigned integer",
            Column::UInt64 => "a 64-bit unsigned integer",
            Column::Float32 => "a 32-bit float",
            Column::Float64 => "a 64-bit float",
            Column::Id128 => "a 128-bit id",
        }
    }
}

/// An input or output relation: its name, the file argus names it by, and
/// its columns.
pub struct Relation {
    pub name: &'static str,
    pub file: &'static str,
    pub columns: &'static [Column],
}

/// The lines of a facts file: split on newlines, with only the newline
/// ending the last line dropped. An empty line in the middle is a row whose
/// one column is the empty string, as argus writes it (`Argus.Tsv`).
pub fn lines(bytes: &[u8]) -> Vec<&[u8]> {
    if bytes.is_empty() {
        return Vec::new();
    }
    let body = bytes.strip_suffix(b"\n").unwrap_or(bytes);
    body.split(|&b| b == b'\n').collect()
}

// =============================================================================
// A symbol's text in a file
// =============================================================================
//
// A field is the bytes between two tabs and a row the bytes up to a
// newline, so a symbol is written with argus's escapes (`Argus.Tsv`), and
// read back to the text it stands for: a rule then sees the value itself,
// as a string literal in the program holds it, and `cat`, `substr`,
// `strlen` and `match` work on it as they would on any other text.
//
// | character        | written as |
// | ---------------- | ---------- |
// | `\`              | `\\`       |
// | tab              | `\t`       |
// | newline          | `\n`       |
// | carriage return  | `\r`       |
// | a byte not UTF-8 | `\xHH`     |
//
// A symbol is Rust text, and argus's values are any bytes: one that is
// not UTF-8 text is held as a character of its own, U+10FF00 plus the
// byte (U+10FF80 to U+10FFFF), and written back as the byte's escape.
// argus writes a character of that range as its bytes' escapes too, so
// no character read raw is ever held as one; a file that holds one raw is
// refused. Those characters are the last of the last private use plane:
// only a string literal in a program could put one in a symbol, and
// would have it written as a byte.

/// The character a byte that is not UTF-8 text is held as is this plus
/// the byte.
const HELD_BYTES: u32 = 0x10_FF00;

/// The first byte of the UTF-8 of every character from U+100000 on, those
/// bytes are held as among them: a scan for what to escape looks for it.
const PLANE_16: u8 = 0xF4;

/// The byte `c` holds, if it is a held byte's character.
fn held_byte(c: char) -> Option<u8> {
    (c as u32)
        .checked_sub(HELD_BYTES)
        .and_then(|byte| u8::try_from(byte).ok())
        .filter(|&byte| byte >= 0x80)
}

/// The character byte `byte` is held as: an ASCII byte is its own.
fn held(byte: u8) -> char {
    if byte < 0x80 {
        char::from(byte)
    } else {
        char::from_u32(HELD_BYTES + u32::from(byte)).expect("U+10FF80..U+10FFFF are characters")
    }
}

fn hex_digit(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

/// The text the written field `field` stands for, undoing argus's escapes
/// (`Argus.Tsv.unescape/1`): borrowed when there is nothing to undo,
/// as for nearly every field. A backslash before anything argus does not
/// escape stands for itself, as `Argus.Tsv` reads it. Fails on a field
/// that is not UTF-8, or that holds a held byte's character raw.
pub fn unescape(field: &[u8]) -> Result<std::borrow::Cow<'_, str>, &'static str> {
    use std::borrow::Cow;
    let text = std::str::from_utf8(field).map_err(|_| "is not UTF-8")?;
    if !field.iter().any(|&b| b == b'\\' || b == PLANE_16) {
        return Ok(Cow::Borrowed(text));
    }
    if text.chars().any(|c| held_byte(c).is_some()) {
        return Err("holds a character of U+10FF80..U+10FFFF, which argus writes as its bytes");
    }
    let mut value = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find('\\') {
        value.push_str(&rest[..at]);
        let after = &rest.as_bytes()[at + 1..];
        // Each escape's characters are ASCII, so the text resumes on a
        // character boundary.
        let (c, used) = match after {
            [b'\\', ..] => ('\\', 1),
            [b't', ..] => ('\t', 1),
            [b'n', ..] => ('\n', 1),
            [b'r', ..] => ('\r', 1),
            [b'x', high, low, ..] => match (hex_digit(*high), hex_digit(*low)) {
                (Some(high), Some(low)) => (held(high * 16 + low), 3),
                _ => ('\\', 0),
            },
            _ => ('\\', 0),
        };
        value.push(c);
        rest = &rest[at + 1 + used..];
    }
    value.push_str(rest);
    Ok(Cow::Owned(value))
}

/// Appends `symbol` to `line` as argus reads it back
/// (`Argus.Tsv.escape/1`): as it stands unless it holds a character to
/// escape, as nearly no symbol does.
pub fn push_escaped(line: &mut String, symbol: &str) {
    if !symbol
        .bytes()
        .any(|b| matches!(b, b'\\' | b'\t' | b'\n' | b'\r' | PLANE_16))
    {
        line.push_str(symbol);
        return;
    }
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    for c in symbol.chars() {
        match c {
            '\\' => line.push_str("\\\\"),
            '\t' => line.push_str("\\t"),
            '\n' => line.push_str("\\n"),
            '\r' => line.push_str("\\r"),
            c => match held_byte(c) {
                Some(byte) => {
                    line.push_str("\\x");
                    line.push(char::from(HEX[usize::from(byte >> 4)]));
                    line.push(char::from(HEX[usize::from(byte & 0xF)]));
                }
                None => line.push(c),
            },
        }
    }
}

/// Appends `value` to `line` as Rust writes a float, the shortest decimal
/// that reads back as it (`1`, `0.1`, `inf`, `NaN`), except that `-0` is
/// written `0`: the engines hold the two zeros equal, as FlowLog compares
/// them, and the generic engine holds only `0`, so a compiled engine
/// writes the zero it holds as the generic engine would.
pub fn push_float(line: &mut String, value: impl Into<f64> + std::fmt::Display + Copy) {
    use std::fmt::Write as _;
    if value.into() == 0.0 {
        line.push('0');
    } else {
        let _ = write!(line, "{value}");
    }
}

/// The columns of one line, read in order. A symbol is the text between two
/// tabs with argus's escapes undone (`unescape`).
pub struct Fields<'a> {
    relation: &'static Relation,
    line: &'a [u8],
    rest: std::slice::Split<'a, u8, fn(&u8) -> bool>,
    read: usize,
}

impl<'a> Fields<'a> {
    pub fn new(relation: &'static Relation, line: &'a [u8]) -> Result<Self, String> {
        fn tab(b: &u8) -> bool {
            *b == b'\t'
        }
        Ok(Fields {
            relation,
            line,
            rest: line.split(tab as fn(&u8) -> bool),
            read: 0,
        })
    }

    fn next(&mut self) -> Result<&'a [u8], String> {
        let field = self.rest.next().ok_or_else(|| self.arity_error())?;
        self.read += 1;
        Ok(field)
    }

    /// The next column's text, borrowed from the line unless an escape in
    /// it was undone.
    pub fn symbol(&mut self) -> Result<std::borrow::Cow<'a, str>, String> {
        let field = self.next()?;
        unescape(field).map_err(|what| self.error(what))
    }

    /// The next column, a number of the type `column` names, read as
    /// Rust's `str::parse` reads one: an integer as optional sign and
    /// decimal digits, in range; a float as decimal or exponent notation,
    /// `inf` or `NaN`.
    pub fn number<T: std::str::FromStr>(&mut self, column: Column) -> Result<T, String> {
        let field = self.next()?;
        std::str::from_utf8(field)
            .ok()
            .and_then(|text| text.parse::<T>().ok())
            .ok_or_else(|| self.error(&format!("is not {}", column.what())))
    }

    /// Fails unless every column was read: a line with more columns than
    /// its relation is malformed, not truncated.
    pub fn end(&mut self) -> Result<(), String> {
        if self.rest.next().is_some() {
            return Err(self.arity_error());
        }
        Ok(())
    }

    fn arity_error(&self) -> String {
        let found = self.line.split(|&b| b == b'\t').count();
        format!(
            "a `{}` row has {found} columns, but the relation has {}: {}",
            self.relation.name,
            self.relation.columns.len(),
            String::from_utf8_lossy(self.line)
        )
    }

    fn error(&self, what: &str) -> String {
        format!(
            "column {} of a `{}` row {what}: {}",
            self.read,
            self.relation.name,
            String::from_utf8_lossy(self.line)
        )
    }
}

/// What an engine holds of an input: the lines of the file it was last
/// committed from, counted and summed by hash, which any order of the
/// same lines gives. The engine keeps no line itself: a commit that
/// changes the input names that file, checked against this, and the
/// engine diffs the two.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Held {
    lines: usize,
    sum: u128,
}

fn line_hash(line: &[u8]) -> u128 {
    use std::hash::{BuildHasher, Hasher};
    let mut low = rustc_hash::FxBuildHasher.build_hasher();
    low.write(line);
    let mut high = rustc_hash::FxBuildHasher.build_hasher();
    high.write_u64(0x9e37_79b9_7f4a_7c15);
    high.write(line);
    u128::from(high.finish()) << 64 | u128::from(low.finish())
}

impl Held {
    fn of(bytes: &[u8]) -> Self {
        let mut held = Held::default();
        for line in lines(bytes) {
            held.add(line);
        }
        held
    }

    fn add(&mut self, line: &[u8]) {
        self.lines += 1;
        self.sum = self.sum.wrapping_add(line_hash(line));
    }

    fn remove(&mut self, line: &[u8]) {
        self.lines -= 1;
        self.sum = self.sum.wrapping_sub(line_hash(line));
    }
}

/// How an input's file moved: what the engine held of the previous one,
/// what it holds of the fresh one, and the distinct lines the fresh one
/// gained and lost.
struct Diff<'a> {
    previous: Held,
    fresh: Held,
    added: Vec<&'a [u8]>,
    removed: Vec<&'a [u8]>,
}

/// The lines `fresh` gains and loses against `previous`, each once.
///
/// argus writes a relation's file module by module, in a stable order, so
/// an edit moves one stretch of it: the lines both files begin and end
/// with are the same, and only the stretch between is compared, as sets.
/// A line that stretch gains or loses but that the files share elsewhere
/// is neither; one pass over the previous file finds those, and hashes
/// it to check it against what the engine holds.
fn diff<'a>(previous: &'a [u8], fresh: &'a [u8]) -> Diff<'a> {
    let boundary = |bytes: &[u8], at: usize| at == 0 || bytes[at - 1] == b'\n';
    let mut head = previous
        .iter()
        .zip(fresh)
        .take_while(|(a, b)| a == b)
        .count();
    if head == previous.len() && head == fresh.len() {
        let held = Held::of(previous);
        return Diff {
            previous: held,
            fresh: held,
            added: Vec::new(),
            removed: Vec::new(),
        };
    }
    while !boundary(previous, head) {
        head -= 1;
    }
    let room = (previous.len() - head).min(fresh.len() - head);
    let mut tail = previous[head..]
        .iter()
        .rev()
        .zip(fresh[head..].iter().rev())
        .take(room)
        .take_while(|(a, b)| a == b)
        .count();
    while tail > 0
        && !(boundary(previous, previous.len() - tail) && boundary(fresh, fresh.len() - tail))
    {
        tail -= 1;
    }
    let (old_middle, new_middle) = (
        &previous[head..previous.len() - tail],
        &fresh[head..fresh.len() - tail],
    );
    let old_lines: FxHashSet<&[u8]> = lines(old_middle).into_iter().collect();
    let new_lines: FxHashSet<&[u8]> = lines(new_middle).into_iter().collect();
    let mut added: FxHashSet<&[u8]> = new_lines.difference(&old_lines).copied().collect();
    let mut removed: FxHashSet<&[u8]> = old_lines.difference(&new_lines).copied().collect();

    // The previous file whole, hashed; its shared lines, against the
    // stretch's changes.
    let mut held = Held::default();
    let mut at = 0;
    for line in lines(previous) {
        held.add(line);
        let shared = at < head || at >= previous.len() - tail;
        if shared && (!added.is_empty() || !removed.is_empty()) {
            added.remove(line);
            removed.remove(line);
        }
        at += line.len() + 1;
    }
    let mut fresh_held = held;
    for line in lines(old_middle) {
        fresh_held.remove(line);
    }
    for line in lines(new_middle) {
        fresh_held.add(line);
    }
    Diff {
        previous: held,
        fresh: fresh_held,
        added: added.into_iter().collect(),
        removed: removed.into_iter().collect(),
    }
}

/// A commit's output deltas: each output's changed lines with their signed
/// weight, by output index.
pub struct Changes {
    outputs: Vec<Vec<(String, i32)>>,
}

impl Changes {
    pub fn new(outputs: usize) -> Self {
        Changes {
            outputs: vec![Vec::new(); outputs],
        }
    }

    pub fn record(&mut self, output: usize, line: String, diff: i32) {
        if diff != 0 {
            self.outputs[output].push((line, diff));
        }
    }

    pub fn into_outputs(self) -> Vec<Vec<(String, i32)>> {
        self.outputs
    }
}

// =============================================================================
// The server
// =============================================================================

/// The protocol this host speaks; argus refuses an engine that answers
/// `hello` with another. 2: a commit a `.limitsize` stops writes what it
/// derived and says so (`stopped` in its reply), where 1 wrote nothing.
/// 3: a column may be a 128-bit id, written in decimal.
const PROTOCOL: u64 = 3;

/// The largest request argus sends: names and paths, never rows.
const MAX_REQUEST: u32 = 64 * 1024 * 1024;

/// A program's dataflow as the server drives it: its relations, staging
/// one input's lines, and committing what was staged as one epoch.
pub trait Dataflow {
    /// The program digest the engine was made for; `hello` reports it.
    fn digest(&self) -> &str;
    /// The input relations, by the index `stage` takes.
    fn inputs(&self) -> &'static [Relation];
    /// The output relations, by the index `Changes` records.
    fn outputs(&self) -> &'static [Relation];
    /// Starts staging a transaction, dropping anything staged before.
    fn begin(&mut self);
    /// Drops everything staged since `begin`.
    fn abort(&mut self);
    /// Stages `lines` of input `index` as insertions or deletions. Every
    /// line is decoded before any is staged, so a malformed one stages none.
    fn stage(&mut self, index: usize, lines: &[&[u8]], insert: bool) -> Result<(), String>;
    /// Applies what was staged as one epoch, recording each output's
    /// changed lines with their signed weights; or stops at a relation's
    /// `.limitsize`. A stopped epoch has ended, with every loop cut:
    /// `changes` then holds the changes to the outputs the dataflow
    /// still vouches for (none for a withheld one), each with the
    /// standing the stop names, and the dataflow takes no other commit.
    fn commit(&mut self, changes: &mut Changes) -> Result<(), Stopped>;

    /// Called once a request's reply is written and everything it read is
    /// dropped: the engine may idle until the next request.
    fn settle(&mut self) {}
}

/// A commit a relation's `.limitsize` stopped: why, and what each
/// output's rows are worth (`flowlog_runtime::limit::Standing`, and the
/// fork's `docs/design/limitsize.md` for what a reader may conclude).
pub struct Stopped {
    pub refusal: Refusal,
    /// Each output's standing, by output index; empty for a commit
    /// refused after an earlier stop, which changed nothing.
    pub standing: Vec<Standing>,
}

/// Why a dataflow refused a commit: `kind` for argus to act on
/// (`limitsize`: a relation outgrew the limit the program sets it), and
/// a message for a person.
pub struct Refusal {
    pub kind: &'static str,
    pub message: String,
    /// What argus reads of the refusal, beside the message (for
    /// `limitsize`: the relation, its rows, and its limit).
    pub detail: Value,
}

impl Refusal {
    /// `relation` outgrew the `limit` rows its `.limitsize` holds it to,
    /// holding `rows` in the round the engine stopped at: the same
    /// refusal from every engine, generic or compiled.
    pub fn limitsize(relation: &str, rows: i64, limit: i64) -> Self {
        Refusal {
            kind: "limitsize",
            message: format!(
                "{relation} outgrew its limit of {limit} rows (.limitsize), holding {rows}"
            ),
            detail: json!({"relation": relation, "rows": rows, "limit": limit}),
        }
    }
}

/// Runs the server over `args` (the command line after the program
/// name): `--workers N` and `--log PATH`, and the flags `make` takes,
/// given as pairs. `make` builds the dataflow with the worker count; when
/// it fails, every request is answered with its reason, as kind
/// `program`, until the port closes.
pub fn main<D: Dataflow>(
    args: impl Iterator<Item = String>,
    make: impl FnOnce(usize, &[(String, String)]) -> Result<D, String>,
) -> ! {
    let options = Options::parse(args);
    redirect_stdio(options.log.as_deref());

    // SAFETY: the port owns descriptors 3 and 4 for the process's life;
    // nothing else in the process opens them by number.
    let requests = unsafe { File::from_raw_fd(3) };
    let mut replies = unsafe { File::from_raw_fd(4) };

    let (tx, rx) = mpsc::channel::<Vec<u8>>();
    std::thread::spawn(move || read_requests(requests, &tx));

    let mut engine = make(options.workers, &options.extra)
        .map(|dataflow| Engine::new(dataflow, options.workers));
    for request in rx {
        let reply = match (&mut engine, serde_json::from_slice::<Value>(&request)) {
            (Err(reason), _) => failure("program", reason.clone()),
            (Ok(engine), Ok(request)) => engine.handle(&request),
            (Ok(_), Err(error)) => failure("bad_request", format!("request is not JSON: {error}")),
        };
        let body = reply.to_string().into_bytes();
        let Ok(length) = u32::try_from(body.len()) else {
            std::process::exit(3);
        };
        if replies.write_all(&length.to_be_bytes()).is_err()
            || replies.write_all(&body).is_err()
            || replies.flush().is_err()
        {
            std::process::exit(0);
        }
        // The reply is out: the engine settles while the caller reads it.
        if let Ok(engine) = &mut engine {
            engine.dataflow.settle();
        }
    }
    std::process::exit(0)
}

struct Options {
    workers: usize,
    log: Option<String>,
    /// Every other `--flag value`, in order, for the dataflow's maker.
    extra: Vec<(String, String)>,
}

impl Options {
    fn parse(mut args: impl Iterator<Item = String>) -> Self {
        let mut options = Options {
            workers: 1,
            log: None,
            extra: Vec::new(),
        };
        while let Some(arg) = args.next() {
            match (arg.as_str(), args.next()) {
                ("--workers", Some(n)) => {
                    options.workers = n.parse().unwrap_or(1).max(1);
                }
                ("--log", Some(path)) => options.log = Some(path),
                (flag, Some(value)) if flag.starts_with("--") => {
                    options.extra.push((flag.to_string(), value));
                }
                _ => {
                    eprintln!("usage: engine [--workers N] [--log PATH] [--FLAG VALUE ...]");
                    std::process::exit(2);
                }
            }
        }
        options
    }
}

/// Points standard output and error at the log file, or at /dev/null.
fn redirect_stdio(log: Option<&str>) {
    let target = log
        .and_then(|path| {
            fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(path)
                .ok()
        })
        .or_else(|| fs::OpenOptions::new().write(true).open("/dev/null").ok());
    if let Some(file) = target {
        use std::os::fd::AsRawFd;
        // SAFETY: dup2 onto the standard descriptors; `file` stays open
        // until both are duplicated.
        unsafe {
            libc::dup2(file.as_raw_fd(), 1);
            libc::dup2(file.as_raw_fd(), 2);
        }
    }
}

/// Forwards each request frame to the main thread, and ends the process
/// when the port closes: at end of file, or a read error.
fn read_requests(mut requests: File, tx: &mpsc::Sender<Vec<u8>>) {
    loop {
        let mut header = [0u8; 4];
        if requests.read_exact(&mut header).is_err() {
            std::process::exit(0);
        }
        let length = u32::from_be_bytes(header);
        if length > MAX_REQUEST {
            std::process::exit(3);
        }
        let mut body = vec![0u8; length as usize];
        if requests.read_exact(&mut body).is_err() || tx.send(body).is_err() {
            std::process::exit(0);
        }
    }
}

/// The physical memory this process holds now and has held at most, in
/// bytes: on macOS its footprint (the pages it alone holds, what `vmmap`
/// and Activity Monitor report; its resident set also counts pages
/// mimalloc gave back that the system has not yet taken), elsewhere its
/// resident set.
#[cfg(target_os = "macos")]
fn memory() -> Option<(u64, u64)> {
    let mut info: libc::rusage_info_v4 = unsafe { std::mem::zeroed() };
    let buffer = (&mut info as *mut libc::rusage_info_v4).cast();
    let status = unsafe { libc::proc_pid_rusage(libc::getpid(), libc::RUSAGE_INFO_V4, buffer) };
    (status == 0).then_some((info.ri_phys_footprint, info.ri_lifetime_max_phys_footprint))
}

#[cfg(not(target_os = "macos"))]
fn memory() -> Option<(u64, u64)> {
    // One snapshot, so the peak is never below the resident set: the
    // kernel takes VmHWM as at least VmRSS, where `ru_maxrss` read before
    // another file could fall behind the pages that read itself took.
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    let kilobytes = |field: &str| -> Option<u64> {
        let rest = status.lines().find_map(|line| line.strip_prefix(field))?;
        rest.trim().strip_suffix("kB")?.trim().parse::<u64>().ok()
    };
    Some((kilobytes("VmRSS:")? * 1024, kilobytes("VmHWM:")? * 1024))
}

fn failure(kind: &str, message: String) -> Value {
    json!({"ok": false, "kind": kind, "message": message})
}

struct Engine<D: Dataflow> {
    dataflow: D,
    workers: usize,
    epoch: u64,
    /// Each input's rows as the engine holds them, by `self.dataflow.inputs()`
    /// index; `None` before the first commit loads it.
    inputs: Vec<Option<Held>>,
    /// Each output's rows, by `self.dataflow.outputs()` index.
    outputs: Vec<FxHashSet<String>>,
    /// Why a commit was stopped, after which none is taken.
    poisoned: Option<String>,
    /// What the reply to the commit just refused holds beside its kind
    /// and message: a refusal's `detail`, and a stop's `stopped`.
    refused: Option<serde_json::Map<String, Value>>,
}

impl<D: Dataflow> Engine<D> {
    fn new(dataflow: D, workers: usize) -> Self {
        let (inputs, outputs) = (dataflow.inputs().len(), dataflow.outputs().len());
        Engine {
            dataflow,
            workers,
            epoch: 0,
            inputs: vec![None; inputs],
            outputs: vec![FxHashSet::default(); outputs],
            poisoned: None,
            refused: None,
        }
    }

    fn handle(&mut self, request: &Value) -> Value {
        match request.get("op").and_then(Value::as_str) {
            Some("hello") => self.hello(),
            Some("usage") => match memory() {
                Some((bytes, peak_bytes)) => {
                    json!({"ok": true, "bytes": bytes, "peak_bytes": peak_bytes})
                }
                None => failure(
                    "unsupported",
                    "this platform reports no process memory".to_string(),
                ),
            },
            Some("commit") => match self.commit(request) {
                Ok(reply) => reply,
                Err((kind, message)) => {
                    let mut reply = failure(kind, message);
                    for (field, value) in self.refused.take().unwrap_or_default() {
                        reply[field] = value;
                    }
                    reply
                }
            },
            Some(other) => failure("bad_request", format!("unknown op `{other}`")),
            None => failure("bad_request", "request has no `op`".to_string()),
        }
    }

    fn hello(&self) -> Value {
        let describe = |relations: &[Relation]| {
            relations
                .iter()
                .map(|r| {
                    json!({
                        "name": r.name,
                        "file": r.file,
                        "columns": r.columns.iter().map(|c| c.name()).collect::<Vec<_>>(),
                    })
                })
                .collect::<Vec<_>>()
        };
        json!({
            "ok": true,
            "protocol": PROTOCOL,
            "digest": self.dataflow.digest(),
            "workers": self.workers,
            "epoch": self.epoch,
            "inputs": describe(self.dataflow.inputs()),
            "outputs": describe(self.dataflow.outputs()),
        })
    }

    fn commit(&mut self, request: &Value) -> Result<Value, (&'static str, String)> {
        if let Some(reason) = &self.poisoned {
            return Err((
                "poisoned",
                format!("an earlier commit was stopped ({reason}); start another engine"),
            ));
        }
        let started = Instant::now();
        let out_dir = request
            .get("out")
            .and_then(Value::as_str)
            .ok_or(("bad_request", "commit has no `out` directory".to_string()))?;
        // Every output is written, changed or not: the caller lost the files
        // an earlier commit wrote.
        let rewrite = request
            .get("rewrite")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let named = request
            .get("inputs")
            .and_then(Value::as_object)
            .ok_or(("bad_request", "commit has no `inputs` object".to_string()))?;

        // Which input each named file replaces, all checked before any is
        // read: an unknown relation, or a first commit missing one, fails
        // the commit whole. An input the engine holds is named with the
        // file it was last committed from (`previous`), to diff against.
        let mut replaced: Vec<(usize, &str, Option<&str>)> = Vec::with_capacity(named.len());
        for (name, entry) in named {
            let index = self
                .dataflow
                .inputs()
                .iter()
                .position(|r| r.name == name)
                .ok_or_else(|| {
                    (
                        "unknown_relation",
                        format!("the program has no input `{name}`"),
                    )
                })?;
            let (path, previous) = match entry {
                Value::String(path) => (path.as_str(), None),
                Value::Object(entry) => (
                    entry
                        .get("path")
                        .and_then(Value::as_str)
                        .ok_or_else(|| ("bad_request", format!("input `{name}` names no file")))?,
                    entry.get("previous").and_then(Value::as_str),
                ),
                _ => return Err(("bad_request", format!("input `{name}` names no file"))),
            };
            match (self.inputs[index].is_some(), previous) {
                (true, None) => {
                    return Err((
                        "bad_request",
                        format!(
                            "the engine holds input `{name}`: name the file it was last \
                             committed from (`previous`)"
                        ),
                    ));
                }
                (false, Some(_)) => {
                    return Err((
                        "bad_request",
                        format!("the engine holds no `{name}` to diff a `previous` file against"),
                    ));
                }
                _ => {}
            }
            replaced.push((index, path, previous));
        }
        let missing: Vec<&str> = self
            .dataflow
            .inputs()
            .iter()
            .enumerate()
            .filter(|(i, _)| self.inputs[*i].is_none() && !replaced.iter().any(|(r, _, _)| r == i))
            .map(|(_, r)| r.name)
            .collect();
        if !missing.is_empty() {
            return Err((
                "missing_inputs",
                format!(
                    "the first commit must load every input; missing: {}",
                    missing.join(", ")
                ),
            ));
        }

        let read = |path: &str| {
            fs::read(path).map_err(|e| ("read_failed", format!("cannot read {path}: {e}")))
        };
        let contents: Vec<(usize, Vec<u8>, Option<Vec<u8>>)> = replaced
            .iter()
            .map(|&(index, path, previous)| {
                Ok((index, read(path)?, previous.map(read).transpose()?))
            })
            .collect::<Result<_, (&'static str, String)>>()?;

        let read_done = Instant::now();
        let first = self.epoch == 0;
        let mut staged = false;
        let mut counts = serde_json::Map::new();
        // What each replaced input holds afterwards, recorded only once the
        // commit succeeded.
        let mut holds: Vec<(usize, Held)> = Vec::with_capacity(contents.len());
        // Each input's change: against its `previous` file, checked against
        // what the engine holds, or every line of a first load.
        let mut diffs: Vec<Diff<'_>> = Vec::with_capacity(contents.len());
        for (index, bytes, previous) in &contents {
            let diff = match previous {
                Some(previous) => {
                    let diff = diff(previous, bytes);
                    if Some(diff.previous) != self.inputs[*index] {
                        return Err((
                            "stale_previous",
                            format!(
                                "input `{}`: the `previous` file is not what the engine holds",
                                self.dataflow.inputs()[*index].name
                            ),
                        ));
                    }
                    diff
                }
                None => {
                    let fresh: FxHashSet<&[u8]> = lines(bytes).into_iter().collect();
                    Diff {
                        previous: Held::default(),
                        fresh: Held::of(bytes),
                        added: fresh.into_iter().collect(),
                        removed: Vec::new(),
                    }
                }
            };
            diffs.push(diff);
        }
        self.dataflow.begin();
        for (
            (index, _, _),
            Diff {
                fresh,
                added,
                removed,
                ..
            },
        ) in contents.iter().zip(diffs)
        {
            let stage = |dataflow: &mut D, lines: &[&[u8]], insert| {
                if lines.is_empty() {
                    return Ok(());
                }
                dataflow.stage(*index, lines, insert)
            };
            if let Err(message) = stage(&mut self.dataflow, &added, true)
                .and_then(|()| stage(&mut self.dataflow, &removed, false))
            {
                self.dataflow.abort();
                return Err(("bad_row", message));
            }
            staged |= !added.is_empty() || !removed.is_empty();
            counts.insert(
                self.dataflow.inputs()[*index].name.to_string(),
                json!({"rows": fresh.lines, "added": added.len(), "removed": removed.len()}),
            );
            holds.push((*index, fresh));
        }

        let staged_done = Instant::now();
        let mut changes = Changes::new(self.dataflow.outputs().len());
        if staged || first {
            if let Err(stopped) = self.dataflow.commit(&mut changes) {
                return Err(self.stopped(stopped, changes, Path::new(out_dir)));
            }
            self.epoch += 1;
        } else {
            self.dataflow.abort();
        }
        let dataflow_done = Instant::now();
        for (index, held) in holds {
            self.inputs[index] = Some(held);
        }

        let mut written = Vec::new();
        for (index, delta) in changes.into_outputs().into_iter().enumerate() {
            let rows = &mut self.outputs[index];
            apply(rows, &delta);
            if first || rewrite || !delta.is_empty() {
                let file = self.dataflow.outputs()[index].file;
                write_output(&Path::new(out_dir).join(file), rows)
                    .map_err(|e| ("write_failed", format!("cannot write {file}: {e}")))?;
                written.push(file);
            }
        }

        let sizes: serde_json::Map<String, Value> = self
            .dataflow
            .outputs()
            .iter()
            .zip(&self.outputs)
            .map(|(r, rows)| (r.file.to_string(), json!(rows.len())))
            .collect();
        Ok(json!({
            "ok": true,
            "epoch": self.epoch,
            "written": written,
            "sizes": sizes,
            "inputs": counts,
            "micros": {
                "read": micros(read_done - started),
                "diff": micros(staged_done - read_done),
                "dataflow": micros(dataflow_done - staged_done),
                "total": micros(started.elapsed()),
            },
        }))
    }
}

impl<D: Dataflow> Engine<D> {
    /// Ends a commit the dataflow stopped at a `.limitsize`: the engine
    /// takes no other, and the reply's kind and message are returned,
    /// with what else it holds left in `self.refused`.
    ///
    /// Every output the stop still vouches for is written whole, as it
    /// stands after `changes`, and the reply names each with its rows and
    /// its standing (`stopped`). A withheld output's file is removed from
    /// `out`: one an earlier commit wrote there is not this commit's. The
    /// inputs staged are not recorded as held and the epoch does not
    /// advance, since the dataflow holds the fixpoint of no input.
    fn stopped(
        &mut self,
        stopped: Stopped,
        changes: Changes,
        out: &Path,
    ) -> (&'static str, String) {
        let Stopped { refusal, standing } = stopped;
        self.poisoned = Some(refusal.message.clone());
        let mut reply = serde_json::Map::new();
        reply.insert("detail".to_string(), refusal.detail);
        // A commit refused after an earlier stop changed nothing, and
        // names no standing: nothing is written for it.
        if standing.is_empty() {
            self.refused = Some(reply);
            return (refusal.kind, refusal.message);
        }

        let mut written = Vec::new();
        let mut sizes = serde_json::Map::new();
        let mut standings = serde_json::Map::new();
        for (index, delta) in changes.into_outputs().into_iter().enumerate() {
            let file = self.dataflow.outputs()[index].file;
            let path = out.join(file);
            standings.insert(file.to_string(), json!(standing[index].to_string()));
            if standing[index] == Standing::Withheld {
                if let Err(error) = fs::remove_file(&path)
                    && error.kind() != std::io::ErrorKind::NotFound
                {
                    return ("write_failed", format!("cannot remove {file}: {error}"));
                }
                continue;
            }
            let rows = &mut self.outputs[index];
            apply(rows, &delta);
            if let Err(error) = write_output(&path, rows) {
                return ("write_failed", format!("cannot write {file}: {error}"));
            }
            sizes.insert(file.to_string(), json!(rows.len()));
            written.push(file);
        }
        reply.insert(
            "stopped".to_string(),
            json!({"written": written, "sizes": sizes, "standing": standings}),
        );
        self.refused = Some(reply);
        (refusal.kind, refusal.message)
    }
}

/// `rows` after a commit's changes to them.
fn apply(rows: &mut FxHashSet<String>, delta: &[(String, i32)]) {
    for (line, diff) in delta {
        if *diff > 0 {
            rows.insert(line.clone());
        } else if *diff < 0 {
            rows.remove(line);
        }
    }
}

fn micros(duration: std::time::Duration) -> u64 {
    u64::try_from(duration.as_micros()).unwrap_or(u64::MAX)
}

/// An output's rows, sorted by their bytes and each ended by a newline: a
/// function of the relation alone, so its digest is too.
fn write_output(path: &Path, rows: &FxHashSet<String>) -> std::io::Result<()> {
    let mut sorted: Vec<&str> = rows.iter().map(String::as_str).collect();
    sorted.sort_unstable();
    let mut file = std::io::BufWriter::new(File::create(path)?);
    for row in sorted {
        file.write_all(row.as_bytes())?;
        file.write_all(b"\n")?;
    }
    file.flush()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A small deterministic generator: xorshift.
    struct Rng(u64);

    impl Rng {
        fn next(&mut self, bound: u64) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0 % bound
        }
    }

    fn file(lines: &[String], trailing: bool) -> Vec<u8> {
        let mut bytes = lines.join("\n").into_bytes();
        if trailing && !lines.is_empty() {
            bytes.push(b'\n');
        }
        bytes
    }

    #[test]
    fn a_diff_is_the_two_files_difference_as_sets() {
        let mut rng = Rng(0x2545_f491_4f6c_dd1d);
        for _ in 0..4000 {
            // Few distinct lines, so that duplicates and lines shared with
            // the unchanged stretches are common.
            let line = |rng: &mut Rng| format!("r{}\t{}", rng.next(6), rng.next(3));
            let previous: Vec<String> = (0..rng.next(12)).map(|_| line(&mut rng)).collect();
            let mut fresh = previous.clone();
            for _ in 0..rng.next(4) {
                match rng.next(3) {
                    0 if !fresh.is_empty() => {
                        let at = rng.next(fresh.len() as u64) as usize;
                        fresh.remove(at);
                    }
                    1 => {
                        let at = rng.next(fresh.len() as u64 + 1) as usize;
                        fresh.insert(at, line(&mut rng));
                    }
                    _ if !fresh.is_empty() => {
                        let at = rng.next(fresh.len() as u64) as usize;
                        fresh[at] = line(&mut rng);
                    }
                    _ => {}
                }
            }
            let (a, b) = (rng.next(2) == 0, rng.next(2) == 0);
            let (old_bytes, new_bytes) = (file(&previous, a), file(&fresh, b));
            let d = diff(&old_bytes, &new_bytes);

            let old_set: FxHashSet<&[u8]> = lines(&old_bytes).into_iter().collect();
            let new_set: FxHashSet<&[u8]> = lines(&new_bytes).into_iter().collect();
            let added: FxHashSet<&[u8]> = d.added.iter().copied().collect();
            let removed: FxHashSet<&[u8]> = d.removed.iter().copied().collect();
            let want_added: FxHashSet<&[u8]> = new_set.difference(&old_set).copied().collect();
            let want_removed: FxHashSet<&[u8]> = old_set.difference(&new_set).copied().collect();
            assert_eq!(added, want_added, "{previous:?} -> {fresh:?}");
            assert_eq!(removed, want_removed, "{previous:?} -> {fresh:?}");
            assert_eq!(added.len(), d.added.len(), "each line added once");
            assert_eq!(removed.len(), d.removed.len(), "each line removed once");
            assert_eq!(d.previous, Held::of(&old_bytes));
            assert_eq!(d.fresh, Held::of(&new_bytes));
        }
    }

    #[test]
    fn what_an_engine_holds_does_not_depend_on_the_lines_order() {
        assert_eq!(Held::of(b"a\nb\nc\n"), Held::of(b"c\na\nb"));
        assert_ne!(Held::of(b"a\nb\n"), Held::of(b"a\nc\n"));
        assert_ne!(Held::of(b"a\n"), Held::of(b"a\na\n"));
    }

    fn escaped(symbol: &str) -> String {
        let mut line = String::new();
        push_escaped(&mut line, symbol);
        line
    }

    /// A field as argus writes `value` (`Argus.Tsv.escape/1`): its text
    /// escaped, and each byte that is not text, or that is of a held
    /// byte's character, as `\xHH`.
    fn argus_escape(value: &[u8]) -> String {
        let mut field = String::new();
        let byte = |field: &mut String, b: u8| field.push_str(&format!("\\x{b:02X}"));
        for chunk in value.utf8_chunks() {
            for c in chunk.valid().chars() {
                match c {
                    '\\' => field.push_str("\\\\"),
                    '\t' => field.push_str("\\t"),
                    '\n' => field.push_str("\\n"),
                    '\r' => field.push_str("\\r"),
                    c if held_byte(c).is_some() => {
                        for b in c.to_string().bytes() {
                            byte(&mut field, b);
                        }
                    }
                    c => field.push(c),
                }
            }
            for &b in chunk.invalid() {
                byte(&mut field, b);
            }
        }
        field
    }

    /// Text drawn to hit every escape often, and the characters bytes are
    /// held as at either end of their range.
    fn text(rng: &mut Rng) -> String {
        const PIECES: &[&str] = &[
            "a",
            "\\",
            "\t",
            "\n",
            "\r",
            "t",
            "x",
            "xF",
            "F",
            "0",
            "\\t",
            "\\x",
            "é",
            "😀",
            "\u{10FF7F}",
            "\u{10FF80}",
            "\u{10FFFF}",
            "\u{100000}",
        ];
        (0..rng.next(10))
            .map(|_| PIECES[rng.next(PIECES.len() as u64) as usize])
            .collect()
    }

    /// Bytes drawn to hit invalid UTF-8, a held byte's character's
    /// encoding (F4 8F BE/BF ..), and the escapes, often.
    fn bytes(rng: &mut Rng) -> Vec<u8> {
        const BYTES: &[u8] = b"a\\\t\n\rtxF0\x80\xbe\xbf\x8f\xf4\xff\xc3\xa9";
        (0..rng.next(12))
            .map(|_| BYTES[rng.next(BYTES.len() as u64) as usize])
            .collect()
    }

    #[test]
    fn any_text_reads_back_as_it_was_written() {
        let mut rng = Rng(0x9e37_79b9_7f4a_7c15);
        for _ in 0..20_000 {
            let value = text(&mut rng);
            let field = escaped(&value);
            assert!(
                !field.contains(['\t', '\n', '\r']),
                "{value:?} is written {field:?}"
            );
            assert_eq!(unescape(field.as_bytes()).as_deref(), Ok(value.as_str()));
        }
    }

    #[test]
    fn any_field_argus_writes_is_written_back_the_same() {
        let mut rng = Rng(0x2545_f491_4f6c_dd1d);
        for _ in 0..20_000 {
            let value = bytes(&mut rng);
            let field = argus_escape(&value);
            let read = unescape(field.as_bytes()).expect("argus writes a readable field");
            assert_eq!(escaped(&read), field, "{value:?}");
        }
    }

    #[test]
    fn a_value_reads_as_the_text_it_stands_for() {
        let read = |field: &[u8]| unescape(field).map(|text| text.into_owned());
        assert_eq!(read(b"a\\tb\\nc\\rd\\\\e"), Ok("a\tb\nc\rd\\e".to_string()));
        assert_eq!(read(b"\\\\t"), Ok("\\t".to_string()));
        assert_eq!(read(b"\\x41\\xFF"), Ok("A\u{10FFFF}".to_string()));
        // A backslash before anything argus does not escape is itself.
        assert_eq!(read(b"\\q\\x4\\xff\\"), Ok("\\q\\x4\\xff\\".to_string()));
        assert!(read(b"a\xffb").is_err());
        assert!(read("\u{10FF80}".as_bytes()).is_err());
        // Below the held bytes' characters, a character is text.
        assert_eq!(read("\u{10FF7F}".as_bytes()), Ok("\u{10FF7F}".to_string()));
    }

    #[test]
    fn a_field_with_nothing_to_undo_is_borrowed_and_written_as_it_is() {
        let field = "Elixir.Foo:bar/2#17 é 😀";
        assert!(matches!(
            unescape(field.as_bytes()),
            Ok(std::borrow::Cow::Borrowed(_))
        ));
        assert_eq!(escaped(field), field);
        assert_eq!(escaped("a\tb\\\u{10FF80}"), "a\\tb\\\\\\x80");
    }

    /// A dataflow of one input and three outputs whose second commit is
    /// stopped: its first two outputs gain a row, and each output has the
    /// standing it is given.
    struct Halting {
        commits: usize,
        standing: Vec<Standing>,
    }

    const HALTING_INPUTS: &[Relation] = &[Relation {
        name: "edge",
        file: "edge.facts",
        columns: &[Column::Symbol],
    }];

    const HALTING_OUTPUTS: &[Relation] = &[
        Relation {
            name: "reach",
            file: "reach.csv",
            columns: &[Column::Symbol],
        },
        Relation {
            name: "total",
            file: "total.csv",
            columns: &[Column::Symbol],
        },
        Relation {
            name: "seen",
            file: "seen.csv",
            columns: &[Column::Symbol],
        },
    ];

    impl Dataflow for Halting {
        fn digest(&self) -> &str {
            "halting"
        }
        fn inputs(&self) -> &'static [Relation] {
            HALTING_INPUTS
        }
        fn outputs(&self) -> &'static [Relation] {
            HALTING_OUTPUTS
        }
        fn begin(&mut self) {}
        fn abort(&mut self) {}
        fn stage(&mut self, _index: usize, _lines: &[&[u8]], _insert: bool) -> Result<(), String> {
            Ok(())
        }
        fn commit(&mut self, changes: &mut Changes) -> Result<(), Stopped> {
            self.commits += 1;
            changes.record(0, format!("r{}", self.commits), 1);
            changes.record(1, format!("t{}", self.commits), 1);
            if self.commits < 2 {
                return Ok(());
            }
            Err(Stopped {
                refusal: Refusal::limitsize("reach", 2, 1),
                standing: self.standing.clone(),
            })
        }
    }

    #[test]
    fn a_stopped_commit_writes_what_stands_and_takes_no_other() {
        let dir = std::env::temp_dir().join(format!("argus-host-stop-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).expect("a scratch directory");
        let path = |name: &str| dir.join(name);
        let commit = |engine: &mut Engine<Halting>, edges: &str, previous: Option<&str>| {
            let file = path(&format!("edge-{}.facts", edges.len()));
            fs::write(&file, edges).expect("an input file");
            let input = match previous {
                None => json!(file),
                Some(previous) => json!({"path": file, "previous": path(previous)}),
            };
            engine.handle(&json!({"op": "commit", "out": dir, "inputs": {"edge": input}}))
        };

        let mut engine = Engine::new(
            Halting {
                commits: 0,
                standing: vec![Standing::Prefix, Standing::Withheld, Standing::Whole],
            },
            1,
        );
        let first = commit(&mut engine, "a\n", None);
        assert_eq!(first["ok"], json!(true), "{first}");
        assert_eq!(
            fs::read_to_string(path("total.csv")).ok().as_deref(),
            Some("t1\n")
        );

        let stopped = commit(&mut engine, "a\nbb\n", Some("edge-2.facts"));
        assert_eq!(stopped["ok"], json!(false), "{stopped}");
        assert_eq!(stopped["kind"], json!("limitsize"));
        assert_eq!(
            stopped["detail"],
            json!({"relation": "reach", "rows": 2, "limit": 1})
        );
        assert_eq!(
            stopped["stopped"],
            json!({
                "written": ["reach.csv", "seen.csv"],
                "sizes": {"reach.csv": 2, "seen.csv": 0},
                "standing": {"reach.csv": "prefix", "total.csv": "withheld", "seen.csv": "whole"},
            })
        );
        // What stands is written whole, the output no change reached
        // too, and the withheld output's earlier file is gone.
        assert_eq!(
            fs::read_to_string(path("reach.csv")).ok().as_deref(),
            Some("r1\nr2\n")
        );
        assert_eq!(
            fs::read_to_string(path("seen.csv")).ok().as_deref(),
            Some("")
        );
        assert!(!path("total.csv").exists());
        // The stopped commit's input is not held, and the epoch did not move.
        assert_eq!(engine.epoch, 1);

        let after = commit(&mut engine, "a\nbb\nccc\n", Some("edge-2.facts"));
        assert_eq!(after["kind"], json!("poisoned"), "{after}");
        assert!(after.get("stopped").is_none());
        assert_eq!(engine.dataflow.commits, 2);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_commit_refused_after_a_stop_writes_nothing() {
        let dir = std::env::temp_dir().join(format!("argus-host-after-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).expect("a scratch directory");
        let file = dir.join("edge.facts");
        fs::write(&file, "a\n").expect("an input file");

        // A dataflow that was stopped before names no standing.
        let mut engine = Engine::new(
            Halting {
                commits: 1,
                standing: Vec::new(),
            },
            1,
        );
        let reply = engine.handle(&json!({"op": "commit", "out": dir, "inputs": {"edge": file}}));
        assert_eq!(reply["kind"], json!("limitsize"), "{reply}");
        assert!(reply.get("stopped").is_none());
        assert!(!dir.join("reach.csv").exists());
        let _ = fs::remove_dir_all(&dir);
    }
}
