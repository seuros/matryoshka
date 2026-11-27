# Matryoshka: Ruby ↔ Rust Design Patterns

**Ruby gems whose Rust core is a real crate, not extension code, and a path
to get there from plain Ruby without a day where the gem behaves differently.**

Start in Ruby, end with a crate: **[MIGRATION.md](MIGRATION.md)**. The shapes
below are stops along that road; each one ships.

1. **[FFI Hybrid](FFI_HYBRID.md)**: pure Ruby tier everywhere, Rust tier
   where it loads, identical behaviour. For pure functions.
2. **[Hardened Boundary](HARDENED_BOUNDARY.md)**: the Rust core *is* the
   implementation; the binding enforces the contract with
   [`matryona-machines`](https://github.com/seuros/matryona_machines). For
   stateful engines, value objects and refusals.
3. **[Mirror API](MIRROR_API.md)**: two independent implementations, same
   concepts, no FFI. Each port improves the other: Rust hardens the
   algorithm, Ruby keeps the syntax beautiful and the logic irb-able. For
   code that is already fast in Ruby, or whose ownership semantics differ.

---

## Why "Matryoshka"?

The doll's name is Matryona; *matryoshka* is "little Matryona". Sergey
Malyutin painted the first set in 1890: a mother holding her children
holding theirs. A gem built this way is the same: a `no_std` core inside a
binding inside a Ruby gem. Each doll has one job, and the outer ones never
decide what the inner one decides.

```mermaid
graph TB
    subgraph Ruby["Ruby gem (outer doll)"]
        API[Public API]
        subgraph FFI["Binding (middle doll)"]
            Magnus["magnus + matryona<br/>reads, checks, converts"]
            subgraph Core["Rust core (inner doll)"]
                Logic["no_std<br/>decides"]
            end
        end
    end
    API --> Magnus --> Logic

    style Ruby fill:#e74c3c,stroke:#c0392b,color:#fff
    style FFI fill:#e67e22,stroke:#d35400,color:#fff
    style Core fill:#f39c12,stroke:#e67e22,color:#fff
```

The Mirror API is the twin-doll variant: same design, painted twice,
neither inside the other.

---

## Which one?

```mermaid
flowchart TD
    Start[Ruby + Rust]
    QF{Too slow<br/>in Ruby?}
    QS{Want the Rust crate<br/>for its own sake?}
    Stay[Stay Ruby<br/>keep irb]
    Q0{Same semantics<br/>in both languages?}
    Q1{Native side holds state,<br/>returns value objects,<br/>or refuses operations?}
    Q2{Must run on JRuby / TruffleRuby<br/>or without a Rust toolchain?}

    Mirror[Mirror API]
    Hard[Hardened Boundary]
    Hybrid[FFI Hybrid]

    Start --> QF
    QF -->|No| QS
    QS -->|No| Stay
    QS -->|Yes| Mirror
    QF -->|Yes| Q0
    Q0 -->|No| Mirror
    Q0 -->|Yes| Q1
    Q1 -->|Yes| Hard
    Q1 -->|No| Q2
    Q2 -->|Yes| Hybrid
    Q2 -->|No| Hard

    style Hybrid fill:#f39c12,stroke:#e67e22,color:#fff
    style Hard fill:#c0392b,stroke:#a93226,color:#fff
    style Mirror fill:#d35400,stroke:#ba4a00,color:#fff
    style Stay fill:#7f8c8d,stroke:#626567,color:#fff
```

| | FFI Hybrid | Hardened Boundary | Mirror API |
|---|---|---|---|
| Native required | No | Yes | No FFI at all |
| Rubies | CRuby (Rust), JRuby (JVM tier), TruffleRuby (pure Ruby) | CRuby >= 4.0 | Any |
| Sources of truth | One contract, two implementations | One (the core) | Two, by design |
| Binding glue | matryona readers | matryona, all of it | n/a |
| Reference | [`demo/`](demo/) | [chrono_machines](https://github.com/seuros/chrono_machines), [lease_machines](https://github.com/seuros/lease_machines) | [state_machines](https://github.com/state-machines/state_machines) + [state-machines-rs](https://github.com/state-machines/state-machines-rs) |

---

## Quick look

### FFI Hybrid ([demo](demo/))

```ruby
MatryoshkaDemo.count_primes(1_000_000) # => 78498, ~20x faster on the Rust tier
MatryoshkaDemo.count_primes(2.5)       # TypeError: limit must be an Integer (every tier)
```

```rust
fn count_primes(ruby: &Ruby, limit: Value) -> Result<u64, Error> {
    let limit = integer_in(limit, "limit", i64::MIN..=ceiling(MAX_LIMIT))?; // exactly an Integer, bounded
    let Ok(limit) = u64::try_from(limit) else { return Ok(0) };
    matryoshka_demo_core::count_primes(limit).map_err(|refusal| raise(ruby, refusal))
}
```

### Hardened Boundary ([chrono_machines](https://github.com/seuros/chrono_machines))

```ruby
MS = 1_000_000 # every span is Integer nanoseconds
BACKOFF = ChronoMachines::Exponential.new(100 * MS, 2.0, 10_000 * MS, 1.0)

ChronoMachines.retry(BACKOFF, 5, retryable: [Timeout::Error]) do
  perform_risky_operation
end
```

The core reads no clock and owns no RNG; the binding pins its classes,
reads every argument natively and answers refusals as Symbols.

### Mirror API ([state_machines](https://github.com/state-machines/state_machines))

```ruby
state_machine :state, initial: :parked do
  event(:ignite) { transition parked: :idling }
end
vehicle.ignite # mutates in place
```

```rust
let v1 = Vehicle::new(());     // Vehicle<Parked>
let v2 = v1.ignite().unwrap(); // Vehicle<Idling>; v1 is gone
```

---

## Safety: can it segfault CRuby?

Rust with no `unsafe` removes the C-extension classics (use-after-free,
buffer overruns, forgotten frees). It does **not** make the Ruby boundary
safe on its own. These are the real failure modes, all reachable from safe
Rust with plain magnus:

| Failure | How it happens | Guard |
|---------|----------------|-------|
| **Segfault after `GC.compact`** | A class held in a `static` without pinning is moved; the next `funcall("new")` dereferences the old address. | `Class::resolve`/`Class::pin` (`gc_register_mark_object`); test a build after `GC.compact` |
| **Uncatchable `fatal`** | A `RefCell` borrow held while Ruby runs (`new`, a block, a redefined method) is re-entered and panics; or magnus's lazy `const_get(..).unwrap()` for a wrapped class meets a raising hook. | No borrow across Ruby calls (`keep`); `Class::pin_wrapped::<T>` at init |
| **Silent wrong answer** | magnus's `i64`/`f64` conversions call `to_int`/`to_f`; `x as u8` truncates 256 to 0. | `integer::<T>`, `real`, `try_from` |
| **Caller code mid-call** | Reading a value through its reader methods, or `respond_to?`, runs whatever the caller redefined, after the core may have changed. | Exact-class reads from the struct (`exact_fields`); sibling readers only during argument conversion |
| **Process abort on a big argument** | An allocation sized from a caller's number fails, and Rust aborts (not a panic). The demo did this with `count_primes(2**62)` until it got a ceiling. | Bound before allocating; `try_reserve_exact`; `checked_mul` on sizes |
| **Forged values** | A subclass, a redefined `==`/`class`, `Marshal.load`, or binding `Data#initialize` builds a value the core never validated. | `instance_of` exact-class check, re-validation through the core constructor |
| **Half-applied refusal** | The core mutates, then refuses. | `Result<T, Refusal>` that changes nothing, proven with `testing::refused` against a clone |

The FFI Hybrid demo touches only the abort row (now fixed): it takes
Integers and returns Integers. A gem with wrapped state touches all of them, which is why the
Hardened Boundary exists and why matryona is shared rather than re-carved per
gem (three hand-written exact-class checks once disagreed about a value
whose singleton class had been opened).

Panics: magnus stops a Rust panic from unwinding into C, but surfaces it as
`fatal`, which `rescue` cannot catch. So a core must not panic at run time at
all (no `unwrap`, `expect`, indexing panics, `unreachable!`), and a binding
must not either.

---

## Learn Rust by reading

```ruby
def delay(attempt)
  base = @base * (@multiplier**(attempt - 1))
  [base, @max].min
end
```

```rust
fn delay(&self, attempt: u8) -> Duration {
    let factor = self.multiplier.powi(i32::from(attempt.saturating_sub(1)));
    Duration::try_from_secs_f64(self.base.as_secs_f64() * factor)
        .map_or(self.max, |delay| delay.min(self.max))
}
```

`let` binds, `&self` is `self`, the last expression returns, `.min` is
`.min`. `saturating_sub` and `i32::from` are what Ruby never needed: a `u8`
cannot go below zero, and a conversion either fits or doesn't compile.
`try_from_secs_f64` instead of `mul_f64`, because `mul_f64` panics once
`2.0**200` seconds overflows a `Duration`; here that edge is the cap. Rust
makes you say what happens at the edge.

[SYNTAX.md](SYNTAX.md) covers the rest side by side.

---

## When not to

- Network clients: latency dominates, not CPU.
- Metaprogramming gems: nothing to compute.
- Thin wrappers around system commands.
- One hot method you could fix in Ruby with a better algorithm.

---

## Repository

```
README.md               you are here
MIGRATION.md            Ruby → Rust in stages, each one shippable
PHILOSOPHY.md           why the core decides and the boundary guards
FFI_HYBRID.md           optional native tier, pure Ruby fallback
HARDENED_BOUNDARY.md    native required, matryona-machines glue
MIRROR_API.md           parallel implementations, no FFI
SYNTAX.md               Ruby → Rust reading guide
demo/                   FFI Hybrid reference gem (Ruby, Rust, JVM tiers)
demo/IMPLEMENTATIONS.md CRuby / JRuby / TruffleRuby results, re-checked 2026-11
```

---

## FAQ

**Why not a C extension?** C extension code is coupled to Ruby and reusable
nowhere else. Here the core is a crate on crates.io, used by firmware, CLIs
and services; the gem is one consumer.

**Why not FFI for everything?** Typestate (`Vehicle<Parked>` →
`Vehicle<Idling>`) cannot cross into Ruby's mutable objects. When ownership
models differ, two implementations ([Mirror API](MIRROR_API.md)) keep both
sets of guarantees.

**Why does the Hardened Boundary drop the fallback?** A stateful decision
implemented twice is two sources of truth, and the Ruby copy is the one that
drifts. JRuby and TruffleRuby cannot load magnus anyway
([why](demo/IMPLEMENTATIONS.md)).

**What do I lose?** `binding.irb` inside the logic. A Rust core is compiled
code irb can't step into. FFI Hybrid keeps it (`DISABLE_MATRYOSHKA_NATIVE=1`
puts you back in the Ruby tier); a Hardened Boundary doesn't. That's why
"it's slow" is the only good reason to put Ruby code behind Rust, and why
state_machines never was ([why](PHILOSOPHY.md#the-price-rust-kills-observability)).

**Do I need Rust first?** No. Read a Ruby method, then its port.

**Zig?** Fast, but no central package registry to share a core through. For
Zig anyway: [zig.rb](https://github.com/furunkel/zig.rb).

**Go?** Two garbage collectors in one process, no `no_std`. See
[PHILOSOPHY.md](PHILOSOPHY.md#why-not-go-lessons-learned).

---

MIT. Start with [PHILOSOPHY.md](PHILOSOPHY.md).
