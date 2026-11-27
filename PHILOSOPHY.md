# The Matryoshka Philosophy

## The Problem

Ruby is **beautifully expressive** but slow for compute-heavy tasks.
Rust is **blazingly fast** but has a steep learning curve.
Embedded systems require **C/bare-metal** knowledge.
**C extensions** create tightly-coupled code that can't be reused outside Ruby.

**Result:** Ruby developers hit a wall when they need:
- Performance (10-100x speedup)
- Embedded targets (ESP32, STM32)
- Reusable system libraries
- Type safety guarantees

Traditional solutions force you to choose: Ruby's expressiveness OR Rust's performance. Not both.

---

## The Solution

**Matryoshka patterns** let you have both by maintaining **conceptual identity across different forms**.

### Three Shapes, One Philosophy

**1. FFI Hybrid** - Nested dolls (Ruby wraps Rust, and can stand alone)

**1b. Hardened Boundary** - The same nesting with the fallback removed: the inner doll is the only one that decides, and the middle doll ([`matryona-machines`](https://github.com/seuros/matryona_machines)) guards it. See [HARDENED_BOUNDARY.md](HARDENED_BOUNDARY.md).

```mermaid
flowchart TD
    Ruby[Ruby Gem<br/>expressiveness] --> FFI[FFI Layer<br/>bridge]
    FFI --> Rust[Rust Crate<br/>performance + portability]

    style Ruby fill:#e74c3c,color:#fff
    style FFI fill:#e67e22,color:#fff
    style Rust fill:#f39c12,color:#fff
```

**2. Mirror API** - Twin dolls (parallel implementations)

```mermaid
graph LR
    subgraph RubyGem[Ruby Gem]
        RC[Same concept<br/>Mutation-based<br/>Different idioms]
    end

    subgraph RustCrate[Rust Crate]
        RsC[Same concept<br/>Type-safe<br/>Different idioms]
    end

    RubyGem <-.->|Conceptual Parity| RustCrate

    style RubyGem fill:#c0392b,color:#fff
    style RustCrate fill:#d35400,color:#fff
```

All three share core principles:
- **Conceptual parity** (same design, different expression)
- **Educational value** (Ruby devs learn Rust accidentally)
- **Independent utility** (Rust crate is a real library, not just extension code)

---

## The Real Workflow: Ruby for Thinking, Rust for Deploying

This isn't just about performance or portability—it's about **creative flow**.

### When Ideas Strike

You get an idea. It's clustering in your head. You need to prototype **fast**.

**Ruby is your thinking tool:**
- Faster than writing it in natural English
- No strict structure—write code in any order
- Easy to debug and inspect
- Rotate and refactor instantly
- No compiler screaming about types

**The flow:**
```
1. Idea strikes → Write in Ruby (minutes to hours)
2. Debug, inspect, rotate → Ruby REPL is your playground
3. Refactor → Keep it clean and working
4. Idea stabilizes → Now you know what you're building
5. Port to Rust → Production-ready, embedded-ready
```

### The Embedded Problem

You're building IoT/embedded systems (ESP32, STM32, etc.). You need the **same logic** to run:
- On your server (Ruby app)
- On microcontrollers (Rust firmware)

**Bad solutions:**
- ❌ HTTP calls from ESP32 to Ruby app (latency, network dependency)
- ❌ MicroPython on ESP32 (heavy, slow, limited)
- ❌ Rewrite everything in C (throw away your Ruby prototype)

**Matryoshka solution:**
- ✅ Prototype in Ruby (fast iteration)
- ✅ Port stable logic to Rust `no_std` crate
- ✅ Ruby gem uses it via FFI (server-side)
- ✅ ESP32 uses same crate directly (embedded)
- ✅ One codebase, three deployment targets

### Why Not Go? (Lessons Learned)

**History:** This pattern evolved from years of using Go + Ruby.

**Go problems:**
1. **Two garbage collectors in one process** - Ruby has a GC, Go has a GC. They compete for resources, cause unpredictable pause times, and don't coordinate. Memory overhead doubles.
2. **No crate concept** - Go modules aren't standalone libraries
3. **Awkward structure** - Go code doesn't live naturally in gem root
4. **No FFI ecosystem** - Harder to bridge Ruby ↔ Go
5. **No `no_std`** - Can't easily target bare-metal

**Rust advantages:**
1. **No garbage collector** - Rust uses compile-time ownership. Zero GC overhead, zero pause times, no runtime conflicts with Ruby's GC.
2. **Crates are real libraries** - Publishable, reusable, independent
3. **Natural structure** - `ext/gem_native/core/` is a proper crate
4. **magnus + matryona** - A safe Ruby ↔ Rust bridge, with the boundary rules written once
5. **`no_std` support** - Compiles to ESP32 out of the box

**Result:** Rust + Ruby is what Go + Ruby tried to be.

---

## Core Principles

### 1. Performance is Optional (in an FFI Hybrid)

**Traditional thinking:**
"This is slow, I must rewrite it in Rust/C."

**Matryoshka thinking:**
"This works at 1x. At 20x it's great. If the native tier can't load, 1x is
still correct."

In an [FFI Hybrid](FFI_HYBRID.md) gem the native tier is an accelerator:

```ruby
MatryoshkaDemo.count_primes(1_000_000) # always 78498
# CRuby + Cargo:  Rust tier, ~4 ms
# JRuby:          Java tier, ~5 ms hot
# TruffleRuby:    pure Ruby on GraalVM, ~15 ms hot
# CRuby, no Cargo: pure Ruby, ~84 ms
```

The [Hardened Boundary](HARDENED_BOUNDARY.md) gives this up on purpose. When
the native side holds state and refuses operations, a second implementation
is a second source of truth, and the Ruby copy is the one that drifts. Speed
stops being optional when correctness lives in one place.

---

### 2. Embedded is Free

**Traditional path:**
1. Write Ruby logic
2. Need embedded version
3. Rewrite everything in C
4. Maintain two codebases forever

**Matryoshka path:**
1. Write Ruby gem with FFI Hybrid pattern
2. Rust core is already `no_std` compatible
3. Compile same core to ESP32
4. One codebase, three targets (Ruby/Server/Embedded)

**Example:**
```rust
// This code runs in THREE places:
// 1. Ruby gem (via FFI)
// 2. Pure Rust projects (as crate dependency)
// 3. ESP32 firmware (no_std)

// chrono_machines core, strategy.rs
/// The hold-off after failure number `attempt`, jittered by `draw`.
pub fn delay(&self, attempt: NonZeroU8, draw: u64) -> Duration {
    let factor = power(self.multiplier, attempt.get() - 1); // `f64::powi` lives in std
    jittered(scaled(self.base, factor, self.max), self.jitter, draw)
}
```

`draw` is the caller's random number: the core owns no RNG and reads no
clock, so firmware, tests and the gem each supply their own. `power` is
exponentiation by squaring, because `no_std` has no `powi`; `scaled` caps
instead of calling `Duration::mul_f64`, which panics on overflow.

Spans are `core::time::Duration` (Integer nanoseconds on the Ruby side),
never `f64` seconds or a bare `u64` in "the caller's unit".

**No C. No duplication. Just Rust.**

---

### 3. Learning is Implicit

**The secret:** Ruby and Rust share more syntax than you think.

By **intentionally mirroring** Ruby idioms in Rust, developers learn Rust as a side effect of reading code.

**Ruby:**
```ruby
def calculate_delay(attempts, draw)
  base = @base_delay * (@multiplier**[attempts - 1, 0].max)
  [base, @max_delay].min * (1 + draw)
end
```

**Rust (intentionally similar; uses `std` for `powi`):**
```rust
fn calculate_delay(&self, attempts: u8, draw: f64) -> f64 {
    let base = self.base_delay * self.multiplier.powi(i32::from(attempts.saturating_sub(1)));
    base.min(self.max_delay) * (1.0 + draw)
}
```

(The random draw becomes a parameter: a core that calls an RNG can't be
tested deterministically or run on a chip without one.)

**What you learn in 30 seconds:**
- `let` = variable binding
- `fn name(&self, param: Type) -> Type` = method signature
- `.powi()` = power with integer exponent
- `.min()` = same as Ruby
- Last expression is return value (like Ruby!)

**After reading 3-4 methods:** You understand 40% of Rust syntax.

**After porting one gem:** You can read most Rust code confidently.

**After porting three gems:** You're writing idiomatic Rust.

**This is not a tutorial. This is osmosis.**

---

### 4. Readability Over Cleverness

**We reject:**
- ❌ JavaScript-style method chaining (`.fetch().then().products()`)
- ❌ "Clever" APIs that require reading docs to understand
- ❌ One-liner solutions that sacrifice clarity
- ❌ Implicit behavior that surprises users

**We require:**
- ✅ Explicit variable bindings (`let delay = ...`)
- ✅ Ruby-like naming conventions (`calculate_delay`, not `calc_dly`)
- ✅ Self-documenting code (names explain intent)
- ✅ Clear data flow (no magic)

**Example of BAD code (too clever):**
```rust
// ❌ Don't do this
pub fn retry<F, T>(f: F) -> T
where F: Fn() -> Result<T, Box<dyn Error>> {
    (0..3).find_map(|i| f().ok()
        .or_else(|| { thread::sleep(Duration::from_millis(100 << i)); None }))
        .expect("max retries")
}
```

**Example of GOOD code (clear):**
```rust
// ✅ Do this
pub fn retry<F, T>(f: F, max_attempts: u8) -> Result<T, RetryError>
where F: Fn() -> Result<T, Box<dyn Error>> {
    let mut attempts = 0;

    loop {
        attempts += 1;

        match f() {
            Ok(result) => return Ok(result),
            Err(error) => {
                if attempts >= max_attempts {
                    return Err(RetryError::MaxAttemptsExceeded { attempts, error });
                }

                let delay_ms = calculate_delay(attempts);
                thread::sleep(Duration::from_millis(delay_ms));
            }
        }
    }
}
```

**Why the second is better:**
- Named variables explain intent
- Explicit loop structure (not hidden in iterators)
- Clear error handling
- Easy to add logging/debugging
- Ruby developer can read it immediately

---

### 5. The Crate is a First-Class Citizen

**This is the key difference from C extensions.**

**Traditional C extensions:**
```
pg, trilogy, mysql2 gems
└── ext/*.c (tightly coupled to Ruby, not reusable)
```

**Matryoshka pattern:**
```
chrono_machines gem
├── lib/*.rb (Ruby implementation)
└── ext/chrono_machines_native/
    ├── ffi/ (Ruby bindings via Magnus)
    └── core/ (STANDALONE RUST CRATE)
              ↓
         Can be published to crates.io
              ↓
         Used by pure Rust projects
              ↓
         Compiles to embedded targets
```

**The Rust crate has independent value:**
- ✅ Published to [crates.io](https://crates.io) as `chrono-machines`
- ✅ Used in CLI tools, servers, embedded devices
- ✅ Ruby gem is just ONE consumer among many
- ✅ Rust developers get a real library, not "extension code"

**Example:** `chrono-machines` crate can be used in:
1. Ruby gems (via FFI)
2. Rust web servers (Axum, Actix)
3. CLI tools (retry logic)
4. ESP32 firmware (embedded retry)
5. WebAssembly (browser-side retries)

**One library. Five targets. Zero duplication.**

### 6. The Core Decides, the Boundary Guards

The inner doll makes every decision and nothing else does. The middle doll
(the binding) only makes sure what reaches the core is what it claims to be,
and that what leaves it is not lost on the way out:

- **Exact classes, native reads.** A value from Ruby is checked for its
  exact class and its fields read from the struct, never through methods a
  caller can redefine.
- **No coercion.** `2.5` is not an Integer. `to_int`, `to_f`, `to_str` never
  run. `as` casts never truncate.
- **Refusals change nothing.** A refusal is a Symbol and a core left exactly
  as it was, proven against a clone in the core's tests.
- **Nothing is lost.** An answer that needs Ruby code to build is built from
  a copy and kept only if the receiver didn't change meanwhile.

Writing these by hand in every gem is how they drift. They live once, in
[`matryona-machines`](https://github.com/seuros/matryona_machines); see
[HARDENED_BOUNDARY.md](HARDENED_BOUNDARY.md).

---

## The Price: Rust Kills Observability

In pure Ruby, any decision is one `binding.irb` away: stop inside the
method, look at every local, call things, try a fix. Once the decision moves
into a Rust core, that's gone. The Ruby side sees arguments go in and an
answer come out; what happened in between is compiled code irb can't enter.

This is a real cost, and it's why speed alone is a bad reason to port:

- **Already fast enough?** Keep it Ruby. state_machines stayed Ruby for
  exactly this reason ([MIRROR_API.md](MIRROR_API.md#why-two-implementations-on-purpose)).
- **FFI Hybrid keeps the escape hatch.** `DISABLE_MATRYOSHKA_NATIVE=1`
  routes every call to the Ruby tier, where `binding.irb` works. Because the
  differential test keeps both tiers identical, what you learn there holds
  for the Rust tier too.
- **Hardened Boundary gives it up.** Plan for that before
  [stage 3](MIGRATION.md#stage-3-drop-the-ruby-tier-hardened-boundary),
  which lists what replaces it.

---

## When to Use Each Pattern

### FFI Hybrid Pattern

**Use when:**
- ✅ Algorithm is identical in Ruby and Rust
- ✅ Need significant speedup (10-100x)
- ✅ Want embedded compatibility
- ✅ Ownership semantics align (no complex borrowing)

**Examples:**
- Retry logic with exponential backoff
- Parsers (JSON, XML, CSV)
- Cryptography (hashing, encoding)
- Math-heavy algorithms
- String manipulation

**Don't use when:**
- ❌ Network-bound tasks (latency dominates CPU)
- ❌ Pure metaprogramming (ActiveSupport)
- ❌ Simple wrappers (no compute work)

---

### Hardened Boundary Pattern

**Use when:**
- ✅ The native side holds state across calls (engines, ledgers, pools)
- ✅ It returns value objects that come back in later calls
- ✅ Operations refuse, and a refusal must provably change nothing
- ✅ The core is shared with firmware or services: one source of truth

**Examples:** retry and backoff runtimes, leases and fencing tokens, rate
limiters, circuit breakers, schedulers: the `*_machines` fleet.

**Don't use when:**
- ❌ JRuby/TruffleRuby support or toolchain-free installs are required
  (use FFI Hybrid, keep the native side stateless)

---

### Mirror API Pattern

**Use when:**
- ✅ Ownership semantics differ (mutation vs consumption)
- ✅ FFI would destroy type safety
- ✅ Each language has unique strengths to leverage
- ✅ Educational value (teaching Rust via Ruby)

**Examples:**
- State machines (typestate pattern in Rust)
- Protocol implementations (different semantics)
- Framework integrations (Rails vs embedded)
- DSLs with language-specific features

**Don't use when:**
- ❌ Algorithm is identical (use FFI Hybrid instead)
- ❌ Can't maintain feature parity (too divergent)
- ❌ No clear benefit to parallel implementations

---

## Success Metrics

A Matryoshka gem/crate is successful when:

### Technical Metrics
1. **Performance:** ≥10x speedup on hot paths (FFI Hybrid)
2. **Portability:** Compiles to `no_std` targets (FFI Hybrid core)
3. **Parity:** FFI Hybrid tiers raise and answer identically (one test suite, every tier); a Hardened Boundary binding refuses every forged value
4. **Readability:** Ruby dev can read Rust without docs (~40% syntax coverage)
5. **Independence:** Rust crate has value outside Ruby ecosystem

### Community Metrics
1. **Learning:** Ruby devs report understanding Rust better
2. **Adoption:** Used in both Ruby gems AND pure Rust projects
3. **Maintenance:** Easy to contribute (clear, explicit code)
4. **Documentation:** Code is self-documenting (minimal comments needed)

---

## Anti-Patterns to Avoid

### 1. Premature Optimization
**Don't** start with Rust. Start with Ruby. Measure. THEN optimize hot paths.

**Bad:**
```
Day 1: "I'll write the whole gem in Rust with Ruby bindings"
Day 30: Still debugging FFI type conversions
```

**Good:**
```
Day 1: Pure Ruby implementation (works, tested)
Day 2: Profile and identify hot paths
Day 3: Port only the hot paths to Rust
Day 4: Ship with graceful fallback
```

### 2. Sacrificing Readability for Performance
**Don't** write "clever" Rust that's 2% faster but 200% harder to read.

**Remember:** The goal is **acceptable performance** AND **learning value**, not maximum performance.

### 3. Tight Coupling
**Don't** make the Rust crate depend on Ruby types or semantics.

**Bad:**
```rust
// ❌ Ruby-specific types in core
pub fn process(ruby_array: Vec<VALUE>) -> VALUE { ... }
```

**Good:**
```rust
// ✅ Plain Rust in core
pub fn process(items: &[&[u8]]) -> Vec<usize> { ... }

// ✅ The binding reads Ruby values natively and converts on the way in
fn process(ruby: &Ruby, items: Value) -> Result<RArray, Error> {
    let items = exact_array(ruby, items, "items must be an Array")?; // no Array subclass, no to_a
    let bytes = items
        .into_iter()
        .map(|item| matryona_machines::ruby::bytes(item, "item"))   // exactly a String, no to_str
        .collect::<Result<Vec<_>, _>>()?;
    let slices: Vec<&[u8]> = bytes.iter().map(Vec::as_slice).collect();
    Ok(ruby.ary_from_vec(core::process(&slices)))
}
```

### 4. A Fallback That Hides a Broken Build

In an FFI Hybrid gem the pure Ruby tier must work, so `require` of the
extension sits behind `rescue LoadError`. The trap: a native build that
broke last week is a green test run on the slow tier.

```ruby
# ✅ CI asserts which tier answered
def test_native_tier_loaded_when_required
  skip unless ENV['REQUIRE_NATIVE']
  assert MatryoshkaDemo.native?
end
```

And the opposite trap in a Hardened Boundary gem: adding a "just in case"
Ruby fallback. That is a second implementation of a stateful decision, with
none of the boundary checks. Fail loudly instead.

---

## Philosophy in Practice

### Case Study: ChronoMachines

**Started as an FFI Hybrid.** Retry delay math in Ruby, a Rust tier 65x
faster, pure Ruby fallback for JRuby. Good fit: a pure function of a few
numbers.

**Then it grew state.** A failure-streak counter that refuses once the
attempt budget is spent, deadline budgets from `deadline_machines`, typed
backoff shapes. At that point the Ruby fallback was a second implementation
of a stateful decision, and the float-seconds API was losing precision.

**Now it's a Hardened Boundary.** Ruby >= 4.0, native required, every span
Integer nanoseconds, a `no_std` core that reads no clock and owns no RNG,
classes pinned and arguments read through matryona:

```ruby
MS = 1_000_000
BACKOFF = ChronoMachines::Exponential.new(100 * MS, 2.0, 10_000 * MS, 1.0)
ChronoMachines.retry(BACKOFF, 5, retryable: [Timeout::Error]) { risky_operation }
```

**Lesson:** the pattern is a property of what the native side *does*, not of
the gem. Move tiers when that changes; don't carry a fallback out of habit.

---

### Case Study: state_machines

**Problem:** State machine logic has different ownership models in Ruby vs Rust.

**Ruby:** Mutation-based (change `@state` in place)
**Rust:** Typestate-based (consume `Vehicle<Parked>`, return `Vehicle<Idling>`)

**Solution:** Mirror API pattern (90%+ feature parity, NO FFI)

**Value:**
1. **Type safety:** Rust compiler prevents invalid state transitions
2. **Familiarity:** Ruby devs recognize the DSL immediately
3. **Education:** Learn Rust's ownership model through familiar patterns
4. **Independence:** Each implementation optimized for its ecosystem

**Result:** Same concept, language-appropriate implementations.

---

## The Bigger Picture

Matryoshka isn't just about performance. It's about:

1. **Polyglot learning** - Understanding new languages through familiar patterns
2. **Code reuse** - Write once, use everywhere (server, embedded, CLI)
3. **Ecosystem bridges** - Ruby gems that are also Rust crates
4. **One source of truth** - The core decides; every other layer carries its answer
5. **Community building** - Ruby devs learning Rust, Rust devs learning Ruby

**The goal:** Make systems programming accessible to Ruby developers without sacrificing Ruby's expressiveness.

**The method:** Matryoshka dolls - same design, different scales, instantly recognizable.

---

## Next Steps

0. **Plan the road** → [MIGRATION.md](MIGRATION.md): Ruby → Rust in shippable stages
1. **Understand the patterns** → [FFI_HYBRID.md](FFI_HYBRID.md), [HARDENED_BOUNDARY.md](HARDENED_BOUNDARY.md) and [MIRROR_API.md](MIRROR_API.md)
2. **Learn Rust syntax** → [SYNTAX.md](SYNTAX.md)
3. **Study the demo** → [demo/](demo/) (FFI Hybrid), [chrono_machines](https://github.com/seuros/chrono_machines) and [lease_machines](https://github.com/seuros/lease_machines) (Hardened Boundary)
4. **Build something** → copy the demo's layout, or a fleet gem's

**Remember:** Start with Ruby. Measure. Port what's hot. Keep it readable. Let the core decide and the boundary guard.

**Welcome to Matryoshka.**
