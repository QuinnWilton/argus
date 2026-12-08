//! The generic engine: any FlowLog program argus can host, run without
//! compiling it. `argus-flowlog-tool serve` plans the program when it
//! starts, as `generate` would, and evaluates the plan with one row type on
//! Differential Dataflow, behind the same host and protocol as a compiled
//! engine (`host`).
//!
//! A compiled engine instantiates Differential Dataflow's operators once
//! per row type, which is minutes of LLVM for a large program; this one
//! instantiates them once, here. A row is a short vector of `u32` slots:
//! a number's bits, two for a 64-bit one, an interned symbol's key, a
//! `bool`, or an interned tuple's id. The planner's types decide what a
//! slot means where it is compared, computed with, or written out, and a
//! number is computed with as the Rust type a compiled engine holds it in.
//!
//! Every input argus hosts is `mutable`, so every collection here carries
//! signed weights, and every relation is a set (each head is deduplicated,
//! or for a lattice relation merged to its best value per group).
//! Results are the compiled engine's, except where a compiled engine's own
//! may differ between two runs: `ord`, which numbers symbols in the order
//! they were first seen; the last bits of a float `sum` or `mean`, which
//! a compiled engine adds in the order its rows arrive and this one in
//! order of value; and the sign of a zero (`Values`).

use std::cmp::Ordering;
use std::collections::HashMap;
use std::collections::HashSet;
use std::path::Path;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;
use std::sync::LazyLock;
use std::sync::Mutex;
use std::sync::OnceLock;
use std::sync::mpsc;
use std::thread::JoinHandle;

use dashmap::DashMap;
use flowlog_common::Config;
use flowlog_common::SourceMap;
use flowlog_parser::AggregationOperator;
use flowlog_parser::ArithmeticOperator;
use flowlog_parser::BuiltinOperator;
use flowlog_parser::ComparisonOperator;
use flowlog_parser::Constant;
use flowlog_parser::DataType;
use flowlog_parser::Program;
use flowlog_planner::planner::ArithmeticArgument;
use flowlog_planner::planner::FactorArgument;
use flowlog_planner::planner::ProgramPlanner;
use flowlog_planner::planner::Transformation;
use flowlog_planner::planner::TransformationArgument;
use flowlog_planner::planner::TransformationFlow;
use flowlog_runtime::builtin::Ftoi;
use flowlog_runtime::builtin::ToFloat;
use flowlog_runtime::builtin::float_of_text;
use flowlog_runtime::builtin::integer_defined;
use flowlog_runtime::builtin::to_integer;
use flowlog_runtime::differential_dataflow::AsCollection;
use flowlog_runtime::differential_dataflow::VecCollection;
use flowlog_runtime::differential_dataflow::input::Input as _;
use flowlog_runtime::differential_dataflow::input::InputSession;
use flowlog_runtime::differential_dataflow::lattice::Lattice;
use flowlog_runtime::differential_dataflow::operators::arrange::Arrange;
use flowlog_runtime::differential_dataflow::operators::arrange::Arranged;
use flowlog_runtime::differential_dataflow::operators::arrange::TraceAgent;
use flowlog_runtime::differential_dataflow::operators::iterate::Variable;
use flowlog_runtime::differential_dataflow::trace::implementations::containers::BatchContainer;
use flowlog_runtime::differential_dataflow::trace::implementations::ord_neu::{
    OrdKeyBatch, OrdKeyBuilder, OrdValBatch, OrdValBuilder,
};
use flowlog_runtime::differential_dataflow::trace::implementations::spine_fueled::Spine;
use flowlog_runtime::differential_dataflow::trace::implementations::{
    KeyBatcher, OffsetList, ValBatcher,
};
use flowlog_runtime::differential_dataflow::trace::rc_blanket_impls::RcBuilder;
use flowlog_runtime::differential_dataflow::trace::wrappers::enter::TraceEnter;
use flowlog_runtime::hash::Field;
use flowlog_runtime::hash::Hasher;
use flowlog_runtime::intern;
use flowlog_runtime::intern::Id;
use flowlog_runtime::intern::Symbol;
use flowlog_runtime::limit;
use flowlog_runtime::limit::Limits;
use flowlog_runtime::ordered_float::OrderedFloat;
use flowlog_runtime::regex::Regex;
use flowlog_runtime::time::Round;
use flowlog_runtime::timely;
use flowlog_runtime::timely::container::PushInto;
use flowlog_runtime::timely::dataflow::Scope;
use flowlog_runtime::timely::dataflow::operators::ToStream;
use flowlog_runtime::timely::dataflow::operators::probe::Handle as ProbeHandle;
use flowlog_runtime::timely::order::Product;
use flowlog_runtime::timely::progress::Timestamp;
use flowlog_runtime::timely::progress::timestamp::Refines;
use rustc_hash::FxBuildHasher;
use serde::Deserialize;
use serde::Serialize;
use smallvec::SmallVec;

use crate::host::Changes;
use crate::host::Column;
use crate::host::Dataflow;
use crate::host::Fields;
use crate::host::Refusal;
use crate::host::Relation;
use crate::host::push_escaped;
use crate::host::push_float;
use crate::profile::Profile;
use flowlog_runtime::differential_dataflow::logging::DifferentialEventBuilder;
use flowlog_runtime::timely::logging::TimelyEventBuilder;

/// A row's slots, inline up to four: most keys are one or two columns.
/// A row in flight between operators is one of these; an arranged one is
/// held end to end with its batch's others (`Rows`, `Pairs`).
pub type Row = SmallVec<[u32; 4]>;
/// Every collection's data: a key and a value. A row collection's key is
/// empty, and so is a key-only collection's value.
type Kv = (Row, Row);
type Diff = i32;
/// Where the workers push an output's changes for the host to drain.
type Sink = Arc<Mutex<Vec<(Row, Diff)>>>;
type Epoch = u32;
type LoopTime = Product<Epoch, u32>;

// =============================================================================
// Values
// =============================================================================
//
// A value is 64 bits: a number's, an interned symbol's position, a bool's
// 0 or 1, an interned tuple's id, or the position of a 128-bit id's bits
// in FlowLog's interner of them (`flowlog_runtime::intern::Id`). A column
// holds it in one `u32` slot, or a 64-bit number's in two, its low half
// first. A 128-bit id is therefore one slot, as a symbol is, and a rule
// that only carries one copies the slot and never reads the bits: measured
// on Ash's facts with every id held whole in four slots, argus's programs
// took a fifth more peak memory and a tenth to a quarter more time. A row of narrower
// columns then costs what it did before the engine held 64-bit numbers:
// measured on Ash's facts, holding every column in a `u64` slot instead
// cost argus's programs, none of which holds a 64-bit number, 45% more
// peak memory and up to 19% more time.
//
// A value of a type has exactly one bit pattern, so equal values are equal
// slots, which is how arrangements key and deduplicate them: a narrower
// number is held zero-extended from its own width, and a float without
// `-0`, held as `0`, and with every NaN held as one. A compiled engine's
// `OrderedFloat` holds the two zeros, and any two NaNs, equal too; only a
// zero's sign is lost, which `1 / x` alone can tell.

/// What a column holds.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
enum Ty {
    Num(Num),
    Str,
    Bool,
    /// A 128-bit id, held as its interned key's position.
    Id,
    Tuple(Arc<[Ty]>),
}

impl Ty {
    fn of(data_type: &DataType) -> Result<Self, String> {
        Ok(match data_type {
            DataType::String => Ty::Str,
            DataType::Bool => Ty::Bool,
            DataType::Id128 => Ty::Id,
            DataType::FixedTuple(fields) => Ty::Tuple(
                fields
                    .iter()
                    .map(Ty::of)
                    .collect::<Result<Vec<_>, _>>()?
                    .into(),
            ),
            other => Ty::Num(
                Num::of(other)
                    .ok_or_else(|| format!("the generic engine has no `{other}` columns"))?,
            ),
        })
    }

    /// Whether a value of this type takes two slots.
    fn wide(&self) -> bool {
        matches!(self, Ty::Num(num) if num.wide())
    }

    fn width(&self) -> usize {
        1 + usize::from(self.wide())
    }
}

/// FlowLog's numeric types.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
enum Num {
    I8,
    I16,
    I32,
    I64,
    U8,
    U16,
    U32,
    U64,
    F32,
    F64,
}

/// Evaluates `$body` with `$t` the Rust type a compiled engine holds a
/// `$num` in: each numeric type is computed with as its own Rust type, by
/// FlowLog's own operators, so that it has a value, and rounds, exactly
/// where it does there.
macro_rules! native {
    ($num:expr, $t:ident => $body:expr) => {
        match $num {
            Num::I8 => {
                type $t = i8;
                $body
            }
            Num::I16 => {
                type $t = i16;
                $body
            }
            Num::I32 => {
                type $t = i32;
                $body
            }
            Num::I64 => {
                type $t = i64;
                $body
            }
            Num::U8 => {
                type $t = u8;
                $body
            }
            Num::U16 => {
                type $t = u16;
                $body
            }
            Num::U32 => {
                type $t = u32;
                $body
            }
            Num::U64 => {
                type $t = u64;
                $body
            }
            Num::F32 => {
                type $t = OrderedFloat<f32>;
                $body
            }
            Num::F64 => {
                type $t = OrderedFloat<f64>;
                $body
            }
        }
    };
}

/// Evaluates `$body` with `$t` the Rust type of the integer type `$num`,
/// as `native!` does of any numeric type.
macro_rules! integer {
    ($num:expr, $t:ident => $body:expr) => {
        match $num {
            Num::I8 => {
                type $t = i8;
                $body
            }
            Num::I16 => {
                type $t = i16;
                $body
            }
            Num::I32 => {
                type $t = i32;
                $body
            }
            Num::I64 => {
                type $t = i64;
                $body
            }
            Num::U8 => {
                type $t = u8;
                $body
            }
            Num::U16 => {
                type $t = u16;
                $body
            }
            Num::U32 => {
                type $t = u32;
                $body
            }
            Num::U64 => {
                type $t = u64;
                $body
            }
            Num::F32 | Num::F64 => unreachable!("typecheck gives an integer conversion integers"),
        }
    };
}

impl Num {
    fn of(data_type: &DataType) -> Option<Self> {
        Some(match data_type {
            DataType::Int8 => Num::I8,
            DataType::Int16 => Num::I16,
            DataType::Int32 => Num::I32,
            DataType::Int64 => Num::I64,
            DataType::UInt8 => Num::U8,
            DataType::UInt16 => Num::U16,
            DataType::UInt32 => Num::U32,
            DataType::UInt64 => Num::U64,
            DataType::Float32 => Num::F32,
            DataType::Float64 => Num::F64,
            _ => return None,
        })
    }

    /// The type of a number column argus exchanges as `column`.
    fn of_column(column: Column) -> Option<Self> {
        Some(match column {
            Column::Symbol | Column::Id128 => return None,
            Column::Int8 => Num::I8,
            Column::Int16 => Num::I16,
            Column::Int32 => Num::I32,
            Column::Int64 => Num::I64,
            Column::UInt8 => Num::U8,
            Column::UInt16 => Num::U16,
            Column::UInt32 => Num::U32,
            Column::UInt64 => Num::U64,
            Column::Float32 => Num::F32,
            Column::Float64 => Num::F64,
        })
    }

    fn wide(self) -> bool {
        matches!(self, Num::I64 | Num::U64 | Num::F64)
    }

    fn float(self) -> bool {
        matches!(self, Num::F32 | Num::F64)
    }

    /// The value `text` spells, as Rust's `str::parse` reads it.
    fn parse(self, text: &str) -> Option<u64> {
        native!(self, T => text.parse::<T>().ok().map(T::bits))
    }

    fn order(self, a: u64, b: u64) -> std::cmp::Ordering {
        native!(self, T => T::of(a).cmp(&T::of(b)))
    }

    fn arith(self, op: Arith, a: u64, b: u64) -> Option<u64> {
        native!(self, T => T::arith(op, T::of(a), T::of(b)).map(T::bits))
    }

    /// `to_string`'s text of `value`, Rust's `Display`, as a compiled
    /// engine writes it.
    fn text(self, value: u64) -> String {
        native!(self, T => T::of(value).to_string())
    }

    /// `to_float` of `value`: the nearest `f64`, as a compiled engine
    /// converts this type (`flowlog_runtime::builtin::ToFloat`).
    fn to_float(self, value: u64) -> OrderedFloat<f64> {
        native!(self, T => ToFloat::to_float(&T::of(value)))
    }

    /// `ftoi` of `value`, a float of this type, or `None` where it has no
    /// value (`flowlog_runtime::builtin::Ftoi`).
    fn ftoi(self, value: u64) -> Option<i32> {
        fn truncated<F: Ftoi>(float: F) -> Option<i32> {
            float.ftoi_defined().then(|| float.ftoi())
        }
        match self {
            Num::F32 => truncated(<OrderedFloat<f32> as Native>::of(value)),
            Num::F64 => truncated(<OrderedFloat<f64> as Native>::of(value)),
            _ => unreachable!("typecheck gives `ftoi` a float"),
        }
    }

    /// `value`, an integer of this type, as an integer of the type `to`,
    /// or `None` where `to` does not hold it
    /// (`flowlog_runtime::builtin::integer_defined`).
    fn to_integer(self, to: Num, value: u64) -> Option<u64> {
        fn converted<S: Native + TryInto<T>, T: Native + Default>(value: u64) -> Option<u64> {
            let value = S::of(value);
            integer_defined::<T, S>(value).then(|| to_integer::<T, S>(value).bits())
        }
        integer!(self, S => integer!(to, T => converted::<S, T>(value)))
    }

    /// Appends `value` to `line` as argus reads it back.
    fn write(self, value: u64, line: &mut String) {
        native!(self, T => T::of(value).write(line))
    }

    fn absorb(self, hasher: Hasher, value: u64) -> Hasher {
        native!(self, T => hasher.field(T::of(value)))
    }

    /// An integer's value, for `id_with`, which takes one of any type.
    fn integer(self, value: u64) -> i128 {
        match self {
            Num::I8 => i128::from(<i8 as Native>::of(value)),
            Num::I16 => i128::from(<i16 as Native>::of(value)),
            Num::I32 => i128::from(<i32 as Native>::of(value)),
            Num::I64 => i128::from(<i64 as Native>::of(value)),
            Num::U8 => i128::from(<u8 as Native>::of(value)),
            Num::U16 => i128::from(<u16 as Native>::of(value)),
            Num::U32 => i128::from(<u32 as Native>::of(value)),
            Num::U64 => i128::from(<u64 as Native>::of(value)),
            Num::F32 | Num::F64 => unreachable!("typecheck gives `id_with` integers"),
        }
    }

    /// The answer of an aggregate over `values`, in this type: `count`
    /// numbers them all, the others read each.
    fn aggregate(self, op: Agg, values: impl Iterator<Item = u64>) -> Option<u64> {
        native!(self, T => T::aggregate(op, values.map(T::of)).map(T::bits))
    }

    /// `mean`'s answer, `mean` the quotient a mean divides at: this type
    /// is a float's.
    fn of_mean(self, mean: f64) -> u64 {
        match self {
            Num::F32 => <OrderedFloat<f32> as Native>::bits(OrderedFloat(mean as f32)),
            Num::F64 => <OrderedFloat<f64> as Native>::bits(OrderedFloat(mean)),
            _ => unreachable!("a mean answers a float"),
        }
    }

    /// The quotient a `mean` over `values` divides at, each widened as
    /// FlowLog sums a mean: an integer to 64 bits, which wraps, and a float
    /// to `f64`.
    fn mean(self, values: impl Iterator<Item = u64>) -> Option<f64> {
        native!(self, T => T::mean(values.map(T::of)))
    }
}

/// A numeric type's values as the engine computes with them.
trait Native: Copy + Ord + std::fmt::Display + std::str::FromStr + Field {
    fn of(bits: u64) -> Self;
    /// The value's one bit pattern.
    fn bits(self) -> u64;
    /// `a op b`, or `None` where it has no value: an integer result that
    /// leaves its type, or an integer `/` or `%` by zero
    /// (`flowlog_runtime::arith`'s `Checked`).
    fn arith(op: Arith, a: Self, b: Self) -> Option<Self>;
    fn write(self, line: &mut String);
    /// The answer of `op` over `values`, or `None` where it has none: a
    /// `min` or `max` over no value, or an integer `count` or `sum` that
    /// leaves this type. A `count` is the number of values; a `sum` is
    /// their exact sum, held to the type once, as a compiled engine's is,
    /// and a float's adds them in order of value, so that every partition
    /// of the rows among workers sums them alike.
    fn aggregate(op: Agg, values: impl Iterator<Item = Self>) -> Option<Self>;
    fn mean(values: impl Iterator<Item = Self>) -> Option<f64>;
}

macro_rules! integer_native {
    ($($ty:ty => $unsigned:ty, $wide:ty),*) => {$(
        impl Native for $ty {
            #[inline]
            fn of(bits: u64) -> Self {
                bits as $unsigned as $ty
            }

            #[inline]
            fn bits(self) -> u64 {
                self as $unsigned as u64
            }

            fn arith(op: Arith, a: Self, b: Self) -> Option<Self> {
                use flowlog_runtime::arith;
                match op {
                    Arith::Plus => arith::checked_add(a, b),
                    Arith::Minus => arith::checked_sub(a, b),
                    Arith::Multiply => arith::checked_mul(a, b),
                    Arith::Divide => arith::checked_div(a, b),
                    Arith::Modulo => arith::checked_rem(a, b),
                    Arith::Power => arith::checked_pow(a, b),
                    Arith::ShiftLeft => arith::checked_bshl(a, b),
                    Arith::BitAnd => Some(a & b),
                    Arith::BitOr => Some(a | b),
                    Arith::BitXor => Some(a ^ b),
                    Arith::ShiftRight => Some(arith::bshr(a, b)),
                    Arith::ShiftRightUnsigned => Some(arith::bshru(a, b)),
                }
            }

            fn write(self, line: &mut String) {
                line.push_str(itoa::Buffer::new().format(self));
            }

            fn aggregate(op: Agg, values: impl Iterator<Item = Self>) -> Option<Self> {
                match op {
                    Agg::Count => <$ty>::try_from(values.count()).ok(),
                    // No group holds the rows it would take to pass an
                    // `i128` with 64-bit values.
                    Agg::Sum => <$ty>::try_from(values.map(i128::from).sum::<i128>()).ok(),
                    Agg::Min => values.min(),
                    Agg::Max => values.max(),
                    Agg::Mean => unreachable!("a mean answers a float"),
                }
            }

            fn mean(values: impl Iterator<Item = Self>) -> Option<f64> {
                let (sum, count) = values.fold((0 as $wide, 0_u64), |(sum, count), value| {
                    (sum.wrapping_add(<$wide>::from(value)), count + 1)
                });
                (count > 0).then(|| sum as f64 / count as f64)
            }
        }
    )*};
}

integer_native!(
    i8 => u8, i64,
    i16 => u16, i64,
    i32 => u32, i64,
    i64 => u64, i64,
    u8 => u8, u64,
    u16 => u16, u64,
    u32 => u32, u64,
    u64 => u64, u64
);

macro_rules! float_native {
    ($($ty:ty => $bits:ty),*) => {$(
        impl Native for OrderedFloat<$ty> {
            #[inline]
            fn of(bits: u64) -> Self {
                OrderedFloat(<$ty>::from_bits(bits as $bits))
            }

            #[inline]
            fn bits(self) -> u64 {
                match self.0 {
                    value if value.is_nan() => u64::from(<$ty>::NAN.to_bits()),
                    // `-0 == 0`, so this arm takes both zeros.
                    value if value == 0.0 => 0,
                    value => u64::from(value.to_bits()),
                }
            }

            fn arith(op: Arith, a: Self, b: Self) -> Option<Self> {
                use flowlog_runtime::arith;
                Some(match op {
                    Arith::Plus => arith::add(a, b),
                    Arith::Minus => arith::sub(a, b),
                    Arith::Multiply => arith::mul(a, b),
                    Arith::Divide => arith::div(a, b),
                    Arith::Modulo => arith::rem(a, b),
                    Arith::Power => arith::pow(a, b),
                    Arith::BitAnd
                    | Arith::BitOr
                    | Arith::BitXor
                    | Arith::ShiftLeft
                    | Arith::ShiftRight
                    | Arith::ShiftRightUnsigned => {
                        unreachable!("the plan computes no bitwise operator on floats")
                    }
                })
            }

            fn write(self, line: &mut String) {
                push_float(line, self.0);
            }

            fn aggregate(op: Agg, values: impl Iterator<Item = Self>) -> Option<Self> {
                match op {
                    // Exact up to 2^24 rows in an `f32`, where a compiled
                    // engine's sum of ones stops growing and this goes on.
                    Agg::Count => Some(OrderedFloat(values.count() as $ty)),
                    Agg::Sum => {
                        let mut values: Vec<Self> = values.collect();
                        values.sort_unstable();
                        Some(values.into_iter().fold(OrderedFloat(0.0), flowlog_runtime::arith::add))
                    }
                    Agg::Min => values.min(),
                    Agg::Max => values.max(),
                    Agg::Mean => unreachable!("a mean is answered by `Num::of_mean`"),
                }
            }

            fn mean(values: impl Iterator<Item = Self>) -> Option<f64> {
                let mut values: Vec<f64> = values.map(|value| f64::from(value.0)).collect();
                values.sort_unstable_by(f64::total_cmp);
                let count = values.len();
                (count > 0).then(|| values.into_iter().sum::<f64>() / count as f64)
            }
        }
    )*};
}

float_native!(f32 => u32, f64 => u64);

/// An `int32`'s value, as `strlen`, `ord`, `to_number` and `substr` read
/// and answer them.
fn int32(value: u64) -> i32 {
    <i32 as Native>::of(value)
}

fn of_int32(n: i32) -> u64 {
    n.bits()
}

/// A symbol slot is its key's position in the interner, its ordinal less one.
fn symbol(value: u64) -> &'static str {
    intern::resolve(interned(value))
}

fn interned(value: u64) -> Symbol {
    u32::try_from(value + 1)
        .ok()
        .and_then(Symbol::from_ordinal)
        .expect("a symbol slot is an interned key")
}

fn of_symbol(text: &str) -> u64 {
    intern::intern(text).index() as u64
}

/// An id slot is its key's position in the interner of ids, its ordinal
/// less one.
fn id(value: u64) -> Id {
    u32::try_from(value + 1)
        .ok()
        .and_then(Id::from_ordinal)
        .expect("an id slot is an interned key")
}

fn of_id(id: Id) -> u64 {
    id.index() as u64
}

/// How a column the host exchanges is held: a symbol, a number, or an id.
#[derive(Clone, Copy)]
enum Held {
    Symbol,
    Num(Num),
    Id,
}

impl Held {
    fn of(column: Column) -> Self {
        match (column, Num::of_column(column)) {
            (_, Some(num)) => Held::Num(num),
            (Column::Id128, None) => Held::Id,
            (_, None) => Held::Symbol,
        }
    }

    fn wide(self) -> bool {
        matches!(self, Held::Num(num) if num.wide())
    }
}

/// Where a column's value is in its row: its position among the row's
/// columns, its first slot, and whether it takes a second.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
struct Col {
    index: usize,
    at: usize,
    wide: bool,
}

impl Col {
    /// Column `index` of a row whose columns are `types`.
    fn of(types: &[Ty], index: usize) -> Option<Self> {
        let ty = types.get(index)?;
        Some(Col {
            index,
            at: types[..index].iter().map(Ty::width).sum(),
            wide: ty.wide(),
        })
    }

    /// Every column of a row whose columns are `types`, in order.
    fn all(types: &[Ty]) -> impl Iterator<Item = Col> + '_ {
        let mut at = 0;
        types.iter().enumerate().map(move |(index, ty)| {
            let col = Col {
                index,
                at,
                wide: ty.wide(),
            };
            at += ty.width();
            col
        })
    }

    fn read(self, slots: &[u32]) -> u64 {
        let low = u64::from(slots[self.at]);
        if self.wide {
            low | u64::from(slots[self.at + 1]) << 32
        } else {
            low
        }
    }
}

/// Appends `value` to `row`, in two slots when `wide`.
fn push(row: &mut Row, value: u64, wide: bool) {
    row.push(value as u32);
    if wide {
        row.push((value >> 32) as u32);
    }
}

/// Tuples, interned like symbols (`flowlog_runtime::intern`): a tuple slot
/// is its id, its position in the table, which holds its fields' slots end
/// to end, once, and never frees them or gives their id to another.
///
/// Reading a tuple's fields takes no lock: an id indexes `fields`, which
/// only grows. Interning one reads a shard of `ids`, and a new tuple
/// writes it. The table was one map behind a mutex, which every worker
/// took to build or read any tuple: measured at 8 workers, sharing it this
/// way halved the cold solve of a program that builds a tuple per row for
/// 2 million rows, and of points-to's selective stage on Ash, whose
/// `hub_objects` builds them. A cache per thread in front of `ids`, as
/// upstream keeps in front of its string interner, made neither faster.
struct Tuples {
    ids: DashMap<&'static [u32], u32, FxBuildHasher>,
    fields: boxcar::Vec<&'static [u32]>,
}

impl Default for Tuples {
    fn default() -> Self {
        Tuples {
            ids: DashMap::with_hasher(FxBuildHasher),
            fields: boxcar::Vec::new(),
        }
    }
}

static TUPLES: LazyLock<Tuples> = LazyLock::new(Tuples::default);

impl Tuples {
    fn intern(&self, fields: &[u32]) -> u32 {
        if let Some(id) = self.ids.get(fields) {
            return *id;
        }
        // Leaked, as the interner leaks a string: the table frees nothing,
        // and the map and the vector share the one copy. Two threads that
        // intern one new tuple at once both leak a copy, and the entry
        // keeps one.
        let fields: &'static [u32] = Box::leak(Box::from(fields));
        *self.ids.entry(fields).or_insert_with(|| {
            u32::try_from(self.fields.push(fields)).expect("fewer than 2^32 tuples")
        })
    }

    fn fields(&self, id: u32) -> &'static [u32] {
        self.fields
            .get(id as usize)
            .expect("a tuple slot is an interned tuple's id")
    }
}

fn of_tuple(fields: &[u32]) -> u64 {
    u64::from(TUPLES.intern(fields))
}

fn tuple_field(tuple: u64, field: Col) -> u64 {
    let id = u32::try_from(tuple).expect("a tuple slot is an interned tuple's id");
    field.read(TUPLES.fields(id))
}

/// A constant as the plan keeps it: by value, for a symbol's slot is its
/// key in this process's interner, which a cached plan cannot carry.
#[derive(Clone, Debug, Serialize, Deserialize)]
enum Lit {
    Num(Num, u64),
    Sym(String),
    Bool(bool),
    /// An id's high and low halves: its slot, like a symbol's, is a key of
    /// this process's interner.
    Id(u64, u64),
}

impl Lit {
    fn of(c: &Constant) -> Result<Self, String> {
        let text = c.text();
        Ok(match c.ty() {
            DataType::String => Lit::Sym(text.to_string()),
            DataType::Bool => Lit::Bool(text == "True"),
            DataType::Id128 => {
                let bits = text
                    .parse::<u128>()
                    .map_err(|_| format!("`{text}` is not an `id128`"))?;
                Lit::Id((bits >> 64) as u64, bits as u64)
            }
            other => {
                let num = Num::of(other)
                    .ok_or_else(|| format!("the generic engine has no `{other}` constants"))?;
                let value = num
                    .parse(text)
                    .ok_or_else(|| format!("`{text}` is not an `{other}`"))?;
                Lit::Num(num, value)
            }
        })
    }

    fn value(&self) -> u64 {
        match self {
            Lit::Num(_, value) => *value,
            Lit::Sym(text) => of_symbol(text),
            Lit::Bool(b) => u64::from(*b),
            Lit::Id(high, low) => of_id(Id::of(u128::from(*high) << 64 | u128::from(*low))),
        }
    }

    fn wide(&self) -> bool {
        matches!(self, Lit::Num(num, _) if num.wide())
    }
}

/// A constant and its value, interned on first use.
#[derive(Debug, Serialize, Deserialize)]
struct Const {
    lit: Lit,
    #[serde(skip)]
    value: OnceLock<u64>,
}

impl Const {
    fn new(lit: Lit) -> Self {
        Const {
            lit,
            value: OnceLock::new(),
        }
    }

    fn value(&self) -> u64 {
        *self.value.get_or_init(|| self.lit.value())
    }
}

/// `a` against `b`, both of type `ty`, as the compiled engine orders them:
/// numbers by value, symbols by their text, tuples field by field.
fn order(ty: &Ty, a: u64, b: u64) -> std::cmp::Ordering {
    match ty {
        Ty::Num(num) => num.order(a, b),
        Ty::Str => symbol(a).cmp(symbol(b)),
        Ty::Bool => a.cmp(&b),
        // The typechecker gives ids no order; a tuple that holds one is
        // ordered by the id's bits, the same in every run.
        Ty::Id => id(a).bits().cmp(&id(b).bits()),
        Ty::Tuple(fields) => {
            for (field, col) in fields.iter().zip(Col::all(fields)) {
                let ordering = order(field, tuple_field(a, col), tuple_field(b, col));
                if ordering.is_ne() {
                    return ordering;
                }
            }
            std::cmp::Ordering::Equal
        }
    }
}

// =============================================================================
// Expressions
// =============================================================================

/// Where an expression reads a column: the data's key or value, or a join's
/// left or right value. A row's columns are its value.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
enum Slot {
    Key(Col),
    Value(Col),
    Left(Col),
    Right(Col),
}

impl Slot {
    fn col(self) -> Col {
        match self {
            Slot::Key(col) | Slot::Value(col) | Slot::Left(col) | Slot::Right(col) => col,
        }
    }
}

/// The columns an expression reads, as one step's input hands them over.
struct Ctx<'a> {
    key: &'a [u32],
    value: &'a [u32],
    left: &'a [u32],
    right: &'a [u32],
}

impl Ctx<'_> {
    fn read(&self, slot: Slot) -> u64 {
        match slot {
            Slot::Key(col) => col.read(self.key),
            Slot::Value(col) => col.read(self.value),
            Slot::Left(col) => col.read(self.left),
            Slot::Right(col) => col.read(self.right),
        }
    }
}

/// The input shape a step's column references resolve against.
#[derive(Clone, Copy, Serialize, Deserialize)]
enum Shape {
    /// A row: `KV((_, i))` is column `i`, whichever flag it carries.
    Row,
    /// A key-value pair: `KV((true, i))` is key column `i`, as is an
    /// antijoin's `Jn((_, true, i))`.
    Kv,
    /// A join: `Jn((_, true, i))` is the shared key's column `i`, and
    /// `Jn((left, false, i))` that side's value column `i`.
    Join,
}

/// The column types of a step's input, by its shape.
struct Types<'a> {
    shape: Shape,
    key: &'a [Ty],
    value: &'a [Ty],
    right_value: &'a [Ty],
}

impl Types<'_> {
    fn slot(&self, arg: &TransformationArgument) -> Result<(Slot, Ty), String> {
        let pick = |types: &[Ty], i: usize, slot: fn(Col) -> Slot| {
            Col::of(types, i)
                .map(|col| (slot(col), types[i].clone()))
                .ok_or_else(|| {
                    format!(
                        "planner error: column {i} of a collection with {}",
                        types.len()
                    )
                })
        };
        match (self.shape, *arg) {
            (Shape::Row, TransformationArgument::KV((_, i))) => pick(self.value, i, Slot::Value),
            // An antijoin's flow names the surviving side's columns as a
            // join's would; which side it names does not matter.
            (
                Shape::Kv,
                TransformationArgument::KV((true, i)) | TransformationArgument::Jn((_, true, i)),
            ) => pick(self.key, i, Slot::Key),
            (
                Shape::Kv,
                TransformationArgument::KV((false, i)) | TransformationArgument::Jn((_, false, i)),
            ) => pick(self.value, i, Slot::Value),
            (Shape::Join, TransformationArgument::Jn((_, true, i))) => pick(self.key, i, Slot::Key),
            (Shape::Join, TransformationArgument::Jn((true, false, i))) => {
                pick(self.value, i, Slot::Left)
            }
            (Shape::Join, TransformationArgument::Jn((false, false, i))) => {
                pick(self.right_value, i, Slot::Right)
            }
            (_, other) => Err(format!(
                "planner error: {other} does not address this step's input"
            )),
        }
    }
}

/// FlowLog's arithmetic operators, as a plan keeps them.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
enum Arith {
    Plus,
    Minus,
    Multiply,
    Divide,
    Modulo,
    Power,
    BitAnd,
    BitOr,
    BitXor,
    ShiftLeft,
    ShiftRight,
    ShiftRightUnsigned,
}

impl Arith {
    /// Whether this operator reads its operands' bits, which a float has
    /// none of to read.
    fn bitwise(self) -> bool {
        matches!(
            self,
            Arith::BitAnd
                | Arith::BitOr
                | Arith::BitXor
                | Arith::ShiftLeft
                | Arith::ShiftRight
                | Arith::ShiftRightUnsigned
        )
    }

    fn of(op: &ArithmeticOperator) -> Self {
        match op {
            ArithmeticOperator::Plus => Arith::Plus,
            ArithmeticOperator::Minus => Arith::Minus,
            ArithmeticOperator::Multiply => Arith::Multiply,
            ArithmeticOperator::Divide => Arith::Divide,
            ArithmeticOperator::Modulo => Arith::Modulo,
            ArithmeticOperator::Power => Arith::Power,
            ArithmeticOperator::BitAnd => Arith::BitAnd,
            ArithmeticOperator::BitOr => Arith::BitOr,
            ArithmeticOperator::BitXor => Arith::BitXor,
            ArithmeticOperator::ShiftLeft => Arith::ShiftLeft,
            ArithmeticOperator::ShiftRight => Arith::ShiftRight,
            ArithmeticOperator::ShiftRightUnsigned => Arith::ShiftRightUnsigned,
        }
    }
}

#[derive(Debug, Serialize, Deserialize)]
enum Expr {
    Col(Slot),
    Const(Const),
    /// Numbers of one type folded left to right, as FlowLog evaluates them.
    Fold(Num, Box<Expr>, Vec<(Arith, Expr)>),
    Strlen(Box<Expr>),
    Substr(Box<Expr>, Box<Expr>, Box<Expr>),
    Ord(Box<Expr>),
    ToString(Box<Expr>, Ty),
    ToNumber(Box<Expr>),
    Cat(Vec<Expr>),
    Hash(Vec<(Expr, Ty)>),
    /// `hash128` of the values: their 128-bit id, interned.
    Hash128(Vec<(Expr, Ty)>),
    /// `id_with`: an id, and the width and the bits to write, integers of
    /// the types given.
    IdWith(Box<Expr>, Box<(Expr, Num)>, Box<(Expr, Num)>),
    /// `id_low` of an id.
    IdLow(Box<Expr>),
    /// The greatest (`true`) or the least of two or more numbers of one
    /// type.
    Extremum(bool, Num, Vec<Expr>),
    /// `to_float` of a number or a string.
    ToFloat(Box<Expr>, Ty),
    /// `ftoi` of a float of the type.
    Ftoi(Box<Expr>, Num),
    /// An integer conversion (`to_int8` to `to_uint64`): an integer of the
    /// first type as one of the second.
    ToInteger(Box<Expr>, Num, Num),
    Tuple(Vec<Expr>),
    /// A tuple's field, by where its slots are among the tuple's.
    Proj(Box<Expr>, Col),
}

fn compile(arg: &ArithmeticArgument, types: &Types<'_>) -> Result<(Expr, Ty), String> {
    let (init, ty) = compile_factor(&arg.init, types)?;
    if arg.rest.is_empty() {
        return Ok((init, ty));
    }
    let Ty::Num(num) = ty else {
        return Err("planner error: arithmetic on a value that is not a number".into());
    };
    let mut steps = Vec::with_capacity(arg.rest.len());
    for (op, factor) in &arg.rest {
        let (expr, operand) = compile_factor(factor, types)?;
        let op = Arith::of(op);
        if operand != ty || (num.float() && op.bitwise()) {
            return Err(format!(
                "planner error: `{op:?}` of a `{ty:?}` and a `{operand:?}`"
            ));
        }
        steps.push((op, expr));
    }
    Ok((Expr::Fold(num, Box::new(init), steps), ty))
}

fn compile_factor(factor: &FactorArgument, types: &Types<'_>) -> Result<(Expr, Ty), String> {
    let boxed = |arg: &ArithmeticArgument| compile(arg, types).map(|(e, t)| (Box::new(e), t));
    Ok(match factor {
        FactorArgument::Var(arg) => {
            let (slot, ty) = types.slot(arg)?;
            (Expr::Col(slot), ty)
        }
        FactorArgument::Const(c) => (Expr::Const(Const::new(Lit::of(c)?)), Ty::of(c.ty())?),
        FactorArgument::Group(inner) => compile(inner, types)?,
        FactorArgument::Builtin { op, args } => match (op, args.as_slice()) {
            (BuiltinOperator::Strlen, [s]) => (Expr::Strlen(boxed(s)?.0), Ty::Num(Num::I32)),
            (BuiltinOperator::Substr, [s, start, len]) => (
                Expr::Substr(boxed(s)?.0, boxed(start)?.0, boxed(len)?.0),
                Ty::Str,
            ),
            (BuiltinOperator::Ord, [s]) => (Expr::Ord(boxed(s)?.0), Ty::Num(Num::I32)),
            (BuiltinOperator::ToString, [n]) => {
                let (expr, ty) = boxed(n)?;
                (Expr::ToString(expr, ty), Ty::Str)
            }
            (BuiltinOperator::ToNumber, [s]) => (Expr::ToNumber(boxed(s)?.0), Ty::Num(Num::I32)),
            (BuiltinOperator::Cat, [a, b]) => {
                let mut parts = Vec::new();
                cat_parts(a, types, &mut parts)?;
                cat_parts(b, types, &mut parts)?;
                (Expr::Cat(parts), Ty::Str)
            }
            (BuiltinOperator::Hash, [_, ..]) => {
                let fields = args
                    .iter()
                    .map(|arg| compile(arg, types))
                    .collect::<Result<Vec<_>, _>>()?;
                if fields.iter().any(|(_, ty)| matches!(ty, Ty::Tuple(_))) {
                    return Err("planner error: `hash` of a tuple".into());
                }
                (Expr::Hash(fields), Ty::Num(Num::U64))
            }
            (BuiltinOperator::Hash128, [_, ..]) => {
                let fields = args
                    .iter()
                    .map(|arg| compile(arg, types))
                    .collect::<Result<Vec<_>, _>>()?;
                if fields.iter().any(|(_, ty)| matches!(ty, Ty::Tuple(_))) {
                    return Err("planner error: `hash128` of a tuple".into());
                }
                (Expr::Hash128(fields), Ty::Id)
            }
            (BuiltinOperator::IdWith, [id, width, low]) => {
                let integer =
                    |arg: &ArithmeticArgument| match compile(arg, types)? {
                        (expr, Ty::Num(num)) if !num.float() => Ok(Box::new((expr, num))),
                        _ => Err("planner error: `id_with` of a value that is not an integer"
                            .to_string()),
                    };
                match boxed(id)? {
                    (id, Ty::Id) => (Expr::IdWith(id, integer(width)?, integer(low)?), Ty::Id),
                    _ => return Err("planner error: `id_with` of a value that is not an id".into()),
                }
            }
            (BuiltinOperator::IdLow, [id]) => match boxed(id)? {
                (id, Ty::Id) => (Expr::IdLow(id), Ty::Num(Num::U64)),
                _ => return Err("planner error: `id_low` of a value that is not an id".into()),
            },
            (BuiltinOperator::Min | BuiltinOperator::Max, [_, _, ..]) => {
                let operands = args
                    .iter()
                    .map(|arg| compile(arg, types))
                    .collect::<Result<Vec<_>, _>>()?;
                let Ty::Num(num) = operands[0].1 else {
                    return Err(format!(
                        "planner error: `{op}` of a value that is not a number"
                    ));
                };
                if operands.iter().any(|(_, ty)| *ty != Ty::Num(num)) {
                    return Err(format!("planner error: `{op}` of numbers of two types"));
                }
                let operands = operands.into_iter().map(|(expr, _)| expr).collect();
                (
                    Expr::Extremum(*op == BuiltinOperator::Max, num, operands),
                    Ty::Num(num),
                )
            }
            (BuiltinOperator::ToFloat, [v]) => {
                let (expr, ty) = boxed(v)?;
                if !matches!(ty, Ty::Num(_) | Ty::Str) {
                    return Err("planner error: `to_float` of a bool or a tuple".into());
                }
                (Expr::ToFloat(expr, ty), Ty::Num(Num::F64))
            }
            (BuiltinOperator::Ftoi, [x]) => match boxed(x)? {
                (expr, Ty::Num(num)) if num.float() => (Expr::Ftoi(expr, num), Ty::Num(Num::I32)),
                _ => return Err("planner error: `ftoi` of a value that is not a float".into()),
            },
            (
                BuiltinOperator::ToInt8
                | BuiltinOperator::ToInt16
                | BuiltinOperator::ToInt32
                | BuiltinOperator::ToInt64
                | BuiltinOperator::ToUInt8
                | BuiltinOperator::ToUInt16
                | BuiltinOperator::ToUInt32
                | BuiltinOperator::ToUInt64,
                [n],
            ) => {
                // An integer conversion's type is its target's.
                let to = op
                    .ret_type()
                    .as_ref()
                    .and_then(Num::of)
                    .ok_or_else(|| format!("planner error: `{op}` answers no number"))?;
                match boxed(n)? {
                    (expr, Ty::Num(from)) if !from.float() => {
                        (Expr::ToInteger(expr, from, to), Ty::Num(to))
                    }
                    _ => {
                        return Err(format!(
                            "planner error: `{op}` of a value that is not an integer"
                        ));
                    }
                }
            }
            (op, args) => return Err(format!("planner error: {op} with {} arguments", args.len())),
        },
        FactorArgument::Tuple { fields } => {
            let compiled = fields
                .iter()
                .map(|f| compile(f, types))
                .collect::<Result<Vec<_>, _>>()?;
            let tys: Vec<Ty> = compiled.iter().map(|(_, t)| t.clone()).collect();
            (
                Expr::Tuple(compiled.into_iter().map(|(e, _)| e).collect()),
                Ty::Tuple(tys.into()),
            )
        }
        FactorArgument::TupleProj { tuple, index } => {
            let (expr, ty) = boxed(tuple)?;
            let Ty::Tuple(fields) = ty else {
                return Err("planner error: a projection of a value that is not a tuple".into());
            };
            let col = Col::of(&fields, *index).ok_or_else(|| {
                format!("planner error: field {index} of a {}-tuple", fields.len())
            })?;
            (Expr::Proj(expr, col), fields[*index].clone())
        }
        FactorArgument::FnCall { name, .. } => {
            return Err(format!(
                "the generic engine cannot call the user-defined function `{name}`"
            ));
        }
    })
}

/// A `cat` argument's parts: a nested `cat` contributes its own, flattened.
fn cat_parts(
    arg: &ArithmeticArgument,
    types: &Types<'_>,
    parts: &mut Vec<Expr>,
) -> Result<(), String> {
    if arg.rest.is_empty()
        && let FactorArgument::Builtin {
            op: BuiltinOperator::Cat,
            args,
        } = &arg.init
    {
        for inner in args {
            cat_parts(inner, types, parts)?;
        }
        return Ok(());
    }
    let (expr, ty) = compile(arg, types)?;
    if ty != Ty::Str {
        return Err("planner error: a `cat` argument that is not a string".into());
    }
    parts.push(expr);
    Ok(())
}

impl Expr {
    /// This expression's value, or `None` where it applies a partial
    /// function outside its domain: an integer division by zero, or a
    /// `to_number`, `substr`, `to_float`, `ftoi` or integer conversion that
    /// `flowlog_runtime::builtin` leaves undefined. A step derives nothing from a row any of its expressions
    /// has no value for, as a compiled engine's domain guard drops it.
    fn eval(&self, ctx: &Ctx<'_>) -> Option<u64> {
        Some(match self {
            Expr::Col(slot) => ctx.read(*slot),
            Expr::Const(c) => c.value(),
            Expr::Fold(num, init, steps) => {
                let mut acc = init.eval(ctx)?;
                for (op, operand) in steps {
                    acc = num.arith(*op, acc, operand.eval(ctx)?)?;
                }
                acc
            }
            Expr::Strlen(s) => of_int32(symbol(s.eval(ctx)?).chars().count() as i32),
            Expr::Substr(s, start, len) => {
                let text = symbol(s.eval(ctx)?);
                let (start, len) = (int32(start.eval(ctx)?), int32(len.eval(ctx)?));
                if !flowlog_runtime::builtin::substr_defined(text, start, len) {
                    return None;
                }
                let slice: String = text
                    .chars()
                    .skip(start as usize)
                    .take(len as usize)
                    .collect();
                of_symbol(&slice)
            }
            Expr::Ord(s) => of_int32(interned(s.eval(ctx)?).ordinal() as i32),
            Expr::ToString(n, ty) => {
                let value = n.eval(ctx)?;
                let text = match ty {
                    Ty::Num(num) => num.text(value),
                    Ty::Bool => (value != 0).to_string(),
                    Ty::Str => symbol(value).to_string(),
                    Ty::Id | Ty::Tuple(_) => {
                        unreachable!("typecheck rejects to_string of an id or a tuple")
                    }
                };
                of_symbol(&text)
            }
            // `to_number_defined` is exactly where this parse succeeds.
            Expr::ToNumber(s) => of_int32(symbol(s.eval(ctx)?).parse::<i32>().ok()?),
            Expr::Cat(parts) => {
                let mut text = String::new();
                for part in parts {
                    text.push_str(symbol(part.eval(ctx)?));
                }
                of_symbol(&text)
            }
            Expr::Hash(fields) => absorbed(fields, ctx)?.finish(),
            Expr::Hash128(fields) => of_id(absorbed(fields, ctx)?.finish_id()),
            Expr::IdWith(held, width, low) => {
                let held = id(held.eval(ctx)?);
                let width = width.1.integer(width.0.eval(ctx)?);
                let low = low.1.integer(low.0.eval(ctx)?);
                of_id(held.with(width, low))
            }
            Expr::IdLow(held) => id(held.eval(ctx)?).low(),
            Expr::Extremum(greatest, num, operands) => {
                let mut operands = operands.iter();
                let mut best = operands.next()?.eval(ctx)?;
                for operand in operands {
                    let value = operand.eval(ctx)?;
                    let better = match num.order(value, best) {
                        Ordering::Greater => *greatest,
                        Ordering::Less => !*greatest,
                        Ordering::Equal => false,
                    };
                    if better {
                        best = value;
                    }
                }
                best
            }
            Expr::ToFloat(v, ty) => {
                let value = v.eval(ctx)?;
                let float = match ty {
                    Ty::Num(num) => num.to_float(value),
                    Ty::Str => OrderedFloat(float_of_text(symbol(value))?),
                    Ty::Bool | Ty::Id | Ty::Tuple(_) => {
                        unreachable!("typecheck rejects to_float of a bool, an id or a tuple")
                    }
                };
                <OrderedFloat<f64> as Native>::bits(float)
            }
            Expr::Ftoi(x, num) => of_int32(num.ftoi(x.eval(ctx)?)?),
            Expr::ToInteger(n, from, to) => from.to_integer(*to, n.eval(ctx)?)?,
            Expr::Tuple(fields) => {
                let mut slots = Row::new();
                for field in fields {
                    push(&mut slots, field.eval(ctx)?, field.wide());
                }
                of_tuple(&slots)
            }
            Expr::Proj(tuple, field) => tuple_field(tuple.eval(ctx)?, *field),
        })
    }

    /// Whether this expression's value takes two slots.
    fn wide(&self) -> bool {
        match self {
            Expr::Col(slot) => slot.col().wide,
            Expr::Const(c) => c.lit.wide(),
            Expr::Fold(num, ..) => num.wide(),
            Expr::Hash(_) | Expr::ToFloat(..) | Expr::IdLow(_) => true,
            Expr::Extremum(_, num, _) | Expr::ToInteger(_, _, num) => num.wide(),
            Expr::Proj(_, field) => field.wide,
            Expr::Ftoi(..)
            | Expr::Strlen(_)
            | Expr::Substr(..)
            | Expr::Ord(_)
            | Expr::ToString(..)
            | Expr::ToNumber(_)
            | Expr::Cat(_)
            | Expr::Hash128(_)
            | Expr::IdWith(..)
            | Expr::Tuple(_) => false,
        }
    }
}

/// The values of a `hash` or a `hash128`, each absorbed by the encoding of
/// its kind, or `None` where one has no value.
fn absorbed(fields: &[(Expr, Ty)], ctx: &Ctx<'_>) -> Option<Hasher> {
    let mut hasher = Hasher::new();
    for (field, ty) in fields {
        let value = field.eval(ctx)?;
        hasher = match ty {
            Ty::Num(num) => num.absorb(hasher, value),
            Ty::Str => hasher.text(symbol(value)),
            Ty::Bool => hasher.boolean(value != 0),
            Ty::Id => hasher.field(id(value)),
            Ty::Tuple(_) => unreachable!("typecheck rejects a hash of a tuple"),
        };
    }
    Some(hasher)
}

/// An equality or an ordering.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
enum Cmp {
    Eq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
}

/// A literal pattern, compiled on first use: one that does not compile
/// matches nothing.
#[derive(Debug, Serialize, Deserialize)]
struct Pattern {
    text: String,
    #[serde(skip)]
    regex: OnceLock<Option<Regex>>,
}

impl Pattern {
    fn regex(&self) -> Option<&Regex> {
        self.regex
            .get_or_init(|| Regex::new(&format!("^(?:{})$", self.text)).ok())
            .as_ref()
    }
}

/// A step's filter.
#[derive(Debug, Serialize, Deserialize)]
enum Pred {
    /// An equality or ordering between two values of type `Ty`.
    Compare(Cmp, Ty, Expr, Expr),
    /// `right` contains `left`'s text, or does not.
    Contains(bool, Expr, Expr),
    /// `right` matches a literal pattern whole, or does not.
    MatchLiteral(bool, Pattern, Expr),
    /// `right` matches `left`'s pattern whole, or does not.
    Match(bool, Expr, Expr),
}

fn compile_compare(
    op: &ComparisonOperator,
    left: &ArithmeticArgument,
    right: &ArithmeticArgument,
    types: &Types<'_>,
) -> Result<Pred, String> {
    let (l, ty) = compile(left, types)?;
    let (r, _) = compile(right, types)?;
    Ok(match op {
        ComparisonOperator::Contains { negated } => Pred::Contains(*negated, l, r),
        ComparisonOperator::Match { negated } => match (&left.init, left.rest.is_empty()) {
            (FactorArgument::Const(c), true) if c.ty() == &DataType::String => {
                let pattern = Pattern {
                    text: c.text().to_string(),
                    regex: OnceLock::new(),
                };
                Pred::MatchLiteral(*negated, pattern, r)
            }
            _ => Pred::Match(*negated, l, r),
        },
        ComparisonOperator::Equal => Pred::Compare(Cmp::Eq, ty, l, r),
        ComparisonOperator::NotEqual => Pred::Compare(Cmp::Ne, ty, l, r),
        ComparisonOperator::LessThan => Pred::Compare(Cmp::Lt, ty, l, r),
        ComparisonOperator::LessEqualThan => Pred::Compare(Cmp::Le, ty, l, r),
        ComparisonOperator::GreaterThan => Pred::Compare(Cmp::Gt, ty, l, r),
        ComparisonOperator::GreaterEqualThan => Pred::Compare(Cmp::Ge, ty, l, r),
    })
}

impl Pred {
    /// Whether this filter keeps a row: never when either side has no
    /// value, whatever the filter, so a negated one keeps nothing either.
    fn holds(&self, ctx: &Ctx<'_>) -> bool {
        self.test(ctx).unwrap_or(false)
    }

    fn test(&self, ctx: &Ctx<'_>) -> Option<bool> {
        use std::cmp::Ordering::*;
        Some(match self {
            Pred::Compare(op, ty, l, r) => {
                let (a, b) = (l.eval(ctx)?, r.eval(ctx)?);
                match op {
                    Cmp::Eq => a == b,
                    Cmp::Ne => a != b,
                    Cmp::Lt => order(ty, a, b) == Less,
                    Cmp::Le => order(ty, a, b) != Greater,
                    Cmp::Gt => order(ty, a, b) == Greater,
                    Cmp::Ge => order(ty, a, b) != Less,
                }
            }
            Pred::Contains(negated, needle, haystack) => {
                let (needle, haystack) = (needle.eval(ctx)?, haystack.eval(ctx)?);
                symbol(haystack).contains(symbol(needle)) != *negated
            }
            Pred::MatchLiteral(negated, pattern, haystack) => {
                let haystack = symbol(haystack.eval(ctx)?);
                pattern.regex().is_some_and(|re| re.is_match(haystack)) != *negated
            }
            Pred::Match(negated, pattern, haystack) => {
                let pattern = format!("^(?:{})$", symbol(pattern.eval(ctx)?));
                let haystack = symbol(haystack.eval(ctx)?);
                Regex::new(&pattern).is_ok_and(|re| re.is_match(haystack)) != *negated
            }
        })
    }
}

// =============================================================================
// The plan
// =============================================================================

/// One step of the plan, compiled: what it reads, what it computes, and
/// the collection it binds.
#[derive(Debug, Serialize, Deserialize)]
enum Step {
    /// A map and filter over one collection.
    Map {
        input: u64,
        output: u64,
        shape: Shape,
        key: Vec<Expr>,
        value: Vec<Expr>,
        preds: Vec<Pred>,
    },
    /// A join of two collections on their keys.
    Join {
        left: u64,
        right: u64,
        output: u64,
        key: Vec<Expr>,
        value: Vec<Expr>,
        preds: Vec<Pred>,
    },
    /// `right`'s pairs whose key `left` lacks, mapped.
    Antijoin {
        left: u64,
        right: u64,
        output: u64,
        key: Vec<Expr>,
        value: Vec<Expr>,
    },
    /// An aggregate expression's answer per group of `matches`, the
    /// braces' matches keyed by their group, then mapped: the expressions
    /// read the group's key and the answer, the answer row's one value.
    Aggregate {
        matches: u64,
        groups: Groups,
        output: u64,
        op: Agg,
        /// The matches' value column aggregated, and its type; none for a
        /// count.
        target: Option<(Col, Num)>,
        answer: Num,
        key: Vec<Expr>,
        value: Vec<Expr>,
        preds: Vec<Pred>,
    },
}

/// The groups an aggregate answers over no matches.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
enum Groups {
    /// None: a group without a match has no answer (`min`, `max`).
    None,
    /// The one empty group, for a count or sum without a group key.
    Unit,
    /// Every key of this key-only collection, for a grouped count or sum.
    Of(u64),
}

/// The aggregates the generic engine computes.
#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
enum Agg {
    Count,
    Sum,
    Min,
    Max,
    Mean,
}

impl Agg {
    fn name(self) -> &'static str {
        match self {
            Agg::Count => "count",
            Agg::Sum => "sum",
            Agg::Min => "min",
            Agg::Max => "max",
            Agg::Mean => "mean",
        }
    }
}

/// `share_maps` over one scope's steps: the outputs of the maps folded
/// into another, whose steps go.
fn share_in_scope(mut steps: Vec<&mut Step>, elsewhere: &HashSet<u64>) -> HashSet<u64> {
    let json = |value: &dyn erased::Json| value.json();
    // Each map's readers, and whether only joins and antijoins read it.
    let mut joined_only: HashMap<u64, bool> = HashMap::new();
    for step in &steps {
        match &**step {
            Step::Map { input, .. } => {
                joined_only.insert(*input, false);
            }
            Step::Join { left, right, .. } | Step::Antijoin { left, right, .. } => {
                joined_only.entry(*left).or_insert(true);
                joined_only.entry(*right).or_insert(true);
            }
            Step::Aggregate {
                matches, groups, ..
            } => {
                joined_only.insert(*matches, false);
                if let Groups::Of(groups) = groups {
                    joined_only.insert(*groups, false);
                }
            }
        }
    }
    // The maps by what they read, key and filter.
    let mut groups: HashMap<String, Vec<usize>> = HashMap::new();
    for (index, step) in steps.iter().enumerate() {
        if let Step::Map {
            input,
            output,
            shape,
            key,
            preds,
            ..
        } = &**step
            && joined_only.get(output) == Some(&true)
            && !elsewhere.contains(output)
        {
            let group = format!("{input}|{shape:?}|{}|{}", json(key), json(preds));
            groups.entry(group).or_default().push(index);
        }
    }
    // Each folded map's output: the shared one's, and where each of its
    // value columns is in the shared one's.
    let mut folded: HashMap<u64, (u64, Vec<Col>)> = HashMap::new();
    for members in groups.values().filter(|members| members.len() > 1) {
        let mut union: Vec<Expr> = Vec::new();
        let mut spelled: Vec<String> = Vec::new();
        let mut positions: Vec<Vec<usize>> = Vec::new();
        for &index in members {
            let Step::Map { value, .. } = &mut *steps[index] else {
                unreachable!("a group holds maps")
            };
            let mut at = Vec::with_capacity(value.len());
            for expr in value.drain(..) {
                let text = expr.json();
                match spelled.iter().position(|t| *t == text) {
                    Some(found) => at.push(found),
                    None => {
                        at.push(union.len());
                        spelled.push(text);
                        union.push(expr);
                    }
                }
            }
            positions.push(at);
        }
        let shared = match &*steps[members[0]] {
            Step::Map { output, .. } => *output,
            _ => unreachable!("a group holds maps"),
        };
        let mut start = 0;
        let cols: Vec<Col> = union
            .iter()
            .enumerate()
            .map(|(index, expr)| {
                let col = Col {
                    index,
                    at: start,
                    wide: expr.wide(),
                };
                start += 1 + usize::from(col.wide);
                col
            })
            .collect();
        for (&index, at) in members.iter().zip(positions) {
            let Step::Map { output, value, .. } = &mut *steps[index] else {
                unreachable!("a group holds maps")
            };
            folded.insert(*output, (shared, at.iter().map(|&i| cols[i]).collect()));
            if *output == shared {
                *value = std::mem::take(&mut union);
            }
        }
    }
    if folded.is_empty() {
        return HashSet::new();
    }
    for step in &mut steps {
        match &mut **step {
            Step::Join {
                left,
                right,
                key,
                value,
                preds,
                ..
            } => {
                let left_at = folded.get(left).cloned();
                let right_at = folded.get(right).cloned();
                let mut remap = |slot: &mut Slot| match slot {
                    Slot::Left(col) | Slot::Value(col) => {
                        if let Some((_, at)) = &left_at {
                            *col = at[col.index];
                        }
                    }
                    Slot::Right(col) => {
                        if let Some((_, at)) = &right_at {
                            *col = at[col.index];
                        }
                    }
                    Slot::Key(_) => {}
                };
                for expr in key.iter_mut().chain(value.iter_mut()) {
                    expr.slots_mut(&mut remap);
                }
                for pred in preds.iter_mut() {
                    pred.slots_mut(&mut remap);
                }
                if let Some((shared, _)) = left_at {
                    *left = shared;
                }
                if let Some((shared, _)) = right_at {
                    *right = shared;
                }
            }
            Step::Antijoin {
                left,
                right,
                key,
                value,
                ..
            } => {
                if let Some((shared, at)) = folded.get(right).cloned() {
                    let mut remap = |slot: &mut Slot| {
                        if let Slot::Value(col) = slot {
                            *col = at[col.index];
                        }
                    };
                    for expr in key.iter_mut().chain(value.iter_mut()) {
                        expr.slots_mut(&mut remap);
                    }
                    *right = shared;
                }
                // The keys an antijoin reads are the shared map's too.
                if let Some((shared, _)) = folded.get(left) {
                    *left = *shared;
                }
            }
            Step::Map { .. } | Step::Aggregate { .. } => {}
        }
    }
    folded
        .into_iter()
        .filter(|(output, (shared, _))| output != shared)
        .map(|(output, _)| output)
        .collect()
}

/// Spelling a plan's parts out, to compare them.
mod erased {
    pub trait Json {
        fn json(&self) -> String;
    }

    impl<T: serde::Serialize> Json for T {
        fn json(&self) -> String {
            serde_json::to_string(self).expect("a plan's parts serialize")
        }
    }
}
use erased::Json as _;

impl Expr {
    /// Every column this expression reads, to rewrite.
    fn slots_mut(&mut self, f: &mut impl FnMut(&mut Slot)) {
        match self {
            Expr::Col(slot) => f(slot),
            Expr::Const(_) => {}
            Expr::Fold(_, first, rest) => {
                first.slots_mut(f);
                for (_, expr) in rest {
                    expr.slots_mut(f);
                }
            }
            Expr::Strlen(e)
            | Expr::Ord(e)
            | Expr::ToString(e, _)
            | Expr::ToNumber(e)
            | Expr::ToFloat(e, _)
            | Expr::Ftoi(e, _)
            | Expr::ToInteger(e, _, _)
            | Expr::IdLow(e) => e.slots_mut(f),
            Expr::IdWith(id, width, low) => {
                id.slots_mut(f);
                width.0.slots_mut(f);
                low.0.slots_mut(f);
            }
            Expr::Proj(e, _) => e.slots_mut(f),
            Expr::Substr(a, b, c) => {
                a.slots_mut(f);
                b.slots_mut(f);
                c.slots_mut(f);
            }
            Expr::Cat(parts) | Expr::Tuple(parts) | Expr::Extremum(_, _, parts) => {
                for part in parts {
                    part.slots_mut(f);
                }
            }
            Expr::Hash(fields) | Expr::Hash128(fields) => {
                for (field, _) in fields {
                    field.slots_mut(f);
                }
            }
        }
    }
}

impl Pred {
    /// Every column this filter reads, to rewrite.
    fn slots_mut(&mut self, f: &mut impl FnMut(&mut Slot)) {
        match self {
            Pred::Compare(_, _, a, b) | Pred::Contains(_, a, b) | Pred::Match(_, a, b) => {
                a.slots_mut(f);
                b.slots_mut(f);
            }
            Pred::MatchLiteral(_, _, e) => e.slots_mut(f),
        }
    }
}

impl std::fmt::Debug for Shape {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Shape::Row => "Row",
            Shape::Kv => "Kv",
            Shape::Join => "Join",
        })
    }
}

/// A relation a stratum binds: the union of its earlier binding (when it
/// has one) and its head collections, deduplicated, or, for a lattice
/// relation, merged.
#[derive(Debug, Serialize, Deserialize)]
struct Head {
    relation: u64,
    earlier: bool,
    parts: Vec<u64>,
    lattice: Option<Merge>,
}

/// A lattice relation's merge: of the rows that agree on every other
/// column, the one with the least (or greatest) value at `col`, a number
/// or a string compared by its text.
#[derive(Debug, Serialize, Deserialize)]
struct Merge {
    col: Col,
    greatest: bool,
    ty: Ty,
}

#[derive(Debug, Serialize, Deserialize)]
struct Stratum {
    prelude: Vec<Step>,
    /// A recursive stratum's loop: what enters it, its feedback relations,
    /// its body, and what leaves it.
    recursion: Option<Recursion>,
    heads: Vec<Head>,
}

#[derive(Debug, Serialize, Deserialize)]
struct Recursion {
    enter: Vec<u64>,
    feedback: Vec<u64>,
    body: Vec<Step>,
    leave: Vec<u64>,
}

impl Recursion {
    /// The collections the loop's body arranges by key: to join on, and
    /// the rows an antijoin keeps.
    fn joined(&self) -> HashSet<u64> {
        self.body
            .iter()
            .flat_map(|step| match step {
                Step::Join { left, right, .. } => vec![*left, *right],
                Step::Antijoin { right, .. } => vec![*right],
                Step::Map { .. } | Step::Aggregate { .. } => vec![],
            })
            .collect()
    }
}

/// An input relation: its collection, and its inline facts.
#[derive(Serialize, Deserialize)]
struct InputPlan {
    relation: u64,
    facts: Vec<Vec<Lit>>,
}

#[derive(Serialize, Deserialize)]
struct Output {
    relation: u64,
}

/// The program, planned and compiled: what every worker builds its
/// dataflow from.
#[derive(Serialize, Deserialize)]
struct Plan {
    inputs: Vec<InputPlan>,
    strata: Vec<Stratum>,
    outputs: Vec<Output>,
    /// The relations the program holds to a number of rows (`.limitsize`).
    limits: Vec<Limit>,
    /// What each collection is, to name the operators built of it: a
    /// relation's name, or the expression of relations a step computes.
    #[serde(default)]
    labels: HashMap<u64, String>,
}

/// A relation the program holds to `rows` (`.limitsize R(n=rows)`): once
/// it holds more, the engine cuts every loop and ends the commit as
/// stopped, rather than derive a fixpoint the program has said it will
/// not use. The count, the cut and what the outputs are worth afterwards
/// are the fork's (`flowlog_runtime::limit`), as a compiled engine's are.
#[derive(Serialize, Deserialize)]
struct Limit {
    relation: u64,
    name: String,
    rows: i64,
}

/// The relations `program` holds to a number of rows (`.limitsize`), by
/// name.
pub fn limitsizes(program: &Program) -> Vec<(String, i64)> {
    limits(program)
        .into_iter()
        .map(|limit| (limit.name, limit.rows))
        .collect()
}

/// The relations `program` holds to a number of rows (`.limitsize`).
fn limits(program: &Program) -> Vec<Limit> {
    program
        .relations()
        .iter()
        .filter_map(|relation| {
            relation.limitsize().map(|rows| Limit {
                relation: relation.fingerprint(),
                name: relation.raw_name().to_string(),
                rows: i64::try_from(rows).unwrap_or(i64::MAX),
            })
        })
        .collect()
}

fn column(data_type: &DataType) -> Result<Column, String> {
    crate::column(data_type).ok_or_else(|| format!("argus exchanges no `{data_type}` columns"))
}

impl Plan {
    fn new(program: &Program, planner: &ProgramPlanner) -> Result<Self, String> {
        let mut types: HashMap<u64, (Vec<Ty>, Vec<Ty>)> = HashMap::new();
        let relation = |fp: u64| {
            program
                .relations()
                .iter()
                .find(|r| r.fingerprint() == fp)
                .ok_or_else(|| format!("planner error: no relation 0x{fp:016x}"))
        };
        let declared = |fp: u64| -> Result<Vec<Ty>, String> {
            relation(fp)?.data_type().iter().map(Ty::of).collect()
        };

        let mut inputs = Vec::new();
        for relation in program.edbs() {
            let row = relation
                .data_type()
                .iter()
                .map(Ty::of)
                .collect::<Result<Vec<_>, _>>()?;
            types.insert(relation.fingerprint(), (Vec::new(), row));
            let facts = match program.facts().get(relation.name()) {
                Some(facts) => facts
                    .iter()
                    .map(|fact| {
                        fact.columns
                            .iter()
                            .map(Lit::of)
                            .collect::<Result<Vec<_>, _>>()
                    })
                    .collect::<Result<Vec<_>, _>>()?,
                None => Vec::new(),
            };
            if relation.has_input() {
                relation
                    .data_type()
                    .iter()
                    .map(column)
                    .collect::<Result<Vec<_>, _>>()?;
            }
            inputs.push(InputPlan {
                relation: relation.fingerprint(),
                facts,
            });
        }

        let mut strata = Vec::new();
        for stratum in planner.strata() {
            let prelude = stratum
                .non_recursive_transformations()
                .iter()
                .map(|tx| step(tx, &mut types))
                .collect::<Result<Vec<_>, _>>()?;
            let recursion =
                if stratum.is_recursive() && !stratum.recursion_leave_collections().is_empty() {
                    // A feedback relation is read before its head binds it:
                    // its type is its declaration's.
                    for fp in stratum.recursion_feedback_collections() {
                        types.insert(*fp, (Vec::new(), declared(*fp)?));
                    }
                    let body = stratum
                        .recursive_transformations()
                        .iter()
                        .map(|tx| step(tx, &mut types))
                        .collect::<Result<Vec<_>, _>>()?;
                    Some(Recursion {
                        enter: stratum.recursion_enter_collections().to_vec(),
                        feedback: stratum.recursion_feedback_collections().to_vec(),
                        body,
                        leave: stratum.recursion_leave_collections().to_vec(),
                    })
                } else {
                    None
                };
            let mut heads = Vec::new();
            for (idb, binding) in stratum.relation_bindings() {
                let row = declared(*idb)?;
                let lattice = match relation(*idb)?.lattice() {
                    None => None,
                    Some((position, lattice)) => Some(Merge {
                        col: Col::of(&row, position).ok_or_else(|| {
                            format!("planner error: lattice column {position} of a relation")
                        })?,
                        greatest: matches!(lattice, flowlog_parser::Lattice::Max),
                        ty: match &row[position] {
                            ty @ (Ty::Num(_) | Ty::Str) => ty.clone(),
                            _ => {
                                return Err(format!(
                                    "the lattice column of `{}` is neither a number nor a \
                                     string",
                                    relation(*idb)?.raw_name()
                                ));
                            }
                        },
                    }),
                };
                // A binding's seed is its own relation's earlier binding:
                // an input's, an earlier stratum's, or, in a loop, the one
                // that entered it.
                let earlier = match binding.seed() {
                    None => false,
                    Some(seed) if seed == *idb => true,
                    Some(seed) => {
                        return Err(format!(
                            "planner error: relation 0x{idb:016x} is seeded by another, \
                             0x{seed:016x}"
                        ));
                    }
                };
                types.insert(*idb, (Vec::new(), row));
                heads.push(Head {
                    relation: *idb,
                    earlier,
                    parts: binding.inputs().to_vec(),
                    lattice,
                });
            }
            strata.push(Stratum {
                prelude,
                recursion,
                heads,
            });
        }

        let outputs = program
            .output_idbs()
            .into_iter()
            .map(|relation| {
                relation
                    .data_type()
                    .iter()
                    .map(column)
                    .collect::<Result<Vec<_>, String>>()?;
                Ok(Output {
                    relation: relation.fingerprint(),
                })
            })
            .collect::<Result<Vec<_>, String>>()?;

        let mut plan = Plan {
            inputs,
            strata,
            outputs,
            limits: limits(program),
            labels: HashMap::new(),
        };
        plan.share_maps();
        plan.label(program);
        Ok(plan)
    }

    /// Maps of one collection by the same key and filters, whose outputs
    /// only joins and antijoins read, as one: each was arranged apart,
    /// the same rows by the same key held once per value it kept. The
    /// shared map keeps every column any of them kept, and each reader is
    /// remapped to its columns there. A row the union keeps apart joins
    /// more than once, which the heads' deduplication absorbs.
    fn share_maps(&mut self) {
        let mut outer: Vec<&mut Step> = Vec::new();
        let mut loops: Vec<Vec<&mut Step>> = Vec::new();
        // An output a head, a loop or the program reads is not only a
        // join's.
        let mut elsewhere: HashSet<u64> = HashSet::new();
        for stratum in &self.strata {
            for head in &stratum.heads {
                elsewhere.extend(head.parts.iter().copied());
            }
            if let Some(recursion) = &stratum.recursion {
                elsewhere.extend(recursion.enter.iter().copied());
                elsewhere.extend(recursion.feedback.iter().copied());
                elsewhere.extend(recursion.leave.iter().copied());
            }
        }
        elsewhere.extend(self.outputs.iter().map(|o| o.relation));
        for stratum in &mut self.strata {
            outer.extend(stratum.prelude.iter_mut());
            if let Some(recursion) = &mut stratum.recursion {
                loops.push(recursion.body.iter_mut().collect());
            }
        }
        // A scope's maps go from that scope only: a loop's body may compute
        // what an outer scope does, under the same fingerprint.
        let outer_dropped = share_in_scope(outer, &elsewhere);
        let loops_dropped: Vec<HashSet<u64>> = loops
            .into_iter()
            .map(|body| share_in_scope(body, &elsewhere))
            .collect();
        let kept = |dropped: &HashSet<u64>| {
            let dropped = dropped.clone();
            move |step: &Step| !matches!(step, Step::Map { output, .. } if dropped.contains(output))
        };
        let mut loops_dropped = loops_dropped.into_iter();
        for stratum in &mut self.strata {
            stratum.prelude.retain(kept(&outer_dropped));
            if let Some(recursion) = &mut stratum.recursion {
                let dropped = loops_dropped.next().expect("a dropped set per loop");
                recursion.body.retain(kept(&dropped));
            }
        }
    }

    /// Names every collection: a relation by its name, a step's output by
    /// what it computes of its inputs (`σ` a map, by the positions of the
    /// columns it is keyed by, `⋈` a join, `▷` the rows of one an antijoin
    /// keeps), each named at most so long.
    fn label(&mut self, program: &Program) {
        const LONGEST: usize = 100;
        let mut labels: HashMap<u64, String> = program
            .relations()
            .iter()
            .map(|r| (r.fingerprint(), r.name().to_string()))
            .collect();
        let steps = self.strata.iter().flat_map(|stratum| {
            stratum
                .prelude
                .iter()
                .chain(stratum.recursion.iter().flat_map(|r| r.body.iter()))
        });
        for step in steps {
            let name = |fp: &u64| match labels.get(fp) {
                Some(label) if label.chars().count() > LONGEST => {
                    format!("{}…", label.chars().take(LONGEST).collect::<String>())
                }
                Some(label) => label.clone(),
                None => format!("0x{fp:016x}"),
            };
            let (output, label) = match step {
                Step::Map {
                    input, output, key, ..
                } if !key.is_empty() => {
                    // The columns it is keyed by, each by its position.
                    let columns: Vec<String> = key
                        .iter()
                        .map(|expr| match expr {
                            Expr::Col(Slot::Value(col)) => col.index.to_string(),
                            Expr::Col(Slot::Key(col)) => format!("k{}", col.index),
                            _ => "…".to_string(),
                        })
                        .collect();
                    (
                        *output,
                        format!("σ({} by {})", name(input), columns.join(",")),
                    )
                }
                Step::Map { input, output, .. } => (*output, format!("σ({})", name(input))),
                Step::Join {
                    left,
                    right,
                    output,
                    ..
                } => (*output, format!("({} ⋈ {})", name(left), name(right))),
                Step::Antijoin {
                    left,
                    right,
                    output,
                    ..
                } => (*output, format!("({} ▷ {})", name(right), name(left))),
                Step::Aggregate {
                    matches,
                    output,
                    op,
                    ..
                } => (*output, format!("{}({})", op.name(), name(matches))),
            };
            labels.entry(output).or_insert(label);
        }
        self.labels = labels;
    }

    /// Whether a count or sum without a group key reads the unit row.
    fn needs_unit(&self) -> bool {
        self.strata.iter().any(|stratum| {
            stratum
                .prelude
                .iter()
                .chain(stratum.recursion.iter().flat_map(|r| r.body.iter()))
                .any(|step| {
                    matches!(
                        step,
                        Step::Aggregate {
                            groups: Groups::Unit,
                            ..
                        }
                    )
                })
        })
    }
}

/// Compiles one transformation, recording its output's types.
fn step(tx: &Transformation, types: &mut HashMap<u64, (Vec<Ty>, Vec<Ty>)>) -> Result<Step, String> {
    let of = |fp: u64, types: &HashMap<u64, (Vec<Ty>, Vec<Ty>)>| {
        types
            .get(&fp)
            .cloned()
            .ok_or_else(|| format!("planner error: collection 0x{fp:016x} read before it is bound"))
    };
    let output = tx.output();
    let keyed = matches!(
        tx,
        Transformation::RowToKv { .. }
            | Transformation::KvToKv { .. }
            | Transformation::JnToKv { .. }
            | Transformation::NJnToKv { .. }
            | Transformation::AggToKv { .. }
    );
    let flow = tx.flow();
    let compile_all = |args: &[ArithmeticArgument], t: &Types<'_>| {
        args.iter()
            .map(|a| compile(a, t))
            .collect::<Result<Vec<_>, _>>()
    };
    let split =
        |compiled: Vec<(Expr, Ty)>| -> (Vec<Expr>, Vec<Ty>) { compiled.into_iter().unzip() };

    let (step, key_types, value_types) = match tx {
        Transformation::RowToRow { input, .. }
        | Transformation::RowToKv { input, .. }
        | Transformation::KvToRow { input, .. }
        | Transformation::KvToKv { input, .. } => {
            let shape = match tx {
                Transformation::RowToRow { .. } | Transformation::RowToKv { .. } => Shape::Row,
                _ => Shape::Kv,
            };
            let (key_in, value_in) = of(input.fingerprint(), types)?;
            let t = Types {
                shape,
                key: &key_in,
                value: &value_in,
                right_value: &[],
            };
            let (key, key_types) = if keyed {
                split(compile_all(flow.key(), &t)?)
            } else {
                (Vec::new(), Vec::new())
            };
            let (value, value_types) = if keyed && output.is_k_only() {
                (Vec::new(), Vec::new())
            } else {
                split(compile_all(flow.value(), &t)?)
            };
            let preds = predicates(flow, &t)?;
            (
                Step::Map {
                    input: input.fingerprint(),
                    output: output.fingerprint(),
                    shape,
                    key,
                    value,
                    preds,
                },
                key_types,
                value_types,
            )
        }
        Transformation::JnToRow {
            input: (left, right),
            ..
        }
        | Transformation::JnToKv {
            input: (left, right),
            ..
        } => {
            let (left_key, left_value) = of(left.fingerprint(), types)?;
            let (_, right_value) = of(right.fingerprint(), types)?;
            let t = Types {
                shape: Shape::Join,
                key: &left_key,
                value: &left_value,
                right_value: &right_value,
            };
            let (key, key_types) = if keyed {
                split(compile_all(flow.key(), &t)?)
            } else {
                (Vec::new(), Vec::new())
            };
            let (value, value_types) = if keyed && output.is_k_only() {
                (Vec::new(), Vec::new())
            } else {
                split(compile_all(flow.value(), &t)?)
            };
            let preds = predicates(flow, &t)?;
            (
                Step::Join {
                    left: left.fingerprint(),
                    right: right.fingerprint(),
                    output: output.fingerprint(),
                    key,
                    value,
                    preds,
                },
                key_types,
                value_types,
            )
        }
        Transformation::NJnToRow {
            input: (left, right),
            ..
        }
        | Transformation::NJnToKv {
            input: (left, right),
            ..
        } => {
            let (right_key, right_value) = of(right.fingerprint(), types)?;
            let t = Types {
                shape: Shape::Kv,
                key: &right_key,
                value: &right_value,
                right_value: &[],
            };
            let (key, key_types) = if keyed {
                split(compile_all(flow.key(), &t)?)
            } else {
                (Vec::new(), Vec::new())
            };
            let (value, value_types) = if keyed && output.is_k_only() {
                (Vec::new(), Vec::new())
            } else {
                split(compile_all(flow.value(), &t)?)
            };
            (
                Step::Antijoin {
                    left: left.fingerprint(),
                    right: right.fingerprint(),
                    output: output.fingerprint(),
                    key,
                    value,
                },
                key_types,
                value_types,
            )
        }
        Transformation::AggToRow {
            input: (matches, groups),
            ..
        }
        | Transformation::AggToKv {
            input: (matches, groups),
            ..
        } => {
            let TransformationFlow::Aggregate {
                operator,
                target,
                ty,
                ..
            } = flow
            else {
                return Err("planner error: an aggregate step without an aggregate".into());
            };
            let (match_key, match_value) = of(matches.fingerprint(), types)?;
            let answer = match Ty::of(ty)? {
                Ty::Num(num) => num,
                _ => {
                    return Err(format!(
                        "the generic engine computes no `{operator}` answering a `{ty}`"
                    ));
                }
            };
            let op = match operator {
                AggregationOperator::Count => Agg::Count,
                AggregationOperator::Sum => Agg::Sum,
                AggregationOperator::Min => Agg::Min,
                AggregationOperator::Max => Agg::Max,
                AggregationOperator::Mean if answer.float() => Agg::Mean,
                AggregationOperator::Mean => {
                    return Err(format!("planner error: a `mean` answering a `{ty}`"));
                }
            };
            let target = match target {
                None => None,
                Some(TransformationArgument::KV((false, i))) => match match_value.get(*i) {
                    Some(Ty::Num(num)) => Col::of(&match_value, *i).map(|col| (col, *num)),
                    _ => None,
                },
                Some(_) => None,
            };
            // A count reads no target; every other aggregate reads one of
            // its answer's type, but a mean, which answers a float over any.
            let typed = match (op, target) {
                (Agg::Count, _) => true,
                (Agg::Mean, Some(_)) => true,
                (_, Some((_, num))) => num == answer,
                (_, None) => false,
            };
            if !typed {
                return Err(format!(
                    "planner error: `{operator}`'s target is not a number the matches hold, \
                     answering a `{ty}`"
                ));
            }
            let groups = match groups {
                Some(groups) => Groups::Of(groups.fingerprint()),
                None if operator.defined_on_empty() && match_key.is_empty() => Groups::Unit,
                None => Groups::None,
            };
            let answer_row = [Ty::Num(answer)];
            let t = Types {
                shape: Shape::Kv,
                key: &match_key,
                value: &answer_row,
                right_value: &[],
            };
            let (key, key_types) = if keyed {
                split(compile_all(flow.key(), &t)?)
            } else {
                (Vec::new(), Vec::new())
            };
            let (value, value_types) = if keyed && output.is_k_only() {
                (Vec::new(), Vec::new())
            } else {
                split(compile_all(flow.value(), &t)?)
            };
            let preds = predicates(flow, &t)?;
            (
                Step::Aggregate {
                    matches: matches.fingerprint(),
                    groups,
                    output: output.fingerprint(),
                    op,
                    target,
                    answer,
                    key,
                    value,
                    preds,
                },
                key_types,
                value_types,
            )
        }
    };
    types.insert(output.fingerprint(), (key_types, value_types));
    Ok(step)
}

/// A step's equality constraints, then its comparisons, as filters, in
/// the order a compiled engine tests them. The order decides only how
/// soon a row is dropped, not whether: a comparison with no value keeps
/// nothing, so `R("div", a, b), a / b > 1` drops `R("skip", 1, 0)` either
/// way.
fn predicates(flow: &TransformationFlow, t: &Types<'_>) -> Result<Vec<Pred>, String> {
    let mut preds = Vec::new();
    if let TransformationFlow::KVToKV { constraints, .. } = flow {
        for (arg, c) in constraints.constant_eq_constraints().iter() {
            let (slot, ty) = t.slot(arg)?;
            preds.push(Pred::Compare(
                Cmp::Eq,
                ty,
                Expr::Col(slot),
                Expr::Const(Const::new(Lit::of(c)?)),
            ));
        }
        for (a, b) in constraints.variable_eq_constraints().iter() {
            let (slot_a, ty) = t.slot(a)?;
            let (slot_b, _) = t.slot(b)?;
            preds.push(Pred::Compare(
                Cmp::Eq,
                ty,
                Expr::Col(slot_a),
                Expr::Col(slot_b),
            ));
        }
    }
    for compare in flow.compares() {
        preds.push(compile_compare(
            compare.operator(),
            compare.left(),
            compare.right(),
            t,
        )?);
    }
    Ok(preds)
}

// =============================================================================
// The dataflow
// =============================================================================

type Coll<'scope, T> = VecCollection<'scope, T, Kv, Diff>;

/// A row as an arrangement holds it: its slots, borrowed from the batch
/// that holds every row's slots end to end. Ordered as a `Row` is, so a
/// batch sorted by rows is sorted by these.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct RowRef<'a>(&'a [u32]);

impl<'a> PartialEq<&'a Row> for RowRef<'a> {
    fn eq(&self, other: &&'a Row) -> bool {
        self.0 == other.as_slice()
    }
}

/// A batch's rows, end to end: four bytes a slot and four a row. A `Row`
/// in a vector takes 24 bytes, and one of more than four slots another
/// allocation; arranged rows are most of what an engine holds.
#[derive(Default)]
struct Rows {
    ends: Vec<u32>,
    slots: Vec<u32>,
}

impl Rows {
    fn push_slots(&mut self, slots: &[u32]) {
        self.slots.extend_from_slice(slots);
        let end = u32::try_from(self.slots.len()).expect("a batch holds fewer than 2^32 slots");
        self.ends.push(end);
    }
}

impl PushInto<Row> for Rows {
    fn push_into(&mut self, row: Row) {
        self.push_slots(&row);
    }
}

impl BatchContainer for Rows {
    type Owned = Row;
    type ReadItem<'a> = RowRef<'a>;

    fn into_owned(item: RowRef<'_>) -> Row {
        Row::from_slice(item.0)
    }

    fn clone_onto(item: RowRef<'_>, other: &mut Row) {
        other.clear();
        other.extend_from_slice(item.0);
    }

    fn push_ref(&mut self, item: RowRef<'_>) {
        self.push_slots(item.0);
    }

    fn push_own(&mut self, item: &Row) {
        self.push_slots(item);
    }

    fn clear(&mut self) {
        self.ends.clear();
        self.slots.clear();
    }

    fn with_capacity(size: usize) -> Self {
        Rows {
            ends: Vec::with_capacity(size),
            slots: Vec::with_capacity(size * 2),
        }
    }

    fn merge_capacity(a: &Self, b: &Self) -> Self {
        Rows {
            ends: Vec::with_capacity(a.ends.len() + b.ends.len()),
            slots: Vec::with_capacity(a.slots.len() + b.slots.len()),
        }
    }

    fn reborrow<'b, 'a: 'b>(item: RowRef<'a>) -> RowRef<'b> {
        item
    }

    fn index(&self, index: usize) -> RowRef<'_> {
        let start = match index {
            0 => 0,
            _ => self.ends[index - 1] as usize,
        };
        RowRef(&self.slots[start..self.ends[index] as usize])
    }

    fn len(&self) -> usize {
        self.ends.len()
    }
}

/// A key and value as an arrangement of whole updates holds them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct PairRef<'a>(&'a [u32], &'a [u32]);

impl<'a> PartialEq<&'a Kv> for PairRef<'a> {
    fn eq(&self, other: &&'a Kv) -> bool {
        self.0 == other.0.as_slice() && self.1 == other.1.as_slice()
    }
}

/// A batch's key and value pairs, end to end, as `Rows` holds rows: what
/// a relation's deduplication arranges, every row the relation derives.
#[derive(Default)]
struct Pairs {
    splits: Vec<u32>,
    ends: Vec<u32>,
    slots: Vec<u32>,
}

impl Pairs {
    fn push_slots(&mut self, key: &[u32], value: &[u32]) {
        self.slots.extend_from_slice(key);
        let split = u32::try_from(self.slots.len()).expect("a batch holds fewer than 2^32 slots");
        self.slots.extend_from_slice(value);
        let end = u32::try_from(self.slots.len()).expect("a batch holds fewer than 2^32 slots");
        self.splits.push(split);
        self.ends.push(end);
    }
}

impl PushInto<Kv> for Pairs {
    fn push_into(&mut self, (key, value): Kv) {
        self.push_slots(&key, &value);
    }
}

impl BatchContainer for Pairs {
    type Owned = Kv;
    type ReadItem<'a> = PairRef<'a>;

    fn into_owned(item: PairRef<'_>) -> Kv {
        (Row::from_slice(item.0), Row::from_slice(item.1))
    }

    fn clone_onto(item: PairRef<'_>, other: &mut Kv) {
        other.0.clear();
        other.0.extend_from_slice(item.0);
        other.1.clear();
        other.1.extend_from_slice(item.1);
    }

    fn push_ref(&mut self, item: PairRef<'_>) {
        self.push_slots(item.0, item.1);
    }

    fn push_own(&mut self, item: &Kv) {
        self.push_slots(&item.0, &item.1);
    }

    fn clear(&mut self) {
        self.splits.clear();
        self.ends.clear();
        self.slots.clear();
    }

    fn with_capacity(size: usize) -> Self {
        Pairs {
            splits: Vec::with_capacity(size),
            ends: Vec::with_capacity(size),
            slots: Vec::with_capacity(size * 3),
        }
    }

    fn merge_capacity(a: &Self, b: &Self) -> Self {
        Pairs {
            splits: Vec::with_capacity(a.ends.len() + b.ends.len()),
            ends: Vec::with_capacity(a.ends.len() + b.ends.len()),
            slots: Vec::with_capacity(a.slots.len() + b.slots.len()),
        }
    }

    fn reborrow<'b, 'a: 'b>(item: PairRef<'a>) -> PairRef<'b> {
        item
    }

    fn index(&self, index: usize) -> PairRef<'_> {
        let start = match index {
            0 => 0,
            _ => self.ends[index - 1] as usize,
        };
        let (split, end) = (self.splits[index] as usize, self.ends[index] as usize);
        PairRef(&self.slots[start..split], &self.slots[split..end])
    }

    fn len(&self) -> usize {
        self.ends.len()
    }
}

/// How an engine's arrangements lay out their updates: rows end to end.
type RowLayout<T> = (Rows, Rows, Vec<T>, Vec<Diff>, OffsetList);
type KeyLayout<T> = (Rows, Vec<()>, Vec<T>, Vec<Diff>, OffsetList);
type Trace<T> = TraceAgent<Spine<Rc<OrdValBatch<RowLayout<T>>>>>;
type RowBuilder<T> = RcBuilder<OrdValBuilder<RowLayout<T>, Vec<((Row, Row), T, Diff)>>>;
type KeySpine<T> = Spine<Rc<OrdKeyBatch<KeyLayout<T>>>>;
type KeyBuilder<T> = RcBuilder<OrdKeyBuilder<KeyLayout<T>, Vec<((Row, ()), T, Diff)>>>;
type PairLayout<T> = (Pairs, Vec<()>, Vec<T>, Vec<Diff>, OffsetList);
type PairSpine<T> = Spine<Rc<OrdKeyBatch<PairLayout<T>>>>;
type PairBuilder<T> = RcBuilder<OrdKeyBuilder<PairLayout<T>, Vec<((Kv, ()), T, Diff)>>>;

/// A scope's time: the outer epoch, or a loop's inside it. Either is an
/// epoch and a round of it, which a row budget counts by.
trait Time: Timestamp + Lattice + Ord + Refines<Epoch> + Round {}
impl<T: Timestamp + Lattice + Ord + Refines<Epoch> + Round> Time for T {}

/// An arrangement a join reads: one built in this scope, or one built
/// outside a loop and entered into it, which the loop reads without
/// arranging its rows again.
enum Arr<'scope, T: Time> {
    Own(Arranged<'scope, Trace<T>>),
    Entered(Arranged<'scope, TraceEnter<Trace<Epoch>, T>>),
}

impl<T: Time> Clone for Arr<'_, T> {
    fn clone(&self) -> Self {
        match self {
            Arr::Own(arranged) => Arr::Own(arranged.clone()),
            Arr::Entered(arranged) => Arr::Entered(arranged.clone()),
        }
    }
}

/// The distinct keys of a collection, arranged: what an antijoin's rows
/// are checked against.
type Keys<'scope, T> = Arranged<'scope, TraceAgent<KeySpine<T>>>;

/// The collections a scope has bound, by fingerprint, and the arrangements
/// built of them, or entered, so far.
struct Env<'scope, T: Time> {
    collections: HashMap<u64, Coll<'scope, T>>,
    arranged: HashMap<u64, Arr<'scope, T>>,
    keys: HashMap<u64, Keys<'scope, T>>,
    labels: &'static HashMap<u64, String>,
    /// One empty row, from the first epoch on: the group a count or sum
    /// without a group key answers zero for over no matches.
    unit: Option<Coll<'scope, T>>,
}

impl<'scope, T: Time> Env<'scope, T> {
    fn new(labels: &'static HashMap<u64, String>, unit: Option<Coll<'scope, T>>) -> Self {
        Env {
            collections: HashMap::new(),
            arranged: HashMap::new(),
            keys: HashMap::new(),
            labels,
            unit,
        }
    }

    /// What the collection `fp` is, to name an operator by (`Plan::label`).
    fn label(&self, fp: u64) -> String {
        self.labels
            .get(&fp)
            .cloned()
            .unwrap_or_else(|| format!("0x{fp:016x}"))
    }

    fn get(&self, fp: u64) -> Coll<'scope, T> {
        self.collections
            .get(&fp)
            .cloned()
            .unwrap_or_else(|| panic!("planner error: collection 0x{fp:016x} is unbound"))
    }

    fn arrangement(&mut self, fp: u64) -> Arr<'scope, T> {
        if let Some(arranged) = self.arranged.get(&fp) {
            return arranged.clone();
        }
        let arranged = Arr::Own(
            self.get(fp)
                .arrange_named::<ValBatcher<Row, Row, T, Diff>, RowBuilder<T>, _>(&format!(
                    "Arrange {}",
                    self.label(fp)
                )),
        );
        self.arranged.insert(fp, arranged.clone());
        arranged
    }

    /// The keys `fp`'s rows hold, each once: an antijoin subtracts the
    /// semijoin, which a key held twice would subtract twice. Built once
    /// for every antijoin that negates the same collection.
    fn keys(&mut self, fp: u64) -> Keys<'scope, T> {
        if let Some(keys) = self.keys.get(&fp) {
            return keys.clone();
        }
        let keys = self
            .get(fp)
            .map(|(k, _)| k)
            .arrange_named::<KeyBatcher<Row, T, Diff>, KeyBuilder<T>, KeySpine<T>>(&format!(
                "Arrange the keys of {}",
                self.label(fp)
            ))
            .reduce_abelian::<_, KeyBuilder<T>, KeySpine<T>, _, _>(
                &format!("The distinct keys of {}", self.label(fp)),
                |_key, _input, output| output.push(((), 1)),
                |rows, key: RowRef<'_>, updates| {
                    rows.clear();
                    rows.extend(
                        updates
                            .drain(..)
                            .map(|(v, t, r)| ((Row::from_slice(key.0), v), t, r)),
                    );
                },
            );
        self.keys.insert(fp, keys.clone());
        keys
    }

    fn bind(&mut self, fp: u64, collection: Coll<'scope, T>) {
        self.arranged.remove(&fp);
        self.keys.remove(&fp);
        self.collections.insert(fp, collection);
    }
}

impl<'scope> Env<'scope, Epoch> {
    /// `fp`'s arrangement in this outer scope, as a loop enters it.
    fn outer_arrangement(&mut self, fp: u64) -> Arranged<'scope, Trace<Epoch>> {
        match self.arrangement(fp) {
            Arr::Own(arranged) => arranged,
            Arr::Entered(_) => unreachable!("an outer scope enters nothing"),
        }
    }
}

/// `collection` flat-mapped by `logic`, in an operator named `name`: a
/// profile (`crate::profile`) reports the time each map took by it.
fn flat_map_named<'scope, T: Time, I>(
    collection: Coll<'scope, T>,
    name: &str,
    mut logic: impl FnMut(Kv) -> I + 'static,
) -> Coll<'scope, T>
where
    I: IntoIterator<Item = Kv>,
{
    use flowlog_runtime::timely::dataflow::channels::pact::Pipeline;
    use flowlog_runtime::timely::dataflow::operators::Operator;
    collection
        .inner
        .unary(Pipeline, name, move |_, _| {
            move |input, output| {
                input.for_each_time(|time, data| {
                    output.session(&time).give_iterator(
                        data.flat_map(|batch| batch.drain(..))
                            .flat_map(|(kv, t, r)| {
                                logic(kv).into_iter().map(move |out| (out, t.clone(), r))
                            }),
                    );
                });
            }
        })
        .as_collection()
}

/// `left` joined with `right` on their keys, each match mapped by `logic`.
fn join<'scope, T: Time>(
    left: Arr<'scope, T>,
    right: Arr<'scope, T>,
    logic: impl Fn(&[u32], &[u32], &[u32]) -> Option<Kv> + Clone + 'static,
) -> Coll<'scope, T> {
    let logic = move |k: RowRef<'_>, lv: RowRef<'_>, rv: RowRef<'_>| logic(k.0, lv.0, rv.0);
    match (left, right) {
        (Arr::Own(l), Arr::Own(r)) => l.join_core(r, logic),
        (Arr::Own(l), Arr::Entered(r)) => l.join_core(r, logic),
        (Arr::Entered(l), Arr::Own(r)) => l.join_core(r, logic),
        (Arr::Entered(l), Arr::Entered(r)) => l.join_core(r, logic),
    }
}

/// `exprs`' values, or `None` when any has none.
fn project(exprs: &[Expr], ctx: &Ctx<'_>) -> Option<Row> {
    let mut row = Row::new();
    for expr in exprs {
        push(&mut row, expr.eval(ctx)?, expr.wide());
    }
    Some(row)
}

/// The pair a step derives from the row `ctx` reads: its `key` and `value`
/// projections, when every filter in `preds` keeps the row and every
/// expression has a value.
fn derive(preds: &[Pred], key: &[Expr], value: &[Expr], ctx: &Ctx<'_>) -> Option<Kv> {
    if !preds.iter().all(|p| p.holds(ctx)) {
        return None;
    }
    Some((project(key, ctx)?, project(value, ctx)?))
}

/// Builds `step` in `env`.
fn build_step<'scope, T: Time>(env: &mut Env<'scope, T>, step: &'static Step) {
    match step {
        Step::Map {
            input,
            output,
            shape,
            key,
            value,
            preds,
        } => {
            let shape = *shape;
            let name = env.label(*output);
            let mapped = flat_map_named(env.get(*input), &name, move |(k, v)| {
                let ctx = match shape {
                    Shape::Row => Ctx {
                        key: &[],
                        value: &v,
                        left: &[],
                        right: &[],
                    },
                    _ => Ctx {
                        key: &k,
                        value: &v,
                        left: &[],
                        right: &[],
                    },
                };
                derive(preds, key, value, &ctx)
            });
            env.bind(*output, mapped);
        }
        Step::Join {
            left,
            right,
            output,
            key,
            value,
            preds,
        } => {
            let (l, r) = (env.arrangement(*left), env.arrangement(*right));
            let joined = join(l, r, move |k: &[u32], lv: &[u32], rv: &[u32]| {
                let ctx = Ctx {
                    key: k,
                    value: lv,
                    left: lv,
                    right: rv,
                };
                derive(preds, key, value, &ctx)
            });
            env.bind(*output, joined);
        }
        Step::Antijoin {
            left,
            right,
            output,
            key,
            value,
        } => {
            // The semijoin reads the distinct keys' own arrangement, and the
            // arrangement of `right` the scope's joins share: the
            // differential antijoin arranges both again, a copy of every row
            // it keeps (a tenth to a quarter of a program's rows).
            let keys = env.keys(*left);
            let held = |k: RowRef<'_>, v: RowRef<'_>, _: &()| {
                Some((Row::from_slice(k.0), Row::from_slice(v.0)))
            };
            let semijoin = match env.arrangement(*right) {
                Arr::Own(arranged) => arranged.join_core(keys, held),
                Arr::Entered(arranged) => arranged.join_core(keys, held),
            };
            // A blocked row travels as its +1 and -1 until they cancel. A
            // compiled engine cancels them before it projects; this one
            // projects first, which is the same: both copies project to the
            // same row, or to none where a partial function has no value.
            let kept = env.get(*right).concat(semijoin.negate());
            let kept = kept.flat_map(move |(k, v)| {
                let ctx = Ctx {
                    key: &k,
                    value: &v,
                    left: &[],
                    right: &[],
                };
                Some((project(key, &ctx)?, project(value, &ctx)?))
            });
            env.bind(*output, kept);
        }
        Step::Aggregate {
            matches,
            groups,
            output,
            op,
            target,
            answer,
            key,
            value,
            preds,
        } => {
            let name = env.label(*output);
            // A group's members: its matches, and for a count or sum, the
            // group itself, with no match, to answer zero for.
            let members = env.get(*matches).map(|(k, v)| (k, Some(v)));
            let members = match groups {
                Groups::None => members,
                Groups::Unit => members.concat(
                    env.unit
                        .clone()
                        .expect("a unit row for a count or sum without a group key")
                        .map(|(k, _)| (k, None)),
                ),
                Groups::Of(groups) => members.concat(env.get(*groups).map(|(k, _)| (k, None))),
            };
            let (op, target, answer) = (*op, *target, *answer);
            let answers = members.reduce_named(
                &format!("Aggregate {name}"),
                move |_group: &Row,
                      input: &[(&Option<Row>, Diff)],
                      output: &mut Vec<(Row, Diff)>| {
                    // Each distinct match counts once, whatever its weight:
                    // FlowLog aggregates a set of matches.
                    let present = || input.iter().filter(|(_, diff)| *diff > 0);
                    if present().next().is_none() {
                        return;
                    }
                    let matched = present().filter_map(|(m, _)| m.as_ref());
                    let value = match (op, target) {
                        (Agg::Count, _) => answer.aggregate(op, matched.map(|_| 0)),
                        (Agg::Mean, Some((col, num))) => num
                            .mean(matched.map(|m| col.read(m)))
                            .map(|mean| answer.of_mean(mean)),
                        (_, Some((col, _))) => answer.aggregate(op, matched.map(|m| col.read(m))),
                        (_, None) => unreachable!("every aggregate but a count has a target"),
                    };
                    if let Some(value) = value {
                        let mut row = Row::new();
                        push(&mut row, value, answer.wide());
                        output.push((row, 1));
                    }
                },
            );
            let mapped = flat_map_named(answers, &name, move |(k, v)| {
                let ctx = Ctx {
                    key: &k,
                    value: &v,
                    left: &[],
                    right: &[],
                };
                derive(preds, key, value, &ctx)
            });
            env.bind(*output, mapped);
        }
    }
}

/// Binds `head`'s relation in `env`: its parts and its `earlier` binding,
/// unioned, then deduplicated, or for a lattice relation merged. The
/// binding is counted against the relation's limit when it has one and
/// `stratum`, the head's, binds it last.
fn build_head<'scope, T>(
    env: &mut Env<'scope, T>,
    head: &'static Head,
    earlier: Option<Coll<'scope, T>>,
    watch: &Watch,
    stratum: usize,
) where
    T: Time,
{
    let mut parts: Vec<Coll<'scope, T>> = earlier.into_iter().collect();
    parts.extend(head.parts.iter().map(|fp| env.get(*fp)));
    let first = parts.remove(0);
    let union = if parts.is_empty() {
        first
    } else {
        first.concatenate(parts)
    };
    let bound = match &head.lattice {
        None => dedup(union, &env.label(head.relation)),
        Some(merge) => build_merge(union, merge, &env.label(head.relation)),
    };
    // A limited relation's rows, counted by the time they change at: in
    // a loop, the rows it holds at each round.
    let bound = match watch.limit(head.relation, stratum) {
        None => bound,
        Some(index) => watch.limits.counted(index, bound),
    };
    env.bind(head.relation, bound);
}

/// `union`'s rows, each once.
fn dedup<'scope, T: Time>(union: Coll<'scope, T>, relation: &str) -> Coll<'scope, T> {
    union
        .arrange_named::<KeyBatcher<Kv, T, Diff>, PairBuilder<T>, PairSpine<T>>(&format!(
            "Derivations of {relation}"
        ))
        .reduce_abelian::<_, PairBuilder<T>, PairSpine<T>, _, _>(
            relation,
            |_row, _input, output| output.push(((), 1)),
            |rows, row: PairRef<'_>, updates| {
                rows.clear();
                rows.extend(
                    updates
                        .drain(..)
                        .map(|(v, t, r)| ((Pairs::into_owned(row), v), t, r)),
                );
            },
        )
        .as_collection(|row: PairRef<'_>, _: &()| Pairs::into_owned(row))
}

/// A lattice relation's rows merged: of the rows that agree on every
/// other column, the one whose merged column is least (or greatest). Its
/// union is not deduplicated first, as a row held twice merges as once.
fn build_merge<'scope, T: Time>(
    union: Coll<'scope, T>,
    merge: &'static Merge,
    relation: &str,
) -> Coll<'scope, T> {
    let (col, greatest, ty) = (merge.col, merge.greatest, &merge.ty);
    union
        .map(move |(_, mut row)| {
            let value = col.read(&row);
            row.drain(col.at..col.at + 1 + usize::from(col.wide));
            (row, value)
        })
        .reduce_named(
            &format!("Merge {relation}"),
            move |_group: &Row, input: &[(&u64, Diff)], output: &mut Vec<(u64, Diff)>| {
                let present = input
                    .iter()
                    .filter(|(_, diff)| *diff > 0)
                    .map(|(value, _)| **value);
                let best = if greatest {
                    present.max_by(|a, b| order(ty, *a, *b))
                } else {
                    present.min_by(|a, b| order(ty, *a, *b))
                };
                if let Some(best) = best {
                    output.push((best, 1));
                }
            },
        )
        .map(move |(mut row, value)| {
            let mut slots = Row::new();
            push(&mut slots, value, col.wide);
            row.insert_many(col.at, slots);
            (Row::new(), row)
        })
}

/// The plan's limits and the engine's count against them.
struct Watch {
    limited: &'static [Limit],
    /// Each limit's relation's last binding, by the position of the
    /// stratum binding it; `None` for a relation no stratum binds.
    last: Vec<Option<usize>>,
    /// The rows each limited relation holds, by its position in
    /// `limited`, and the cut of every loop, by its stratum's position.
    limits: Limits,
}

impl Watch {
    fn new(plan: &'static Plan, limits: Limits) -> Self {
        let last = plan
            .limits
            .iter()
            .map(|limit| {
                plan.strata.iter().rposition(|stratum| {
                    stratum
                        .heads
                        .iter()
                        .any(|head| head.relation == limit.relation)
                })
            })
            .collect();
        Watch {
            limited: &plan.limits,
            last,
            limits,
        }
    }

    /// The limit `relation` is counted against at its binding in the
    /// stratum at `stratum`, by its index. A relation bound by several
    /// strata is counted at the last alone: it unions every earlier
    /// binding as its seed, so its rows are each counted once, where
    /// counting every binding would count the seed's twice.
    fn limit(&self, relation: u64, stratum: usize) -> Option<usize> {
        let index = self
            .limited
            .iter()
            .position(|limit| limit.relation == relation)?;
        (self.last[index] == Some(stratum)).then_some(index)
    }

    /// What a loop of the stratum at `stratum` feeds back: `next`, until
    /// a relation outgrows its limit, and then only the rounds the loop
    /// had fed back by then (`Limits::cut`). A program with no limit
    /// never stops, and its loops feed back untouched.
    fn cut<'scope, T: Time>(&self, stratum: usize, next: Coll<'scope, T>) -> Coll<'scope, T> {
        if self.limited.is_empty() {
            next
        } else {
            self.limits.cut(stratum, next)
        }
    }
}

/// Builds the plan's dataflow in `scope`: an input session per input
/// relation, and each output's changes pushed into its sink.
fn build<'scope>(
    scope: Scope<'scope, Epoch>,
    plan: &'static Plan,
    sinks: &[Sink],
    probe: &mut ProbeHandle<Epoch>,
    watch: &Watch,
) -> Vec<InputSession<Epoch, Kv, Diff>> {
    // One empty row, on the first worker only, when a count or sum without
    // a group key needs it.
    let unit = plan.needs_unit().then(|| {
        let rows = match scope.index() {
            0 => vec![((Row::new(), Row::new()), 0, 1)],
            _ => Vec::new(),
        };
        rows.to_stream(scope).as_collection()
    });
    let mut env: Env<'scope, Epoch> = Env::new(&plan.labels, unit);
    let mut sessions = Vec::with_capacity(plan.inputs.len());
    for input in &plan.inputs {
        let (session, collection) = scope.new_collection::<Kv, Diff>();
        env.bind(input.relation, collection);
        sessions.push(session);
    }
    for (position, stratum) in plan.strata.iter().enumerate() {
        for step in &stratum.prelude {
            build_step(&mut env, step);
        }
        match &stratum.recursion {
            None => {
                for head in &stratum.heads {
                    let earlier = head.earlier.then(|| env.get(head.relation));
                    build_head(&mut env, head, earlier, watch, position);
                }
            }
            Some(recursion) => {
                let entering: Vec<(u64, Coll<'scope, Epoch>)> = recursion
                    .enter
                    .iter()
                    .map(|fp| (*fp, env.get(*fp)))
                    .collect();
                // What the loop joins on of what enters it is arranged out
                // here, once, and entered: arranged inside, it would be
                // arranged again, and held again, by the loop.
                let joined = recursion.joined();
                let entering_arranged: Vec<(u64, Arranged<'scope, Trace<Epoch>>)> = recursion
                    .enter
                    .iter()
                    .filter(|fp| joined.contains(fp))
                    .map(|fp| (*fp, env.outer_arrangement(*fp)))
                    .collect();
                let unit = env.unit.clone();
                let left = scope.scoped::<LoopTime, _, _>("Iterative", |inner| {
                    let mut env_in: Env<'_, LoopTime> =
                        Env::new(&plan.labels, unit.map(|unit| unit.enter(inner)));
                    // A head unions what entered, not its feedback variable,
                    // which shares the relation's fingerprint inside.
                    let mut entered = HashMap::new();
                    for (fp, collection) in &entering {
                        let collection = collection.clone().enter(inner);
                        entered.insert(*fp, collection.clone());
                        env_in.bind(*fp, collection);
                    }
                    for (fp, arranged) in &entering_arranged {
                        env_in
                            .arranged
                            .insert(*fp, Arr::Entered(arranged.clone().enter(inner)));
                    }
                    let mut variables = Vec::new();
                    for fp in &recursion.feedback {
                        let (variable, collection) = Variable::<_, Vec<(Kv, LoopTime, Diff)>>::new(
                            inner,
                            Product::new(0, 1),
                        );
                        env_in.bind(*fp, collection);
                        variables.push((*fp, variable));
                    }
                    for step in &recursion.body {
                        build_step(&mut env_in, step);
                    }
                    for head in &stratum.heads {
                        let earlier = if head.earlier {
                            entered.get(&head.relation).cloned()
                        } else {
                            None
                        };
                        build_head(&mut env_in, head, earlier, watch, position);
                    }
                    for (fp, variable) in variables {
                        variable.set(watch.cut(position, env_in.get(fp)));
                    }
                    recursion
                        .leave
                        .iter()
                        .map(|fp| (*fp, env_in.get(*fp).leave(scope)))
                        .collect::<Vec<_>>()
                });
                for (fp, collection) in left {
                    env.bind(fp, collection);
                }
            }
        }
    }

    for (output, sink) in plan.outputs.iter().zip(sinks) {
        let Some(collection) = env.collections.get(&output.relation).cloned() else {
            continue;
        };
        let sink = Arc::clone(sink);
        collection
            .inspect(move |((_, row), _time, diff)| {
                sink.lock()
                    .expect("an output sink")
                    .push((row.clone(), *diff))
            })
            .probe_with(probe);
    }
    sessions
}

// =============================================================================
// The engine
// =============================================================================

/// Hands the memory this thread freed back to the system. The allocator
/// returns freed pages lazily, as later allocations run; an engine kept
/// idle between commits makes none, and held what its first commit freed:
/// on Ash's dependencies, a fifth to a third of its footprint.
fn release_freed() {
    // SAFETY: `mi_collect` reads and writes only the allocator's own state.
    unsafe { libmimalloc_sys::mi_collect(true) }
}

/// The fewest lines of an input one thread parses: fewer are parsed on
/// the committing thread, where a thread's start would cost more.
const PARSED_TOGETHER: usize = 16_384;

enum Command {
    /// Load these batches at the current epoch, then advance to `epoch`.
    /// Each worker is handed its own share of the rows, and loads them.
    Commit {
        epoch: Epoch,
        batches: Vec<(usize, Vec<Row>, Diff)>,
    },
}

/// The generic engine as the host drives it: the plan's dataflow on its
/// own workers, fed a commit at a time.
pub struct Generic {
    digest: String,
    inputs: &'static [Relation],
    outputs: &'static [Relation],
    /// Each host-visible input's index among the plan's inputs.
    input_index: Vec<usize>,
    staged: Vec<(usize, Vec<Row>, Diff)>,
    epoch: Epoch,
    commands: Vec<mpsc::Sender<Command>>,
    done: mpsc::Receiver<()>,
    sinks: Vec<Sink>,
    limits: Limits,
    profile: Option<Arc<Profile>>,
    workers: Option<JoinHandle<()>>,
}

fn leak_relations(relations: Vec<(String, String, Vec<Column>)>) -> &'static [Relation] {
    let relations: Vec<Relation> = relations
        .into_iter()
        .map(|(name, file, columns)| Relation {
            name: Box::leak(name.into_boxed_str()),
            file: Box::leak(file.into_boxed_str()),
            columns: Box::leak(columns.into_boxed_slice()),
        })
        .collect();
    Box::leak(relations.into_boxed_slice())
}

/// Whether the generic engine runs `program`, or why it does not: a
/// column, constant or aggregate it has no slot for, or a user-defined
/// function.
pub fn check(program: &Program) -> Result<(), String> {
    let planner =
        ProgramPlanner::from_program(program, &mut None).map_err(|error| error.to_string())?;
    Plan::new(program, &planner).map(|_| ())
}

/// A relation the host exchanges, as a prepared program keeps it.
#[derive(Serialize, Deserialize)]
struct IoSpec {
    name: String,
    file: String,
    /// Each column's type, `symbol` or `number`.
    columns: Vec<String>,
}

impl IoSpec {
    fn of(io: &crate::Io) -> Self {
        IoSpec {
            name: io.name.clone(),
            file: io.file.clone(),
            columns: io.columns.iter().map(|c| c.name().to_string()).collect(),
        }
    }

    fn relation(&self) -> Result<(String, String, Vec<Column>), String> {
        let columns = self
            .columns
            .iter()
            .map(|c| Column::named(c).ok_or_else(|| format!("a cached plan names a `{c}` column")))
            .collect::<Result<Vec<_>, _>>()?;
        Ok((self.name.clone(), self.file.clone(), columns))
    }
}

/// A program as `serve` runs it: its relations as the host addresses them,
/// and its plan. It is what `--plan-cache` keeps, so an engine started
/// again for the same program digest neither parses nor plans it.
#[derive(Serialize, Deserialize)]
struct Prepared {
    inputs: Vec<IoSpec>,
    outputs: Vec<IoSpec>,
    /// Each host input's index among the plan's inputs.
    input_index: Vec<usize>,
    /// Each host output's index among the plan's outputs.
    output_order: Vec<usize>,
    plan: Plan,
}

impl Prepared {
    /// Parses and plans the program at `program`.
    fn plan(program: &Path) -> Result<Self, String> {
        let started = std::time::Instant::now();
        let path = program
            .to_str()
            .ok_or_else(|| format!("non-UTF-8 program path: {}", program.display()))?;
        let mut sources = SourceMap::new();
        let mut config = Config {
            program: path.to_string(),
            str_intern: true,
            ..Config::default()
        };
        let parsed = flowlog_parser::parse_file(path, &[] as &[&Path], &mut sources, &mut config)
            .map_err(|error| crate::render(&error.into(), &sources))?;
        let (inputs, outputs) = crate::interface(&parsed).map_err(|failure| match failure {
            crate::Failure::Program(text) => text,
            crate::Failure::Usage => unreachable!("interface reports programs only"),
        })?;
        let planner = ProgramPlanner::from_program(&parsed, &mut None)
            .map_err(|error| crate::render(&error, &sources))?;
        let plan = Plan::new(&parsed, &planner)?;

        // The host addresses inputs and outputs as the interface lists them.
        let input_index = inputs
            .iter()
            .map(|io| {
                let fp = parsed
                    .edbs()
                    .iter()
                    .find(|r| r.raw_name() == io.name)
                    .map(|r| r.fingerprint());
                plan.inputs
                    .iter()
                    .position(|input| Some(input.relation) == fp)
                    .ok_or_else(|| format!("planner error: input `{}` has no collection", io.name))
            })
            .collect::<Result<Vec<_>, _>>()?;
        let output_order = outputs
            .iter()
            .map(|io| {
                let fp = parsed
                    .output_idbs()
                    .iter()
                    .find(|r| r.raw_name() == io.name)
                    .map(|r| r.fingerprint());
                plan.outputs
                    .iter()
                    .position(|output| Some(output.relation) == fp)
                    .ok_or_else(|| format!("planner error: output `{}` has no collection", io.name))
            })
            .collect::<Result<Vec<_>, _>>()?;
        // The engine's log says what its start cost, for a slow one.
        eprintln!(
            "generic engine: {} planned in {:?}",
            program.display(),
            started.elapsed()
        );
        Ok(Prepared {
            inputs: inputs.iter().map(IoSpec::of).collect(),
            outputs: outputs.iter().map(IoSpec::of).collect(),
            input_index,
            output_order,
            plan,
        })
    }

    /// The prepared program kept at `cache`, or `None` when there is none
    /// or it does not read back whole.
    fn load(cache: &Path) -> Option<Self> {
        let bytes = std::fs::read(cache).ok()?;
        match serde_json::from_slice(&bytes) {
            Ok(prepared) => Some(prepared),
            Err(error) => {
                eprintln!(
                    "generic engine: ignoring the plan at {}: {error}",
                    cache.display()
                );
                None
            }
        }
    }

    /// Keeps this at `cache`, written beside it and renamed into place, so
    /// a reader sees a whole plan or none. A plan that cannot be kept is
    /// planned again next time.
    fn store(&self, cache: &Path) {
        let staged = cache.with_extension(format!("{}.tmp", std::process::id()));
        let written = cache
            .parent()
            .map_or(Ok(()), std::fs::create_dir_all)
            .and_then(|()| serde_json::to_vec(self).map_err(std::io::Error::other))
            .and_then(|bytes| std::fs::write(&staged, bytes))
            .and_then(|()| std::fs::rename(&staged, cache));
        if let Err(error) = written {
            let _ = std::fs::remove_file(&staged);
            eprintln!(
                "generic engine: cannot keep the plan at {}: {error}",
                cache.display()
            );
        }
    }
}

impl Generic {
    /// Starts the program at `program`'s dataflow on `workers` threads;
    /// `digest` is what `hello` reports. With a `cache`, the program is
    /// planned only when the cache holds no plan for it, and the plan is
    /// kept there: the caller names one cache per program digest. With a
    /// `profile`, what its arrangements hold and its operators took is
    /// written there after every commit (`crate::profile`).
    pub fn new(
        program: &Path,
        digest: String,
        workers: usize,
        cache: Option<&Path>,
        profile: Option<PathBuf>,
    ) -> Result<Self, String> {
        let prepared = match cache.and_then(Prepared::load) {
            Some(prepared) => prepared,
            None => {
                let prepared = Prepared::plan(program)?;
                if let Some(cache) = cache {
                    prepared.store(cache);
                }
                prepared
            }
        };
        let Prepared {
            inputs,
            outputs,
            input_index,
            output_order,
            plan,
        } = prepared;
        let plan: &'static Plan = Box::leak(Box::new(plan));
        let sinks: Vec<Sink> = plan
            .outputs
            .iter()
            .map(|_| Arc::new(Mutex::new(Vec::new())))
            .collect();
        // The host's outputs are the interface's; the plan's sinks follow
        // the plan's order.
        let sinks_in_order: Vec<_> = output_order
            .iter()
            .map(|&i| Arc::clone(&sinks[i]))
            .collect();

        let workers = workers.max(1);
        let (senders, receivers): (Vec<_>, Vec<_>) =
            (0..workers).map(|_| mpsc::channel::<Command>()).unzip();
        let receivers = Arc::new(Mutex::new(
            receivers.into_iter().map(Some).collect::<Vec<_>>(),
        ));
        let (done_tx, done) = mpsc::channel();
        let worker_sinks = sinks.clone();
        let budgets: Vec<(&str, u64)> = plan
            .limits
            .iter()
            .map(|limit| (limit.name.as_str(), u64::try_from(limit.rows).unwrap_or(0)))
            .collect();
        let limits = Limits::new(&budgets);
        let worker_limits = limits.clone();
        let profile = profile.map(Profile::new);
        let worker_profile = profile.clone();
        let handle = std::thread::spawn(move || {
            let done_tx = Mutex::new(done_tx);
            let result = timely::execute(timely::Config::process(workers), move |worker| {
                let index = worker.index();
                let commands = receivers.lock().expect("the command queues")[index]
                    .take()
                    .expect("each worker takes its own queue");
                let done_tx = done_tx.lock().expect("the done channel").clone();
                let mut probe = ProbeHandle::new();
                // Loggers registered before the dataflow is built see every
                // operator it builds.
                if let Some(profile) = &worker_profile
                    && let Some(mut register) = worker.log_register()
                {
                    register.insert::<DifferentialEventBuilder, _>(
                        "differential/arrange",
                        profile.arrangements(index),
                    );
                    register.insert::<TimelyEventBuilder, _>("timely", profile.operators(index));
                }
                let building = std::time::Instant::now();
                let watch = Watch::new(plan, worker_limits.clone());
                let mut sessions = worker.dataflow::<Epoch, _, _>(|scope| {
                    build(scope, plan, &worker_sinks, &mut probe, &watch)
                });
                if index == 0 {
                    eprintln!("generic engine: dataflow built in {:?}", building.elapsed());
                }
                // A relation's inline facts are part of the program: the
                // first commit loads them with the inputs.
                if index == 0 {
                    for (session, input) in sessions.iter_mut().zip(&plan.inputs) {
                        for fact in &input.facts {
                            let mut row = Row::new();
                            for lit in fact {
                                push(&mut row, lit.value(), lit.wide());
                            }
                            session.update((Row::new(), row), 1);
                        }
                    }
                }
                while let Ok(Command::Commit { epoch, batches }) = commands.recv() {
                    for (input, rows, diff) in batches {
                        for row in rows {
                            sessions[input].update((Row::new(), row), diff);
                        }
                    }
                    for session in &mut sessions {
                        session.advance_to(epoch);
                        session.flush();
                    }
                    // A relation past its limit cuts every loop, so the
                    // epoch ends all the same. A count tests a time when
                    // its operator is next scheduled, which the end of
                    // the epoch does not wait for: closing the epoch the
                    // sessions just left tests what is left of it.
                    worker.step_while(|| probe.less_than(&epoch));
                    worker_limits.close(epoch - 1);
                    release_freed();
                    if done_tx.send(()).is_err() {
                        break;
                    }
                }
            });
            if let Err(error) = result {
                eprintln!("the generic engine's workers failed: {error}");
                std::process::exit(1);
            }
        });

        let inputs = inputs
            .iter()
            .map(IoSpec::relation)
            .collect::<Result<Vec<_>, _>>()?;
        let outputs = outputs
            .iter()
            .map(IoSpec::relation)
            .collect::<Result<Vec<_>, _>>()?;
        Ok(Generic {
            digest,
            inputs: leak_relations(inputs),
            outputs: leak_relations(outputs),
            input_index,
            staged: Vec::new(),
            epoch: 0,
            commands: senders,
            done,
            sinks: sinks_in_order,
            limits,
            profile,
            workers: Some(handle),
        })
    }
}

impl Dataflow for Generic {
    fn digest(&self) -> &str {
        &self.digest
    }

    fn inputs(&self) -> &'static [Relation] {
        self.inputs
    }

    fn outputs(&self) -> &'static [Relation] {
        self.outputs
    }

    fn begin(&mut self) {
        self.staged.clear();
    }

    fn abort(&mut self) {
        self.staged.clear();
    }

    fn stage(&mut self, index: usize, lines: &[&[u8]], insert: bool) -> Result<(), String> {
        let relation = self
            .inputs
            .get(index)
            .ok_or_else(|| format!("no input relation at index {index}"))?;
        let parse = |lines: &[&[u8]]| -> Result<Vec<Row>, String> {
            let mut rows = Vec::with_capacity(lines.len());
            for line in lines {
                let mut fields = Fields::new(relation, line)?;
                let mut row = Row::new();
                for &column in relation.columns {
                    match Held::of(column) {
                        Held::Symbol => push(&mut row, of_symbol(&fields.symbol()?), false),
                        Held::Num(num) => {
                            let value = native!(num, T => fields.number::<T>(column)?.bits());
                            push(&mut row, value, num.wide());
                        }
                        Held::Id => {
                            let bits = fields.number::<u128>(column)?;
                            push(&mut row, of_id(Id::of(bits)), false);
                        }
                    }
                }
                fields.end()?;
                rows.push(row);
            }
            Ok(rows)
        };
        // Parsing and interning a large input is most of a first commit:
        // its lines are parsed a share on each of the engine's threads, as
        // the interner takes symbols from any thread.
        let threads = self.commands.len().max(1);
        let chunk = lines.len().div_ceil(threads).max(PARSED_TOGETHER);
        let parts: Vec<Result<Vec<Row>, String>> = std::thread::scope(|scope| {
            let handles: Vec<_> = lines
                .chunks(chunk)
                .map(|part| scope.spawn(move || parse(part)))
                .collect();
            handles
                .into_iter()
                .map(|handle| handle.join().expect("a parsing thread finishes"))
                .collect()
        });
        let diff = if insert { 1 } else { -1 };
        for rows in parts {
            self.staged.push((self.input_index[index], rows?, diff));
        }
        Ok(())
    }

    fn settle(&mut self) {
        release_freed();
    }

    fn commit(&mut self, changes: &mut Changes) -> Result<(), Refusal> {
        // A stopped engine holds one round of each loop it cut, the
        // fixpoint of no input: it applies nothing again.
        if let Some(exceeded) = self.limits.exceeded() {
            self.staged.clear();
            return Err(refusal(&exceeded));
        }
        self.epoch += 1;
        // Every worker loads a share of the rows, moved to it: the
        // exchange sends each row to its worker anyway, and no row is
        // held twice.
        let workers = self.commands.len();
        let mut shares: Vec<Vec<(usize, Vec<Row>, Diff)>> =
            (0..workers).map(|_| Vec::new()).collect();
        for (input, rows, diff) in std::mem::take(&mut self.staged) {
            let share = rows.len().div_ceil(workers).max(1);
            let mut rows = rows.into_iter();
            for worker in &mut shares {
                let part: Vec<Row> = rows.by_ref().take(share).collect();
                if !part.is_empty() {
                    worker.push((input, part, diff));
                }
            }
        }
        for (sender, batches) in self.commands.iter().zip(shares) {
            sender
                .send(Command::Commit {
                    epoch: self.epoch,
                    batches,
                })
                .expect("the generic engine's workers are running");
        }
        for _ in &self.commands {
            self.done.recv().expect("every worker finishes the commit");
        }
        if let Some(profile) = &self.profile
            && let Err(error) = profile.write()
        {
            eprintln!("generic engine: cannot write the profile: {error}");
        }
        // Every worker has finished the epoch, so a stop is known now. Its
        // loops ended at a round each, and what was derived from them is
        // in the sinks, the fixpoint of no input: it is dropped.
        if let Some(exceeded) = self.limits.exceeded() {
            for sink in &self.sinks {
                sink.lock().expect("an output sink").clear();
            }
            return Err(refusal(&exceeded));
        }
        for (index, sink) in self.sinks.iter().enumerate() {
            let updates = std::mem::take(&mut *sink.lock().expect("an output sink"));
            // Consolidate, as the workers' shares arrive apart.
            let mut net: HashMap<Row, Diff> = HashMap::new();
            for (row, diff) in updates {
                *net.entry(row).or_insert(0) += diff;
            }
            let columns = self.outputs[index].columns;
            for (row, diff) in net {
                if diff == 0 {
                    continue;
                }
                let mut line = String::new();
                let mut at = 0;
                for (position, &column) in columns.iter().enumerate() {
                    if position > 0 {
                        line.push('\t');
                    }
                    let held = Held::of(column);
                    let col = Col {
                        index: position,
                        at,
                        wide: held.wide(),
                    };
                    at += 1 + usize::from(col.wide);
                    match held {
                        Held::Symbol => push_escaped(&mut line, symbol(col.read(&row))),
                        Held::Num(num) => num.write(col.read(&row), &mut line),
                        Held::Id => {
                            line.push_str(itoa::Buffer::new().format(id(col.read(&row)).bits()))
                        }
                    }
                }
                changes.record(index, line, diff.signum());
            }
        }
        Ok(())
    }
}

/// The refusal of a commit `exceeded` stopped.
fn refusal(exceeded: &limit::LimitExceeded) -> Refusal {
    Refusal::limitsize(
        &exceeded.relation,
        exceeded.rows,
        i64::try_from(exceeded.limit).unwrap_or(i64::MAX),
    )
}

impl Drop for Generic {
    fn drop(&mut self) {
        // Closing the queues ends the workers' loops.
        self.commands.clear();
        if let Some(handle) = self.workers.take() {
            let _ = handle.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rows() -> Vec<Row> {
        let mut rows: Vec<Row> = vec![
            Row::new(),
            Row::from_slice(&[0]),
            Row::from_slice(&[0, 1]),
            Row::from_slice(&[1]),
            Row::from_slice(&[1, 0, 0, 0, 0, 7]),
            Row::from_slice(&[u32::MAX]),
            Row::from_slice(&[2, 3, 4, 5]),
        ];
        rows.sort();
        rows
    }

    /// Every width, signed or not, and both float widths: each value
    /// reads back from the slots it was pushed into, beside a narrow one.
    #[test]
    fn a_value_reads_back_from_its_slots_whatever_its_width() {
        let values: [(Num, &str); 6] = [
            (Num::I8, "-128"),
            (Num::U16, "65535"),
            (Num::I64, "-9223372036854775808"),
            (Num::U64, "18446744073709551615"),
            (Num::F32, "-1.5"),
            (Num::F64, "0.1"),
        ];
        let types: Vec<Ty> = values
            .iter()
            .flat_map(|(num, _)| [Ty::Num(*num), Ty::Bool])
            .collect();
        let mut row = Row::new();
        for (num, text) in values {
            push(&mut row, num.parse(text).unwrap(), num.wide());
            push(&mut row, 1, false);
        }
        let cols: Vec<Col> = Col::all(&types).collect();
        assert_eq!(row.len(), types.iter().map(Ty::width).sum::<usize>());
        for (index, (num, text)) in values.iter().enumerate() {
            let mut written = String::new();
            num.write(cols[2 * index].read(&row), &mut written);
            assert_eq!(written, *text);
            assert_eq!(cols[2 * index + 1].read(&row), 1);
        }
    }

    /// Equal values are equal slots: an arrangement keys and deduplicates
    /// by slots, and a compiled engine's `OrderedFloat` holds both zeros,
    /// and any two NaNs, equal.
    #[test]
    fn a_float_has_one_pattern_per_value() {
        for num in [Num::F32, Num::F64] {
            assert_eq!(num.parse("-0.0"), num.parse("0"));
            assert_eq!(num.parse("NaN"), num.parse("-NaN"));
            assert_ne!(num.parse("1"), num.parse("-1"));
        }
    }

    /// `to_float` and `ftoi` answer as a compiled engine's do, from the
    /// one pattern a value is held as: an integer by its value whatever
    /// its width, and a float no `int32` holds has no `ftoi`.
    #[test]
    fn conversions_read_a_value_by_its_type() {
        let float = |text: &str| OrderedFloat(text.parse::<f64>().unwrap());
        assert_eq!(Num::I8.to_float(Num::I8.parse("-3").unwrap()), float("-3"));
        assert_eq!(
            Num::U64.to_float(Num::U64.parse("18446744073709551615").unwrap()),
            float("18446744073709551616")
        );
        assert_eq!(
            Num::I64.to_float(Num::I64.parse("9007199254740993").unwrap()),
            float("9007199254740992")
        );
        assert_eq!(
            Num::F32.to_float(Num::F32.parse("0.5").unwrap()),
            float("0.5")
        );
        assert_eq!(Num::F64.ftoi(Num::F64.parse("-1.75").unwrap()), Some(-1));
        assert_eq!(Num::F32.ftoi(Num::F32.parse("2.5").unwrap()), Some(2));
        assert_eq!(Num::F64.ftoi(Num::F64.parse("2147483648").unwrap()), None);
        assert_eq!(Num::F64.ftoi(Num::F64.parse("NaN").unwrap()), None);
        assert_eq!(Num::F32.ftoi(Num::F32.parse("-inf").unwrap()), None);
    }

    /// An integer conversion answers as a compiled engine's does: the
    /// number itself where the target holds it, by its value and not its
    /// bits, and nothing where it does not.
    #[test]
    fn an_integer_conversion_is_the_number_or_nothing() {
        let converted =
            |from: Num, to: Num, text: &str| from.to_integer(to, from.parse(text).unwrap());
        assert_eq!(converted(Num::I8, Num::I64, "-3"), Num::I64.parse("-3"));
        assert_eq!(
            converted(Num::I32, Num::I64, "-2147483648"),
            Num::I64.parse("-2147483648")
        );
        assert_eq!(
            converted(Num::U32, Num::I64, "4294967295"),
            Num::I64.parse("4294967295")
        );
        assert_eq!(converted(Num::I64, Num::I8, "127"), Num::I8.parse("127"));
        assert_eq!(converted(Num::I64, Num::I8, "128"), None);
        assert_eq!(converted(Num::I64, Num::I8, "-129"), None);
        assert_eq!(converted(Num::I8, Num::U64, "-1"), None);
        assert_eq!(converted(Num::U32, Num::I32, "2147483648"), None);
        assert_eq!(converted(Num::U64, Num::I64, "18446744073709551615"), None);
        assert_eq!(converted(Num::U8, Num::U8, "255"), Num::U8.parse("255"));
    }

    /// A narrower number is held zero-extended, so a value of a type has
    /// one pattern whichever operation made it.
    #[test]
    fn a_narrow_number_is_held_zero_extended() {
        assert_eq!(Num::I8.parse("-1"), Some(0xFF));
        assert_eq!(Num::I8.arith(Arith::Minus, 0, 1), Some(0xFF));
        assert_eq!(Num::I32.parse("-1"), Some(0xFFFF_FFFF));
    }

    /// An id is one slot, whatever its bits, and equal bits are equal
    /// slots: a literal's, a column's read from text, and one `id_with`
    /// makes. A plan kept between runs holds a literal by its bits, for
    /// its slot is this process's.
    #[test]
    fn an_id_is_one_slot_and_equal_bits_are_equal_slots() {
        let bits = u128::MAX - 0xFF;
        let lit = Lit::of(&Constant::new(DataType::Id128, bits.to_string())).unwrap();
        assert!(!lit.wide());
        assert_eq!(Ty::Id.width(), 1);
        assert_eq!(lit.value(), of_id(Id::of(bits)));
        assert_eq!(id(lit.value()).bits(), bits);
        let kept: Lit = serde_json::from_str(&serde_json::to_string(&lit).unwrap()).unwrap();
        assert_eq!(kept.value(), lit.value());
        // Two ids that agree in their low 64 bits are two slots.
        assert_ne!(of_id(Id::of(7)), of_id(Id::of(7 | 1 << 64)));
        assert_eq!(
            of_id(id(lit.value()).with(Num::I8.integer(8), Num::U64.integer(0xAB))),
            of_id(Id::of(bits | 0xAB))
        );
        assert_eq!(Num::I8.integer(Num::I8.parse("-1").unwrap()), -1);
        assert_eq!(Num::U64.integer(u64::MAX), i128::from(u64::MAX));
    }

    /// Workers interning one set of new tuples at once agree on every id,
    /// number them densely, and read each back, however the races go.
    #[test]
    fn racing_threads_agree_on_tuple_ids() {
        const THREADS: usize = 8;
        const TUPLES_RACED: u32 = 256;
        let table = Tuples::default();
        let tuples: Vec<[u32; 2]> = (0..TUPLES_RACED).map(|i| [i, i * 7]).collect();
        let answers: Vec<Vec<u32>> = std::thread::scope(|scope| {
            let workers: Vec<_> = (0..THREADS)
                .map(|_| scope.spawn(|| tuples.iter().map(|t| table.intern(t)).collect()))
                .collect();
            workers
                .into_iter()
                .map(|worker| worker.join().expect("a worker panicked"))
                .collect()
        });
        for answer in &answers {
            assert_eq!(answer, &answers[0]);
        }
        let mut ids = answers[0].clone();
        ids.sort_unstable();
        assert_eq!(ids, (0..TUPLES_RACED).collect::<Vec<_>>());
        for (tuple, &id) in tuples.iter().zip(&answers[0]) {
            assert_eq!(table.fields(id), tuple);
        }
    }

    #[test]
    fn rows_read_back_what_was_pushed_in_order() {
        let rows = rows();
        let mut held = Rows::with_capacity(0);
        for row in &rows {
            held.push_own(row);
        }
        assert_eq!(held.len(), rows.len());
        for (index, row) in rows.iter().enumerate() {
            assert_eq!(Rows::into_owned(held.index(index)), *row);
            assert!(held.index(index) == row);
        }
        // A batch is searched by its borrowed rows: they must order as the
        // owned rows it was sorted by.
        for a in 0..rows.len() {
            for b in 0..rows.len() {
                assert_eq!(held.index(a).cmp(&held.index(b)), rows[a].cmp(&rows[b]));
            }
        }
    }

    #[test]
    fn pairs_read_back_what_was_pushed_in_order() {
        let rows = rows();
        let mut pairs: Vec<Kv> = rows
            .iter()
            .flat_map(|k| rows.iter().map(move |v| (k.clone(), v.clone())))
            .collect();
        pairs.sort();
        let mut held = Pairs::with_capacity(0);
        for pair in &pairs {
            held.push_into(pair.clone());
        }
        assert_eq!(held.len(), pairs.len());
        for (index, pair) in pairs.iter().enumerate() {
            assert_eq!(Pairs::into_owned(held.index(index)), *pair);
            assert!(held.index(index) == pair);
        }
        for a in (0..pairs.len()).step_by(3) {
            for b in (0..pairs.len()).step_by(5) {
                assert_eq!(held.index(a).cmp(&held.index(b)), pairs[a].cmp(&pairs[b]));
            }
        }
        held.clear();
        assert_eq!(held.len(), 0);
    }
}
