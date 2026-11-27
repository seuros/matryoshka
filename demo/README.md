# MatryoshkaDemo

A prime counter built as an [FFI Hybrid](../FFI_HYBRID.md) gem: a pure Ruby
tier that answers everywhere, a Rust tier that answers on CRuby, a JVM tier
for JRuby. Same API, same errors, same answers from every tier.

```ruby
require 'matryoshka_demo'

MatryoshkaDemo.count_primes(1_000_000) # => 78498
MatryoshkaDemo.nth_prime(1000)         # => 7919
MatryoshkaDemo.nth_prime(0)            # => nil
MatryoshkaDemo.count_primes(2.5)       # TypeError: limit must be an Integer
MatryoshkaDemo.count_primes(2**33)     # RangeError: limit must be in -9223372036854775808..=4294967296
MatryoshkaDemo.nth_prime(10**8)        # RangeError: n must be in -9223372036854775808..=79536431
MatryoshkaDemo.native?                 # => true when the Rust tier answers
```

## Layout

```
lib/matryoshka_demo/prime_counter.rb    pure Ruby tier, and the argument contract
lib/matryoshka_demo/native_speedup.rb   prepends the Rust tier if it loads
lib/matryoshka_demo/jvm_speedup.rb      prepends the Java tier on JRuby
ext/matryoshka_demo_native/core/        no_std sieve, no Ruby types (a real crate)
ext/matryoshka_demo_native/ffi/         magnus 0.9 + matryona-machines readers
ext/jvm/                                Java port for JRuby
```

## Bounded by design

The sieve's size comes from the caller, so it is checked before anything is
allocated. `limit` goes up to `MAX_LIMIT` = 2^32 (a 512 MiB bitset on the
Rust and Java tiers). `n` goes up to `MAX_N` = 79,536,431, the last `n` whose
sieve fits under that. Every tier computes both from the same integers
(`upper_bound(n) = n * bit_length(n) * 2`) and raises the same `RangeError`.
The Rust core allocates with `try_reserve_exact`, so an allocator that says
no is a `NoMemoryError`, not an abort.

Before this, `count_primes(2**62)` on the Rust tier asked for 2^59 bytes and
the allocation failure aborted the Ruby process, and `nth_prime` sized its
sieve with an unchecked multiplication that wrapped.

The `ffi` crate is the whole middle doll:

```rust
fn count_primes(ruby: &Ruby, limit: Value) -> Result<u64, Error> {
    let limit = integer_in(limit, "limit", i64::MIN..=ceiling(MAX_LIMIT))?; // exactly an Integer, bounded
    let Ok(limit) = u64::try_from(limit) else { return Ok(0) };             // negatives: no primes
    matryoshka_demo_core::count_primes(limit).map_err(|refusal| raise(ruby, refusal))
}
```

No `as` casts, no `to_int`, no `unsafe`. The pure Ruby tier raises the same
`TypeError`/`RangeError` text, so the test suite cannot tell the tiers apart.

## Build and test

```bash
bundle install
bundle exec rake compile                                # copies the bundle into lib/
bundle exec rake compile:jvm                            # JRuby: builds ext/jvm/classes
REQUIRE_NATIVE=1 bundle exec rake test                  # fails if the Rust tier did not load
DISABLE_MATRYOSHKA_NATIVE=1 bundle exec rake test       # pure Ruby tier
bundle exec rake bench
```

`DISABLE_MATRYOSHKA_NATIVE` turns off every matryoshka gem's native tier,
`DISABLE_MATRYOSHKADEMO_NATIVE` only this one's.

## Numbers

CRuby 4.0.10: `count_primes` ~20x, `nth_prime` ~11x over pure Ruby.
Per-implementation results and why magnus builds only on CRuby:
[IMPLEMENTATIONS.md](IMPLEMENTATIONS.md).
