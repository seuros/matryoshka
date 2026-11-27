# Hardened Boundary Pattern

**A Ruby gem whose native extension is the implementation, not a speedup:
the Rust core decides, the binding guards the door, and Ruby cannot lie its
way past it.**

This is the shape every `*_machines` gem ships in. The outer doll is
[`matryona-machines`](https://github.com/seuros/matryona_machines)
(crates.io: `matryona-machines`), the shared binding glue, so no gem
hand-carves its own class checks, converters or refusal symbols again.

---

## When to use it instead of FFI Hybrid

[FFI Hybrid](FFI_HYBRID.md) is right when the native tier is a pure function
of primitives (`count_primes(Integer) -> Integer`) and a pure Ruby copy is
cheap to keep honest. Move here when any of these is true:

- The gem holds **native state across calls** (a `RefCell<Core>` behind a
  `#[magnus::wrap]` handle): authorities, ledgers, pools, schedulers.
- It returns **value objects** (`Data.define`) that come back in later
  calls and must be re-validated, not trusted.
- Operations can **refuse** (`Result<T, Refusal>`), and a refusal must
  provably change nothing.
- The Rust crate is shared with firmware or other services, so two
  implementations of the decision would be two sources of truth.

What you give up: JRuby and TruffleRuby (magnus needs CRuby's C API; see
[demo/IMPLEMENTATIONS.md](demo/IMPLEMENTATIONS.md)) and gem installs without
a Rust toolchain. Ship precompiled platform gems if that matters.

```mermaid
graph TB
    subgraph Gem["Ruby gem (Ruby >= 4.0)"]
        API["Data values, sealed<br/>public methods"]
        subgraph FFI["Binding (magnus + matryona)"]
            Guard["exact-class reads<br/>Integer/real/String readers<br/>pinned classes<br/>clone-then-keep<br/>refusal Symbols"]
            subgraph Core["no_std core"]
                Logic["decides<br/>Result&lt;T, Refusal&gt;<br/>reads no clock, no I/O"]
            end
        end
    end
    API --> Guard --> Logic

    style Gem fill:#e74c3c,stroke:#c0392b,color:#fff
    style FFI fill:#e67e22,stroke:#d35400,color:#fff
    style Core fill:#f39c12,stroke:#e67e22,color:#fff
```

---

## The rules, and the matryona item that enforces each

The full list lives in the fleet's `CONVENTIONS.md` ("Gems"). The ones that
shape the binding:

| Rule | Why | matryona |
|------|-----|----------|
| **The native boundary is the authority.** Values read from Ruby are checked for their *exact* class and fields are read from the struct, never through reader methods. | `Data` sealing stops accidents, not reflection: a subclass, a redefined `==`/`class`/reader, or `Marshal.load` can forge a value. | `instance_of`, `exact_fields::<N>`, `exact_typed::<T>`, `which_fields`, `same_class` |
| **Classes resolved once, pinned.** | An unpinned class in a static is moved by `GC.compact`; the next build segfaults. A per-call `const_get` runs caller code mid-call. | `Class::resolve`, `Class::pin`, `registry!` |
| **Wrapped types' classes fixed at init.** | magnus resolves a `#[magnus::wrap]` class lazily through `Object.const_get(..).unwrap()` on first conversion: a redefined constant gives handles of the wrong class, a raising hook is an uncatchable `fatal`. | `Class::pin_wrapped::<T>`, `Class::resolve_wrapped::<T>` |
| **Malformed input raises; refusals don't.** Wrong type `TypeError`, right type out of range `RangeError`, naming the argument. No `to_int`/`to_f`/`to_str` coercion. | `as u8` truncates, `to_int` runs caller code, a Float silently becomes an Integer. | `integer::<T>`, `integer_in`, `positive`, `duration`, `instant`, `real`, `finite`, `boolean`, `bytes`, `utf8` |
| **Time is Integer nanoseconds**, in and out. | No float seconds, no milliseconds, exact past `u64`. | `duration`, `instant`, `optional_instant`, `nanoseconds` |
| **Every refusal variant is its own Symbol**, no catch-all. | A new variant must fail the build until it has a name. | `symbols!` (exhaustive `match`, compile-checked), `Table::every` for `REFUSALS` |
| **The binding never loses work.** A mutating call whose answer is a Ruby object decides on a copy, builds the answer with no borrow held, re-checks frozen/unchanged, then stores. | Building a Ruby object runs Ruby (`new`, `initialize`), which can re-enter or freeze the receiver; a `RefCell` borrow held across it panics into `fatal`. | `keep` |
| **A sibling gem's value is read by its readers**, converted on the way in; a gem stores only its own classes. | No gem depends on a sibling gem. | `own_or_sibling`, `sibling`, `sibling_shape`, `fencing` |
| **A refusal changes nothing**, proven against a clone. | "Refused" must mean "not honoured", not "half-applied". | `testing::refused`, `refuses`, `unchanged`, `describes` |

---

## Layout

```
my_machines/
├── Cargo.toml                       # workspace: core + ffi (+ tests/embedded)
├── crates/my_machines/              # no_std core, published to crates.io
├── ext/my_machines_native/
│   ├── extconf.rb                   # rb_sys; no stub Makefile, failure is failure
│   └── ffi/src/
│       ├── init.rs                  # #[magnus::init]: resolve, pin, define
│       ├── classes.rs               # registry! over the Data classes
│       ├── names.rs                 # symbols! tables
│       └── gauge.rs                 # one wrapped type per file
├── lib/my_machines.rb               # Data.define values, sealed; then require the ext
├── sig/                             # RBS for every public method
└── test/                            # minitest, incl. class_lookup_test.rb
```

Dependencies across repositories are published crates with lower bounds,
never carets, never committed path dependencies (the FFI crate may path to
its own core):

```toml
# core: test kit only, never magnus
[dev-dependencies]
matryona-machines = { version = ">=0.7", features = ["testing"] }

# ffi
[dependencies]
my-machines = { path = "../../../crates/my_machines", version = ">=0.1" }
magnus = ">=0.9"
matryona-machines = { version = ">=0.7", features = ["ruby"] }
```

---

## Walkthrough: a gauge that refuses when full

### Core (`no_std`)

```rust
#![no_std]
#![cfg_attr(not(test), deny(clippy::indexing_slicing))]

#[derive(Clone, Debug, PartialEq)]
pub struct Gauge { level: u8, capacity: u8 }

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Refusal { Full }

impl Gauge {
    /// `None` for a zero capacity: a value is valid or does not exist.
    pub const fn new(capacity: u8) -> Option<Self> {
        if capacity == 0 { None } else { Some(Self { level: 0, capacity }) }
    }

    pub fn fill(&mut self) -> Result<u8, Refusal> {
        if self.level == self.capacity { return Err(Refusal::Full); }
        self.level += 1;
        Ok(self.level)
    }
}
```

The core's tests prove a refusal changed nothing, deterministically:

```rust
#[cfg(test)]
mod tests {
    use super::*;
    use matryona_machines::testing::{XorShift64, refuses};

    #[test]
    fn full_refuses_and_changes_nothing() {
        let mut gauge = Gauge::new(1).unwrap();
        gauge.fill().unwrap();
        refuses(&mut gauge, Refusal::Full, Gauge::fill); // Err, and == its clone from before
    }

    #[test]
    fn never_exceeds_capacity() {
        let mut rng = XorShift64::new(42);
        for _ in 0..1_000 {
            let cap = 1 + rng.below(255) as u8;
            let mut g = Gauge::new(cap).unwrap();
            while g.fill().is_ok() {}
            assert_eq!(g.level, cap);
        }
    }
}
```

### Binding

```rust
// names.rs
matryona_machines::symbols! {
    /// The core's refusals as Symbols.
    pub Refusals for my_machines::Refusal as "a refusal" {
        Full => "full",
    }
}
```

Add a variant to `Refusal` and this stops compiling (`E0004`) until it has a
name. A duplicate or non-`snake_case` name fails a `const` assertion.

```rust
// gauge.rs
use std::cell::RefCell;
use magnus::{Error, Ruby, Value, prelude::*, typed_data::Obj};
use matryona_machines::ruby::{Symbols, integer};
use crate::names::Refusals;

#[magnus::wrap(class = "MyMachines::Gauge", free_immediately, size)]
pub struct Gauge(RefCell<my_machines::Gauge>);

impl Gauge {
    pub fn new(ruby: &Ruby, capacity: Value) -> Result<Self, Error> {
        let capacity: u8 = integer(capacity, "capacity")?; // 2.5 → TypeError, 300 → RangeError
        my_machines::Gauge::new(capacity)
            .map(|core| Self(RefCell::new(core)))
            .ok_or_else(|| Error::new(ruby.exception_range_error(), "capacity must be in 1..=255"))
    }

    /// Answers an Integer or a refusal Symbol: may mutate in place.
    pub fn fill(ruby: &Ruby, this: Obj<Self>) -> Result<Value, Error> {
        this.check_frozen()?;
        let outcome = this.0.borrow_mut().fill(); // borrow ends here, before any Ruby runs
        Ok(match outcome {
            Ok(level) => level.into_value_with(ruby),
            Err(refusal) => Refusals::symbol(ruby, refusal).as_value(),
        })
    }
}
```

An answer that is only Integers, Symbols or `nil` may mutate in place. When
the answer is a Ruby *object* (a `Data` value built with `new`), wrap the
call in `keep`, which decides on a copy and stores it only if the receiver is
still unfrozen and unchanged after the object is built:

```rust
keep(ruby, this, &this.0, |core| core.fill(), |outcome| match outcome {
    Ok(level) => classes(ruby)?.reading.get(ruby).funcall("new", (level,)),
    Err(refusal) => Ok(Refusals::symbol(ruby, refusal).as_value()),
})
```

```rust
// init.rs
#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    let module = ruby.define_module("MyMachines")?;
    classes::resolve(ruby, module)?;                       // Class::resolve + registry!, NameError if missing
    module.const_set("REFUSALS", Refusals::every(ruby))?;  // frozen [:full]

    let class = module.define_class("Gauge", ruby.class_object())?;
    class.undef_default_alloc_func();
    class.define_singleton_method("new", function!(Gauge::new, 1))?;
    class.define_method("fill", method!(Gauge::fill, 0))?;
    Class::pin_wrapped::<Gauge>(ruby, class).map(drop)     // before anything can return a Gauge
}
```

### Tests every gem carries

- `test/class_lookup_test.rb`: in a fresh process, remove and redefine each
  wrapped class's constant, then build one; it is still the original class.
  Hook `Object.const_get`; it is never called. Make it raise; nothing breaks.
- A build after `GC.compact`, for every class the binding checks or builds.
- Forged values: a subclass instance, an instance with a redefined reader, a
  `Marshal.load`ed value with bad fields. Each one is a `TypeError`/`RangeError`, never a refusal Symbol.
- Frozen receivers raise `FrozenError` before arguments are converted, and
  again if an argument conversion froze the receiver.
- matryona's own `ruby` feature is tested inside a live VM
  (`cargo test -p matryona-machines-embedded`), so the glue itself is not
  your problem.

---

## Reference implementations

- [chrono_machines](https://github.com/seuros/chrono_machines): backoff and
  retry; `no_std` core that reads no clock and owns no RNG. Ruby >= 4.0, no
  fallback.
- [lease_machines](https://github.com/seuros/lease_machines): authorities,
  fences, holders; `pin_wrapped` for three wrapped types, `fencing` family,
  `class_lookup_test.rb`.
- [matryona_machines](https://github.com/seuros/matryona_machines): the glue,
  its README is the contract for every reader's exceptions and messages.

Coming from an FFI Hybrid gem? [MIGRATION.md, stage 3](MIGRATION.md#stage-3-drop-the-ruby-tier-hardened-boundary).
Next: [SYNTAX.md](SYNTAX.md) if the Rust above reads like noise,
[PHILOSOPHY.md](PHILOSOPHY.md) for why the boundary, not the Ruby, is in charge.
