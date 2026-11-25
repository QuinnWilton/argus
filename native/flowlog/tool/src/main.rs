//! `argus-flowlog-tool`: what argus asks of a FlowLog program before it
//! builds an engine for it.
//!
//! ```text
//! argus-flowlog-tool inspect PROGRAM
//! argus-flowlog-tool generate PROGRAM SRC_DIR DIGEST
//! argus-flowlog-tool serve --program PROGRAM --digest DIGEST [--plan-cache FILE] [--profile FILE] [--workers N] [--log PATH]
//! ```
//!
//! `inspect` and `generate` print the program's manifest as one JSON
//! object on stdout and exit 0, or print `{"ok": false, "diagnostic": ...}`
//! and exit 1 when the program does not compile or is not one argus can
//! host. `inspect`'s manifest also lists every relation with its columns
//! (`relations`), for a debugging probe to name, and says whether `serve`
//! runs the program (`generic`, and when it does not, `generic_refusal`).
//! `inspect` runs FlowLog's front end and planner only; `generate` also
//! writes the engine's `program.rs` (FlowLog's library-mode module) and
//! `glue.rs` (the typed dispatch between the engine host and that module)
//! into `SRC_DIR`.
//!
//! `serve` is the generic engine (`generic`): the program, planned when
//! it starts and run without compiling it, behind the protocol every
//! engine speaks (`host`, the engine template's).

use std::fmt::Write as _;
use std::fs;
use std::path::Path;
use std::path::PathBuf;
use std::process::ExitCode;

use flowlog_common::Config;
use flowlog_common::SourceMap;
use flowlog_common::emit;
use flowlog_parser::DataType;
use flowlog_parser::Mutability;
use flowlog_parser::Program;
use flowlog_parser::Relation;
use host::Column;
use serde_json::Value;
use serde_json::json;

mod generic;
#[path = "../../engine/src/host.rs"]
mod host;
mod profile;

use mimalloc::MiMalloc;

#[global_allocator]
static GLOBAL: MiMalloc = MiMalloc;

fn main() -> ExitCode {
    let mut args = std::env::args().skip(1).peekable();
    if args.peek().is_some_and(|cmd| cmd == "serve") {
        args.next();
        host::main(args, |workers, extra| {
            let flag = |name: &str| {
                extra
                    .iter()
                    .find(|(flag, _)| flag == name)
                    .map(|(_, value)| value.clone())
                    .ok_or_else(|| format!("serve needs {name}"))
            };
            if let Some((flag, _)) = extra.iter().find(|(flag, _)| {
                !["--program", "--digest", "--plan-cache", "--profile"].contains(&flag.as_str())
            }) {
                return Err(format!("serve takes no `{flag}`"));
            }
            let cache = flag("--plan-cache").ok().map(PathBuf::from);
            generic::Generic::new(
                Path::new(&flag("--program")?),
                flag("--digest")?,
                workers,
                cache.as_deref(),
                flag("--profile").ok().map(PathBuf::from),
            )
        });
    }
    let args: Vec<String> = args.collect();
    let result = match args.as_slice() {
        [cmd, program] if cmd == "inspect" => inspect(Path::new(program)),
        [cmd, program, src_dir, digest] if cmd == "generate" => {
            generate(Path::new(program), Path::new(src_dir), digest)
        }
        _ => Err(Failure::Usage),
    };
    match result {
        Ok(manifest) => {
            println!("{manifest}");
            ExitCode::SUCCESS
        }
        Err(Failure::Usage) => {
            eprintln!(
                "usage: argus-flowlog-tool inspect PROGRAM\n       \
                 argus-flowlog-tool generate PROGRAM SRC_DIR DIGEST\n       \
                 argus-flowlog-tool serve --program PROGRAM --digest DIGEST [--plan-cache FILE] [--profile FILE] [--workers N] [--log PATH]"
            );
            ExitCode::from(2)
        }
        Err(Failure::Program(diagnostic)) => {
            println!("{}", json!({"ok": false, "diagnostic": diagnostic}));
            ExitCode::FAILURE
        }
    }
}

enum Failure {
    Usage,
    /// The program does not compile, or argus cannot host it: the text a
    /// user reads, rendered against the source where FlowLog located it.
    Program(String),
}

/// The column type an engine exchanges with argus for a column of type
/// `data_type`, or `None` for one it does not: a bool or a tuple.
fn column(data_type: &DataType) -> Option<Column> {
    Some(match data_type {
        DataType::String => Column::Symbol,
        DataType::Int8 => Column::Int8,
        DataType::Int16 => Column::Int16,
        DataType::Int32 => Column::Int32,
        DataType::Int64 => Column::Int64,
        DataType::UInt8 => Column::UInt8,
        DataType::UInt16 => Column::UInt16,
        DataType::UInt32 => Column::UInt32,
        DataType::UInt64 => Column::UInt64,
        DataType::Float32 => Column::Float32,
        DataType::Float64 => Column::Float64,
        DataType::Id128 => Column::Id128,
        DataType::Bool | DataType::FixedTuple(_) | DataType::IntLit | DataType::FloatLit => {
            return None;
        }
    })
}

/// The Rust type a compiled engine's API holds a number column of type
/// `column` in.
fn rust_type(column: Column) -> &'static str {
    match column {
        Column::Symbol => unreachable!("a symbol is not a number"),
        Column::Int8 => "i8",
        Column::Int16 => "i16",
        Column::Int32 => "i32",
        Column::Int64 => "i64",
        Column::UInt8 => "u8",
        Column::UInt16 => "u16",
        Column::UInt32 => "u32",
        Column::UInt64 => "u64",
        Column::Float32 => "f32",
        Column::Float64 => "f64",
        // A compiled engine's API takes and hands back an id as its bits.
        Column::Id128 => "u128",
    }
}

struct Io {
    /// The relation's name as the program spells it.
    name: String,
    /// The identifier FlowLog's library API derives its methods from.
    ident: String,
    file: String,
    columns: Vec<Column>,
}

fn parse(program: &Path) -> Result<(Program, SourceMap), Failure> {
    let path = program.to_str().ok_or_else(|| {
        Failure::Program(format!("non-UTF-8 program path: {}", program.display()))
    })?;
    let mut sources = SourceMap::new();
    let mut config = Config {
        program: path.to_string(),
        str_intern: true,
        ..Config::default()
    };
    match flowlog_parser::parse_file(path, &[] as &[&Path], &mut sources, &mut config) {
        Ok(parsed) => Ok((parsed, sources)),
        Err(error) => Err(Failure::Program(render(&error.into(), &sources))),
    }
}

fn render(error: &flowlog_common::BoxError, sources: &SourceMap) -> String {
    let mut buffer = Vec::new();
    match emit(error, sources, &mut buffer) {
        Ok(()) => String::from_utf8_lossy(&buffer).into_owned(),
        Err(_) => error.to_string(),
    }
}

/// The program's inputs and outputs, or why argus cannot host it.
fn interface(program: &Program) -> Result<(Vec<Io>, Vec<Io>), Failure> {
    let mut problems = Vec::new();

    // An input is a relation the program reads from argus (`.input`). A
    // relation of inline facts alone is part of the program and never
    // changes, however FlowLog classifies it.
    let mut inputs = Vec::new();
    for rel in program.edbs().into_iter().filter(|rel| rel.has_input()) {
        if rel.input_mutability() != Mutability::Mutable {
            problems.push(format!(
                "input relation `{}` must be declared `mutable`: an engine keeps its \
                 dataflow between solves and deletes the rows a relation loses",
                rel.raw_name()
            ));
        }
        let file = rel
            .input()
            .and_then(|source| source.filename())
            .map_or_else(|| format!("{}.facts", rel.raw_name()), str::to_string);
        if let Some(io) = io(rel, file, "input", &mut problems) {
            inputs.push(io);
        }
    }

    let mut outputs = Vec::new();
    for rel in program.output_idbs() {
        let file = rel.output_sink().map_or_else(
            || format!("{}.csv", rel.raw_name()),
            |sink| sink.filename().to_string(),
        );
        if let Some(io) = io(rel, file, "output", &mut problems) {
            outputs.push(io);
        }
    }
    if inputs.is_empty() && problems.is_empty() {
        problems.push(
            "the program reads no input relation (`.input`): an engine keeps a program's \
             results up to date as its inputs change, so it needs at least one"
                .into(),
        );
    }
    if outputs.is_empty() && problems.is_empty() {
        problems.push("the program has no `.output` relation, so a solve derives nothing".into());
    }

    let mut files: Vec<&str> = outputs.iter().map(|io| io.file.as_str()).collect();
    files.sort_unstable();
    for pair in files.windows(2) {
        if pair[0] == pair[1] {
            problems.push(format!("two output relations write `{}`", pair[0]));
        }
    }

    if problems.is_empty() {
        Ok((inputs, outputs))
    } else {
        Err(Failure::Program(format!(
            "error: argus cannot host this program\n{}",
            problems.iter().fold(String::new(), |mut text, problem| {
                let _ = writeln!(text, "  - {problem}");
                text
            })
        )))
    }
}

fn io(rel: &Relation, file: String, role: &str, problems: &mut Vec<String>) -> Option<Io> {
    if rel.arity() == 0 {
        problems.push(format!(
            "{role} relation `{}` has no columns; argus exchanges rows of symbols and numbers",
            rel.raw_name()
        ));
        return None;
    }
    let mut columns = Vec::with_capacity(rel.arity());
    for (attribute, data_type) in rel.attributes().iter().zip(rel.data_type()) {
        match column(&data_type) {
            Some(column) => columns.push(column),
            None => {
                problems.push(format!(
                    "{role} relation `{}` column `{}` has type `{data_type}`; argus exchanges \
                     only symbols and numbers",
                    rel.raw_name(),
                    attribute.name()
                ));
                return None;
            }
        }
    }
    Some(Io {
        name: rel.raw_name().to_string(),
        ident: rel.name().to_string(),
        file,
        columns,
    })
}

/// Every relation of the program after component inlining, with its
/// columns' names and types: what a debugging probe may name.
fn relations(program: &Program) -> Vec<Value> {
    program
        .relations()
        .iter()
        .map(|rel| {
            let columns: Vec<Value> = rel
                .attributes()
                .iter()
                .zip(rel.data_type())
                .map(|(attribute, data_type)| json!({"name": attribute.name(), "type": data_type.to_string()}))
                .collect();
            json!({"name": rel.raw_name(), "columns": columns})
        })
        .collect()
}

fn manifest(inputs: &[Io], outputs: &[Io]) -> Value {
    let describe = |io: &Io| {
        json!({
            "name": io.name,
            "file": io.file,
            "columns": io.columns.iter().map(|c| c.name()).collect::<Vec<_>>(),
        })
    };
    json!({
        "ok": true,
        "inputs": inputs.iter().map(describe).collect::<Vec<_>>(),
        "outputs": outputs.iter().map(describe).collect::<Vec<_>>(),
    })
}

fn inspect(program: &Path) -> Result<Value, Failure> {
    let (parsed, _sources) = parse(program)?;
    let (inputs, outputs) = interface(&parsed)?;
    // Planning catches what the front end does not (a rule FlowLog cannot
    // plan), so a program that inspects cleanly also generates.
    let _ = fs::remove_dir_all(plan(program)?);
    let mut value = manifest(&inputs, &outputs);
    value["relations"] = Value::Array(relations(&parsed));
    // The relations the program holds to a number of rows (`.limitsize`),
    // which every engine stops as they grow.
    value["limitsize"] = Value::Array(
        generic::limitsizes(&parsed)
            .into_iter()
            .map(|(relation, rows)| json!({"relation": relation, "rows": rows}))
            .collect(),
    );
    // Whether `serve` runs the program, or why it does not: argus builds
    // an engine for a program the generic engine refuses.
    match generic::check(&parsed) {
        Ok(()) => value["generic"] = Value::Bool(true),
        Err(reason) => {
            value["generic"] = Value::Bool(false);
            value["generic_refusal"] = Value::String(reason);
        }
    }
    Ok(value)
}

/// FlowLog's whole library-mode pipeline, into a scratch directory: the
/// generated module, or the rendered diagnostic of the stage that failed.
fn plan(program: &Path) -> Result<PathBuf, Failure> {
    let out = scratch_dir()?;
    let mut sources = SourceMap::new();
    let built = flowlog_build::Builder::default()
        .string_intern(true)
        .compile_into(program, &out, &mut sources);
    match built {
        Ok(()) => Ok(out),
        Err(error) => {
            let _ = fs::remove_dir_all(&out);
            Err(Failure::Program(render(&error, &sources)))
        }
    }
}

fn scratch_dir() -> Result<PathBuf, Failure> {
    let dir = std::env::temp_dir().join(format!(
        "argus-flowlog-tool-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_nanos())
    ));
    fs::create_dir_all(&dir)
        .map_err(|e| Failure::Program(format!("cannot create {}: {e}", dir.display())))?;
    Ok(dir)
}

fn generate(program: &Path, src_dir: &Path, digest: &str) -> Result<Value, Failure> {
    let (parsed, _sources) = parse(program)?;
    let (inputs, outputs) = interface(&parsed)?;
    let out = plan(program)?;
    let stem = program
        .file_stem()
        .and_then(|s| s.to_str())
        .ok_or_else(|| {
            Failure::Program(format!("program path has no stem: {}", program.display()))
        })?;
    let generated = out.join(format!("{stem}.rs"));
    let write = |name: &str, contents: &str| {
        fs::write(src_dir.join(name), contents).map_err(|e| {
            Failure::Program(format!(
                "cannot write {}: {e}",
                src_dir.join(name).display()
            ))
        })
    };
    let module = fs::read_to_string(&generated)
        .map_err(|e| Failure::Program(format!("cannot read {}: {e}", generated.display())))?;
    let _ = fs::remove_dir_all(&out);
    write("program.rs", &module)?;
    write("glue.rs", &glue(&inputs, &outputs, digest))?;
    Ok(manifest(&inputs, &outputs))
}

/// The typed half of the engine host: relation tables, staging by input
/// index, draining a commit's deltas by output index, and the `Dataflow`
/// the host drives through them. The host itself (`host.rs`, `main.rs`)
/// is the same for every program.
fn glue(inputs: &[Io], outputs: &[Io], digest: &str) -> String {
    let mut s = String::new();
    let _ = writeln!(
        s,
        "// GENERATED by argus-flowlog-tool for one program; do not edit.\n"
    );
    let _ = writeln!(
        s,
        "use crate::host::Changes;\nuse crate::host::Column;\nuse crate::host::Dataflow;"
    );
    let _ = writeln!(
        s,
        "use crate::host::Fields;\nuse crate::host::Refusal;\nuse crate::host::Relation;\n\
         use crate::host::Stopped;"
    );
    let _ = writeln!(
        s,
        "use crate::program::IncrementalEngine;\nuse crate::program::IncrementalResults;\n"
    );
    let _ = writeln!(s, "pub const DIGEST: &str = {digest:?};\n");
    let _ = writeln!(
        s,
        "/// The program's compiled dataflow, as the engine host drives it.\n\
         pub struct Compiled {{\n    engine: IncrementalEngine,\n}}\n\n\
         impl Compiled {{\n    pub fn new(workers: usize) -> Self {{\n        \
         Compiled {{ engine: IncrementalEngine::new(workers) }}\n    }}\n}}\n\n\
         impl Dataflow for Compiled {{\n    \
         fn digest(&self) -> &str {{ DIGEST }}\n    \
         fn inputs(&self) -> &'static [Relation] {{ INPUTS }}\n    \
         fn outputs(&self) -> &'static [Relation] {{ OUTPUTS }}\n    \
         fn begin(&mut self) {{ self.engine.begin() }}\n    \
         fn abort(&mut self) {{ self.engine.abort() }}\n    \
         fn stage(&mut self, index: usize, lines: &[&[u8]], insert: bool) -> Result<(), String> {{\n        \
         stage(&mut self.engine, index, lines, insert)\n    }}\n    \
         fn commit(&mut self, changes: &mut Changes) -> Result<(), Stopped> {{\n        \
         use flowlog_runtime::limit::Refused;\n        \
         let refusal = |exceeded: &flowlog_runtime::limit::LimitExceeded| {{\n            \
         Refusal::limitsize(\n                \
         &exceeded.relation,\n                exceeded.rows,\n                \
         i64::try_from(exceeded.limit).unwrap_or(i64::MAX),\n            )\n        }};\n        \
         match self.engine.try_commit() {{\n            \
         Ok(results) => {{\n                drain(results, changes);\n                Ok(())\n            }}\n            \
         // The stop names every output's standing, by the name the\n            \
         // program spells, as OUTPUTS does. A withheld output's\n            \
         // changes are empty already.\n            \
         Err(Refused::Stopped(stop)) => {{\n                \
         let stop = *stop;\n                \
         let standing = OUTPUTS\n                    .iter()\n                    \
         .map(|output| {{\n                        stop.standing\n                            \
         .iter()\n                            \
         .find(|(name, _)| *name == output.name)\n                            \
         .map(|(_, standing)| *standing)\n                            \
         .expect(\"a stop names every output's standing\")\n                    }})\n                    \
         .collect();\n                \
         let refusal = refusal(&stop.exceeded);\n                \
         drain(stop.results, changes);\n                \
         Err(Stopped {{ refusal, standing }})\n            }}\n            \
         Err(Refused::AfterStop(exceeded)) => Err(Stopped {{\n                \
         refusal: refusal(&exceeded),\n                standing: Vec::new(),\n            }}),\n        \
         }}\n    }}\n}}\n"
    );
    let table = |s: &mut String, name: &str, ios: &[Io]| {
        let _ = writeln!(s, "pub const {name}: &[Relation] = &[");
        for io in ios {
            let columns: Vec<String> = io
                .columns
                .iter()
                .map(|c| format!("Column::{c:?}"))
                .collect();
            let _ = writeln!(
                s,
                "    Relation {{ name: {:?}, file: {:?}, columns: &[{}] }},",
                io.name,
                io.file,
                columns.join(", ")
            );
        }
        let _ = writeln!(s, "];\n");
    };
    table(&mut s, "INPUTS", inputs);
    table(&mut s, "OUTPUTS", outputs);

    let _ = writeln!(
        s,
        "/// Stages `lines` of input `index` as insertions or deletions. Every\n\
         /// line is decoded before any is staged, so a malformed one stages none.\n\
         fn stage(engine: &mut IncrementalEngine, index: usize, lines: &[&[u8]], insert: bool) -> Result<(), String> {{\n    \
         match index {{"
    );
    for (index, io) in inputs.iter().enumerate() {
        let fields: Vec<String> = io
            .columns
            .iter()
            .map(|c| match c {
                Column::Symbol => "f.symbol()?.into_owned()".to_string(),
                number => format!("f.number::<{}>(Column::{number:?})?", rust_type(*number)),
            })
            .collect();
        let _ = writeln!(
            s,
            "        {index} => {{\n            \
             let mut items = Vec::with_capacity(lines.len());\n            \
             for line in lines {{\n                \
             let mut f = Fields::new(&INPUTS[{index}], line)?;\n                \
             let row = ({},);\n                \
             f.end()?;\n                \
             items.push(row);\n            \
             }}\n            \
             if insert {{ engine.insert_{ident}(items) }} else {{ engine.remove_{ident}(items) }}\n            \
             Ok(())\n        }}",
            fields.join(", "),
            ident = io.ident
        );
    }
    let _ = writeln!(
        s,
        "        _ => Err(format!(\"no input relation at index {{index}}\")),\n    }}\n}}\n"
    );

    let _ = writeln!(
        s,
        "/// Records a commit's output deltas by output index.\n\
         fn drain(results: IncrementalResults, changes: &mut Changes) {{"
    );
    for (index, io) in outputs.iter().enumerate() {
        let mut encode = String::new();
        for (position, column) in io.columns.iter().enumerate() {
            if position > 0 {
                encode.push_str("            line.push('\\t');\n");
            }
            match column {
                Column::Symbol => {
                    let _ = writeln!(
                        encode,
                        "            crate::host::push_escaped(&mut line, &row.{position});"
                    );
                }
                Column::Float32 | Column::Float64 => {
                    let _ = writeln!(
                        encode,
                        "            crate::host::push_float(&mut line, row.{position});"
                    );
                }
                _ => {
                    let _ = writeln!(
                        encode,
                        "            line.push_str(itoa::Buffer::new().format(row.{position}));"
                    );
                }
            }
        }
        let _ = writeln!(
            s,
            "    for (row, diff) in results.{ident} {{\n        \
             let mut line = String::new();\n{encode}        \
             changes.record({index}, line, diff);\n    }}",
            ident = io.ident
        );
    }
    let _ = writeln!(s, "}}");
    s
}
