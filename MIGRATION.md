# Migrating Ruby → Rust, one doll at a time

The point of every pattern here: start in Ruby, end with a Rust crate, and
never have a day where the gem is broken or behaves differently. Each stage
ships. You can stop at any of them.

```mermaid
flowchart LR
    S0["0. Ruby,<br/>portable contract"] --> S1["1. Rust core<br/>+ ported tests"]
    S1 --> S2["2. Both tiers<br/>(FFI Hybrid)"]
    S2 --> S3["3. Rust only<br/>(Hardened Boundary)"]
    S3 --> S4["4. Crate stands alone<br/>(firmware, CLI, services)"]

    style S0 fill:#e74c3c,color:#fff
    style S1 fill:#e67e22,color:#fff
    style S2 fill:#f39c12,color:#fff
    style S3 fill:#c0392b,color:#fff
    style S4 fill:#d35400,color:#fff
```

The worked example throughout is [`demo/`](demo/), and
[chrono_machines](https://github.com/seuros/chrono_machines) went all the way
from stage 0 to stage 4.

---

## Stage 0: write Ruby that can be ported

Almost every migration that hurts hurts because the Ruby leaned on
something Rust doesn't have. Write the Ruby to the contract the Rust will
keep, and the port becomes mechanical.

| Ruby habit | Why it won't port | Portable Ruby |
|------------|-------------------|---------------|
| Integers grow forever | `u64` doesn't; an unbounded size is an allocation that aborts | Declare a ceiling (`MAX_LIMIT = 2**32`) and check it first |
| `Integer(x)`, `x.to_i`, `respond_to?(:to_int)` | `2.5` becomes `2`; caller code runs mid-call | `Integer === x` or `TypeError`, with the message the binding will raise |
| Float seconds, milliseconds | Precision loss; Rust wants `Duration` | Integer nanoseconds everywhere |
| `rand`, `Time.now` inside the logic | A `no_std` core has no RNG and no clock; tests can't be deterministic | Take `draw` and `now` as arguments |
| `raise` for "can't do that now" | Rust returns `Result<T, Refusal>`; exceptions are for bad input | Return a refusal Symbol; raise only `TypeError`/`RangeError` |
| `Struct`, keyword args with defaults | Rust structs are positional, no defaults | `Data.define`, positional, same field order as the struct will have |
| `nil` and `false` as "absent" | `Option<bool>` has three states | Test optionals with `nil?`, never truthiness |
| `x - 1` that may go negative | `u8` can't | Say the edge: `[x - 1, 0].max` |
| `Math.log` in a size estimate | No `ln` in `no_std` | Integer bounds (`n.bit_length`), the same formula in both languages |

The demo's Ruby tier after stage 0
(`lib/matryoshka_demo/prime_counter.rb`): exact Integer checks with
matryona's exact messages, `MAX_LIMIT`/`MAX_N` ceilings, an integer
`upper_bound`. Nothing in it is Ruby-only.

**Exit check:** the minitest suite asserts error classes *and messages*, not
just happy answers. That suite is the spec for every later stage.

---

## Stage 1: port the core, port the tests

```
ext/my_gem_native/
├── Cargo.toml   # workspace, edition 2024, resolver 3
└── core/        # #![no_std], no Ruby types, published to crates.io later
```

- One Ruby method → one Rust function, same name, same order of checks.
  [SYNTAX.md](SYNTAX.md) has the side-by-side forms.
- Ruby's ceilings become `pub const`s; Ruby's refusal Symbols become one
  `Refusal` enum; `TypeError` cases disappear (the type system has them).
- Port the minitest cases as `#[test]`s, same inputs, same answers. Add the
  ones only Rust needs: overflow edges (`u64::MAX`), "refused and unchanged"
  with `matryona_machines::testing::refused`.

The demo: `count_primes(limit: u64) -> Result<u64, Refusal>`, `MAX_LIMIT`,
`MAX_N`, `upper_bound` written in the same integers as the Ruby one, so
`MAX_N` comes out 79,536,431 in both.

**Exit check:** `cargo test -p <core>` green; the core builds for an
embedded target (`cargo build --target thumbv7em-none-eabihf`). If it
doesn't, something std-only crept in.

---

## Stage 2: both tiers live (FFI Hybrid)

Bind the core with magnus and [matryona](https://github.com/seuros/matryona_machines),
prepend it over the Ruby methods, and run **the unchanged Ruby suite against
both tiers**:

```bash
REQUIRE_NATIVE=1 bundle exec rake test             # Rust tier must have loaded
DISABLE_MATRYOSHKA_NATIVE=1 bundle exec rake test  # Ruby tier
```

Then the test that makes the migration safe: the Rust port against the Ruby
original, in one process, on the same inputs. Because the native tier is
*prepended*, `super_method` still reaches the Ruby it replaced:

```ruby
fast = MatryoshkaDemo::PrimeCounter.method(:count_primes) # Rust (prepended)
original = fast.super_method                              # the Ruby original
rng = Random.new(42)
300.times do
  value = rng.rand(0..20_000)
  assert_equal outcome(original, value), outcome(fast, value)
end
# outcome = [:ok, answer] or [error class, message]: errors must agree too
```

([`demo/test/prime_counter_test.rb`](demo/test/prime_counter_test.rb),
`DifferentialTest`, which also runs the edges: `-(2**64)`, `MAX_N + 1`,
`2.5`, `'7'`, `nil`, `7r`.)

This is the stage where ports find out what the Ruby really did. In this
demo it found: the Java tier threw where Ruby answered `nil`; `(int) limit`
broke past 2^31; the Rust tier aborted the process on `2**62` where Ruby
raised. Each one was a divergence nobody had specified.

**Exit check:** differential test green on every tier you ship. You can stay
here forever: JRuby and TruffleRuby keep the Ruby tier, CRuby gets the Rust.

Staying here also keeps irb. `DISABLE_MATRYOSHKA_NATIVE=1` and a
`binding.irb` in the Ruby tier show you exactly what the Rust tier does,
because the differential test holds them equal.

---

## Stage 3: drop the Ruby tier (Hardened Boundary)

**What you give up:** `binding.irb` inside the decision. Once the Ruby
implementation is gone, the logic runs where irb can't follow. If you debug
by stopping and poking around (most Rubyists do), that is the biggest cost
of this stage, bigger than losing JRuby.

Move on when the Ruby tier stops being a cheap mirror:

- the native side starts holding **state** across calls,
- operations **refuse**, and "refused" must provably change nothing,
- or keeping two implementations in step costs more than JRuby support is worth.

What changes:

1. Delete the Ruby *implementation*. Keep the `Data` classes (now sealed,
   validated through the core) and every test.
2. `extconf.rb` stops writing stub Makefiles: a failed build is a failed install.
3. The binding takes over the contract Ruby used to enforce: exact-class
   reads, pinned classes, `keep` for answers that build Ruby objects,
   `symbols!` for refusals. See [HARDENED_BOUNDARY.md](HARDENED_BOUNDARY.md).
4. The differential test retires; the messages it pinned stay in the suite,
   now asserted against Rust alone.

chrono_machines did this when its failure-streak counter and deadline
budgets arrived ([case study](PHILOSOPHY.md#case-study-chronomachines)).

**Exit check:** the same minitest suite, plus `class_lookup_test.rb`, a build
after `GC.compact`, and forged-value tests.

**Getting observability back:**

- **Replay in Rust.** Stage 0 moved the clock and the RNG out of the logic, so
  the core is deterministic: copy the arguments of the call that surprised
  you from irb into a `#[test]` and you have an exact reproduction, with
  `dbg!` and a debugger available.
- **Debug the extension in place.** `RB_SYS_CARGO_PROFILE=dev bundle exec rake compile`
  builds with symbols; `lldb -- ruby -Ilib script.rb` (or `rust-gdb`) breaks
  inside the core from a Ruby process.
- **Make the state visible from Ruby.** Answers are `Data` values and
  refusal Symbols, which `inspect` well. Expose the core's state as a value
  too (lease_machines' `checkpoint` returns a `Data` snapshot of the whole
  authority), so irb can at least see before and after.
- **Name every refusal.** `:full` in irb tells you which branch the core
  took; a generic `false` tells you nothing.

---

## Stage 4: the crate stands alone

The core already is a crate. Publish it, and the gem becomes one consumer:
firmware links it directly, a CLI wraps it, a service embeds it. Because
stage 0 moved clocks and randomness out to the caller, every consumer
supplies its own.

```bash
cargo publish -p my-gem-core
```

---

## When not to migrate

**It's already fast.** A port buys speed and costs irb. If Ruby is fast
enough, the trade is all cost. state_machines is the example: transitions
were never the bottleneck, so the Ruby gem stays Ruby.

**The semantics don't match.** Some designs shouldn't be ported at all: Ruby mutates `vehicle.state` in
place, Rust consumes `Vehicle<Parked>` and returns `Vehicle<Idling>`. Forcing
one through FFI loses what makes the other good.

Both cases are the [Mirror API](MIRROR_API.md): two implementations on
purpose, porting back and forth. The Rust port hardens the algorithm (the
compiler finds every undefined edge), the Ruby side keeps the syntax
beautiful and the logic irb-able. Parity is tracked by a feature matrix
instead of a differential test.
