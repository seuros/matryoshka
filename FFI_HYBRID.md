# FFI Hybrid Pattern

**A Ruby gem with a pure Ruby tier that answers everywhere and a Rust tier
that answers faster where it can load. Same API, same errors, same answers.**

Reference: [`demo/`](demo/) (prime counter: Ruby, Rust and JVM tiers, one
test suite).

If the native side holds state across calls, returns value objects that come
back later, or refuses operations, you want the
[Hardened Boundary](HARDENED_BOUNDARY.md) instead. Two implementations of a
stateful decision are two sources of truth.

---

## Overview

```mermaid
graph TB
    subgraph Gem["Ruby gem"]
        API[Public API]
        Ruby["Pure Ruby tier<br/>defines the contract"]
        subgraph FFILayer["Native tier (optional)"]
            Magnus["magnus 0.9 + matryona readers<br/>same contract, enforced natively"]
            subgraph Core["Rust core"]
                Logic["no_std<br/>standalone crate"]
            end
        end
    end

    API --> Ruby
    API -.->|prepended if it loads| Magnus
    Magnus --> Logic

    style Gem fill:#e8f5e9,stroke:#4caf50
    style Ruby fill:#fff3e0,stroke:#ff9800
    style FFILayer fill:#ffe0b2,stroke:#ff5722
    style Core fill:#ffccbc,stroke:#d84315
```

1. A **pure Ruby tier**, complete and tested on its own.
2. A **`no_std` Rust core** with no Ruby types, publishable to crates.io.
3. A thin **magnus binding** that reads arguments with
   [`matryona-machines`](https://github.com/seuros/matryona_machines) and calls
   the core.
4. A **loader** that prepends the native methods if the extension loads.

The parity rule: **the test suite cannot tell which tier answered.** That
covers valid answers *and* the exception class and message for bad input.

---

## When to use

**Good fit:** pure functions over Integers, Floats, Strings and byte buffers.
Parsers, encoders, hashing, numeric kernels, sieves, scoring.

**Bad fit:**
- Network-bound work (latency dwarfs CPU).
- Metaprogramming-heavy code (nothing to compute).
- Stateful engines and value objects: use the [Hardened Boundary](HARDENED_BOUNDARY.md).
- Anything where the Ruby and Rust tiers would need different semantics:
  use the [Mirror API](MIRROR_API.md).

---

## Layer 1: Pure Ruby tier

It defines the contract, including what bad input raises. Match matryona's
messages so the native tier can be byte-for-byte identical:

```ruby
# lib/matryoshka_demo/prime_counter.rb
module MatryoshkaDemo
  class PrimeCounter
    I64_MIN = -(2**63)

    MAX_LIMIT = 2**32

    def self.integer!(value, name, max)
      raise TypeError, "#{name} must be an Integer" unless Integer === value
      raise RangeError, "#{name} must be in #{I64_MIN}..=#{max}" unless value.between?(I64_MIN, max)

      value
    end
    private_class_method :integer!

    def self.count_primes(limit)
      integer!(limit, 'limit', MAX_LIMIT)
      return 0 if limit < 2
      # ... sieve ...
    end
  end
end
```

`Integer === value`, not `value.respond_to?(:to_int)`: coercion runs caller
code and turns `2.5` into `2`. Both tiers refuse it.

---

## Layer 2: Rust core (`no_std`)

```
ext/matryoshka_demo_native/
├── Cargo.toml          # workspace
├── core/               # the crate with independent value
└── ffi/                # the cdylib
```

```toml
# ext/matryoshka_demo_native/Cargo.toml
[workspace]
members = ["core", "ffi"]
resolver = "3"

[workspace.package]
edition = "2024"
rust-version = "1.99"

[workspace.dependencies]
matryoshka-demo-core = { path = "./core" }
```

```rust
// core/src/lib.rs
#![no_std]
extern crate alloc;

/// Largest `limit` count_primes takes: 2^32 numbers, one bit each.
pub const MAX_LIMIT: u64 = 1 << 32;
/// Largest `n` nth_prime takes: the last whose sieve fits MAX_LIMIT.
pub const MAX_N: u64 = max_n();

pub enum Refusal { TooLarge, NoMemory }

pub fn count_primes(limit: u64) -> Result<u64, Refusal> { /* bit sieve */ }
pub fn nth_prime(n: u64) -> Result<Option<u64>, Refusal> { /* ... */ }
```

- **Bound anything the caller sizes.** `count_primes(2**62)` asks for 2^59
  bytes. In Rust a failed allocation *aborts the process* (it isn't even a
  panic), taking the Ruby VM with it. So: a documented ceiling checked
  before allocating, `Vec::try_reserve_exact` instead of `resize`/`with_capacity`,
  and `checked_mul` wherever a size is computed.
- `#![no_std]`; take `alloc` only if you need it, behind a feature if the
  crate should also run allocation-free.
- No Ruby types, no clock, no I/O, no RNG: the caller supplies them.
- No `unwrap`/`expect`/indexing panics at run time
  (`#![cfg_attr(not(test), deny(clippy::indexing_slicing))]`).
- Edition 2024, clippy `pedantic` + `nursery`.

---

## Layer 3: magnus binding

```toml
# ffi/Cargo.toml
[package]
name = "matryoshka_demo_native"
version = "0.1.0"
edition.workspace = true
rust-version.workspace = true

[lib]
crate-type = ["cdylib"]

[dependencies]
matryoshka-demo-core = { workspace = true }
magnus = ">=0.9"
matryona-machines = { version = ">=0.7", features = ["ruby"] }

[lints.rust]
unsafe_code = "deny"
```

Do **not** enable magnus's `embed` feature in an extension. It links libruby
into the `.bundle`/`.so`, which is for programs that *host* a VM (tests,
CLIs), not for code loaded *by* one.

```rust
// ffi/src/lib.rs
use magnus::{Error, Ruby, Value, function};
use matryona_machines::ruby::integer_in;
use matryoshka_demo_core::{MAX_LIMIT, MAX_N, Refusal};

fn ceiling(max: u64) -> i64 {
    i64::try_from(max).unwrap_or(i64::MAX)
}

fn raise(ruby: &Ruby, refusal: Refusal) -> Error {
    let class = match refusal {
        Refusal::TooLarge => ruby.exception_range_error(),
        Refusal::NoMemory => ruby.exception_no_mem_error(),
    };
    Error::new(class, refusal.to_string())
}

fn count_primes(ruby: &Ruby, limit: Value) -> Result<u64, Error> {
    let limit = integer_in(limit, "limit", i64::MIN..=ceiling(MAX_LIMIT))?;
    let Ok(limit) = u64::try_from(limit) else { return Ok(0) }; // negatives only
    matryoshka_demo_core::count_primes(limit).map_err(|refusal| raise(ruby, refusal))
}

fn nth_prime(ruby: &Ruby, n: Value) -> Result<Option<u64>, Error> {
    let n = integer_in(n, "n", i64::MIN..=ceiling(MAX_N))?;
    let Ok(n) = u64::try_from(n) else { return Ok(None) };
    matryoshka_demo_core::nth_prime(n).map_err(|refusal| raise(ruby, refusal))
}

#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    let module = ruby.define_module("MatryoshkaDemoNative")?;
    module.define_module_function("count_primes", function!(count_primes, 1))?;
    module.define_module_function("nth_prime", function!(nth_prime, 1))?;
    Ok(())
}
```

Why take `Value` and not `i64`? magnus's own `i64` conversion calls
`to_int`, so `count_primes(2.5)` would quietly become `count_primes(2)` and
an object with a `to_int` method would run inside your call. matryona's
`integer_in` reads the Integer natively: `TypeError` for anything else,
`RangeError` naming the range (`"limit must be in -9223372036854775808..=4294967296"`),
no Ruby method runs. Then `try_from`, never `as`: `attempt as u8` turns 256
into 0, and `usize::try_from(..).map_or(0, ..)` would turn a too-big value on
a 32-bit target into "no primes".

Readers worth knowing even in this tier:

| Need | Reader | Refuses |
|------|--------|---------|
| Integer in a type | `integer::<T>(v, "name")` | Float, String, `to_int` objects; out of range |
| Integer in a range | `integer_in(v, "name", 1..=64)` | outside the range, named in the message |
| Non-zero | `positive::<NonZero<u32>>` | 0 and negatives |
| Float or Integer as `f64` | `real`, `finite` | Rational, BigDecimal, String, `to_f` objects; `finite` also NaN/∞ |
| Exactly `true`/`false` | `boolean` | truthiness |
| String bytes / UTF-8 text | `bytes`, `utf8` | non-Strings, subclasses, invalid UTF-8; no transcoding |
| Nanosecond spans | `duration`, `instant`, `nanoseconds` | Floats; values past `u64`/`Duration::MAX` |

Full contract: the [matryona README](https://github.com/seuros/matryona_machines#contract).

---

## Layer 4: build

`extconf.rb` must never fail `gem install` on a platform where the native
tier cannot exist. A failing `make` fails the install; it does not fall back.
So skip the impossible platforms up front and only build where it can work:

```ruby
# ext/matryoshka_demo_native/extconf.rb
if %w[jruby truffleruby].include?(RUBY_ENGINE)
  puts "Skipping native extension on #{RUBY_ENGINE}"
  File.write('Makefile', "all:\n\t@echo 'Skipping'\ninstall:\n\t@echo 'Skipping'\n")
  exit 0
end

unless system('cargo --version > /dev/null 2>&1')
  warn 'Cargo not found; using the pure Ruby tier.'
  File.write('Makefile', "all:\n\t@echo 'Skipping'\ninstall:\n\t@echo 'Skipping'\n")
  exit 0
end

require 'mkmf'
require 'rb_sys/mkmf'

create_rust_makefile('matryoshka_demo_native/matryoshka_demo_native') do |r|
  r.ext_dir = 'ffi'
  r.profile = ENV.fetch('RB_SYS_CARGO_PROFILE', :release).to_sym
end
```

TruffleRuby compiles C extensions natively since 24.0, but magnus still
does not build on it (40.0: no `RBasic.flags`/`klass`, no GC write
barriers). Details: [demo/IMPLEMENTATIONS.md](demo/IMPLEMENTATIONS.md).

Plain `cargo build` of the `ffi` crate fails to link on macOS (it needs
rb_sys's `-undefined dynamic_lookup`); build it through `rake compile`.
`cargo test -p <core>` works directly.

---

## Layer 5: loader

Prepend, don't reopen. A prepended module needs no `$VERBOSE` juggling, is
visible in `ancestors`, and can be detected:

```ruby
# lib/matryoshka_demo/native_speedup.rb
return if ENV['DISABLE_MATRYOSHKA_NATIVE'] || ENV['DISABLE_MATRYOSHKADEMO_NATIVE']

begin
  require 'matryoshka_demo_native/matryoshka_demo_native'
rescue LoadError
  return # pure Ruby tier stays
end

module MatryoshkaDemo
  module NativeSpeedup
    module ClassMethods
      def count_primes(limit) = MatryoshkaDemoNative.count_primes(limit)
      def nth_prime(n) = MatryoshkaDemoNative.nth_prime(n)
    end

    def self.prepended(base) = base.singleton_class.prepend(ClassMethods)
  end

  PrimeCounter.prepend(NativeSpeedup)
end
```

`MatryoshkaDemo.native?` asks `PrimeCounter.singleton_class.ancestors` for
`NativeSpeedup::ClassMethods`, so tests and benchmarks can tell which tier
answered.

`DISABLE_MATRYOSHKA_NATIVE` switches off every matryoshka gem's native tier;
`DISABLE_<GEM>_NATIVE` only one.

Any other tier (the demo's JVM tier for JRuby) calls the same
`integer!` contract before delegating, or it drifts.

---

## Testing both tiers

One suite, run once per tier. Assert the exceptions, not just the answers:

```ruby
def test_non_integer_is_type_error
  [2.5, '10', nil, 10r].each do |value|
    error = assert_raises(TypeError) { MatryoshkaDemo.count_primes(value) }
    assert_equal 'limit must be an Integer', error.message
  end
end

def test_native_tier_loaded_when_required
  skip unless ENV['REQUIRE_NATIVE']
  assert MatryoshkaDemo.native?
end
```

```bash
bundle exec rake compile
REQUIRE_NATIVE=1 bundle exec rake test             # CI: fail if the Rust tier silently didn't load
DISABLE_MATRYOSHKA_NATIVE=1 bundle exec rake test  # pure Ruby tier
mise exec ruby@jruby-10.1.3.0 java@latest -- bundle exec rake test
```

`REQUIRE_NATIVE` matters: without it, a broken build is a green CI run on
the slow tier.

And compare the tiers directly. The native tier is prepended, so
`super_method` still reaches the Ruby it replaced; run both on the same
random inputs and edges and assert identical answers *and* errors
(`DifferentialTest` in the demo, explained in
[MIGRATION.md](MIGRATION.md#stage-2-both-tiers-live-ffi-hybrid)).

---

## Publishing

```bash
cargo publish -p matryoshka-demo-core   # the core is a crate in its own right
gem build matryoshka_demo.gemspec
gem push matryoshka_demo-0.1.0.gem
```

```ruby
spec.required_ruby_version = '>= 4.0'
spec.extensions = ['ext/matryoshka_demo_native/extconf.rb'] unless %w[jruby truffleruby].include?(RUBY_ENGINE)
spec.add_development_dependency 'rb_sys', '~> 0.9'
```

Consider precompiled platform gems (`rb-sys-dock`) so most users never need
Cargo.

---

## Troubleshooting

| Symptom | Cause |
|---------|-------|
| `ld: symbol(s) not found ... _rb_*` from `cargo build` | Expected outside rb_sys; use `rake compile`. |
| `LoadError` after `rake compile` | Bundle not copied to `lib/<gem>_native/`; check the compile task. |
| Tests green, but slow | Native tier didn't load; run with `REQUIRE_NATIVE=1`. |
| Tiers disagree on `2.5` or `2**64` | One tier coerces. Use `integer!` in Ruby, `integer::<T>` in Rust. |
| `IllegalArgumentException` on JRuby | Java tier throws where Ruby returns `nil`; guard in the Ruby wrapper. |
| Process dies with a crash report on a huge argument | An allocation sized from the argument failed and Rust aborted. Bound it before allocating; `try_reserve_exact`. |
| `NegativeArraySizeException` past 2^31 on JRuby | `(int)` cast or `java.util.BitSet`; index with `long` and a `long[]` bitset. |

---

## Next steps

1. [MIGRATION.md](MIGRATION.md): this pattern is stage 2; what comes before and after.
2. [demo/](demo/): the whole pattern, ~150 lines of Ruby and Rust.
3. [SYNTAX.md](SYNTAX.md): Ruby → Rust reading guide.
4. [HARDENED_BOUNDARY.md](HARDENED_BOUNDARY.md): when the native tier grows state.
