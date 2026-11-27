# Ruby Implementations

Which tier answers on which Ruby, and why.

## Matrix

Re-checked 2026-11-27 with magnus 0.9, matryona-machines 0.7, Rust 1.99.

| Ruby | Rust tier (magnus) | JVM tier | Pure Ruby | Answers with |
|------|--------------------|----------|-----------|--------------|
| CRuby 4.0.10 | builds, tested | n/a | tested | Rust |
| JRuby 10.1.3 | impossible | tested (`ext/jvm`) | tested | Java |
| TruffleRuby 40.0 | **does not build** | JVM build only | works | Pure Ruby (GraalVM JIT) |

Every tier raises the same errors for the same input
(`"limit must be an Integer"`, `"limit must be in -9223372036854775808..=4294967296"`,
`"n must be in -9223372036854775808..=79536431"`) and answers `nil` for
`nth_prime(n < 1)`. `test/prime_counter_test.rb` runs
unchanged against each.

## Why the Rust tier stops at CRuby

**JRuby.** Its `ruby.h` is one line, `#error JRuby does not support native
extensions`. Patching `RbConfig::MAKEFILE_CONFIG` gets `extconf.rb` and the
Makefile through (rb_sys reads that config for the target triple; JRuby has
55 keys to CRuby's 246, `target_os` is `nil`), and compilation then dies on
the header. There is no Ruby C API to bind to. A JRuby tier is a JVM tier:
`ext/jvm/src/main/java/io/matryoshka/demo/PrimeCounter.java`, loaded by
`lib/matryoshka_demo/jvm_speedup.rb`. (The `ffi` gem with a C-ABI export is
the other route; it gives up magnus's exceptions and GC integration, so it
is not shown here.)

**TruffleRuby.** Since 24.0 C extensions compile natively with the system
toolchain (no more Sulong), so `pg`-style C gems work. magnus does not: it
reaches into CRuby internals that TruffleRuby's headers leave out. On 40.0
with magnus 0.9:

```
error[E0609]: no field `flags` on type `&rb_sys::RBasic`        (7x)
error[E0609]: no field `klass` on type `&rb_sys::RBasic`
error[E0432]: unresolved imports `rb_sys::rb_gc_writebarrier`, `rb_sys::rb_gc_writebarrier_unprotect`
error[E0599]: no variant ... `RUBY_ENC_CODERANGE_MASK`           (2x)
```

So `extconf.rb` skips both JRuby and TruffleRuby with a stub Makefile
(a failing `make` would fail `gem install`, not fall back). The pure Ruby tier is the right answer there anyway: GraalVM's JIT runs it
6-13x faster than CRuby runs the same Ruby (measured on 25.0, below).

## Ceilings

`limit <= 2^32` and `n <= 79,536,431` on every tier, checked before
allocating. At the ceiling (Rust tier, CRuby 4.0.10): `count_primes(2**32)`
= 203,280,221 and `nth_prime(79_536_431)` = 1,601,793,079, about 93 s for
both together and 554 MB peak RSS. The Java tier is long-indexed
(`long[]`, not `java.util.BitSet`, whose int indices stop at 2^31) and
answers `count_primes(3_000_000_000)` = 144,449,537. The pure Ruby tier
accepts the same range but needs a tagged `VALUE` per number, ~32 GiB at
the ceiling, and will raise `NoMemoryError` on most machines first.

## Numbers

Best of 5, `count_primes(n)` / `nth_prime(n)`, Apple M-series.

CRuby 4.0.10 (2026-11-27):

| | Pure Ruby | Rust tier | |
|---|---|---|---|
| `count_primes(10_000)` | 0.78 ms | 0.04 ms | 20x |
| `count_primes(100_000)` | 9.08 ms | 0.39 ms | 23x |
| `count_primes(1_000_000)` | 83.5 ms | 4.21 ms | 20x |
| `count_primes(10_000_000)` | 922 ms | 40.9 ms | 23x |
| `nth_prime(1_000)` | 0.78 ms | 0.07 ms | 11x |
| `nth_prime(10_000)` | 10.7 ms | 0.97 ms | 11x |
| `nth_prime(100_000)` | 137 ms | 12.1 ms | 11x |

Across implementations, `count_primes(1_000_000)`, hot (2025-10, CRuby 3.4.7,
JRuby 10.0.2, TruffleRuby 25.0; not re-measured):

| Ruby | Tier | Cold | Hot |
|------|------|------|-----|
| CRuby | Rust | 3.42 ms | 3.42 ms |
| JRuby | Java | 22.0 ms | 5.39 ms |
| TruffleRuby | Pure Ruby | 174 ms | 14.5 ms |
| CRuby | Pure Ruby | 108 ms | 105 ms |
| JRuby | Pure Ruby | 348 ms | 296 ms |

The speedup is the sieve, not the language: Ruby's `Array` of `true`/`false`
costs a tagged `VALUE` (8 bytes) per number, the Rust core one bit
(`BitSieve`), so the Rust sieve for 10M fits in 1.25 MB against 80 MB.
`nth_prime` gains less because both tiers stop as soon as they reach `n`.

## Reproduce

```bash
mise exec ruby@4.0.10 -- bundle exec rake compile
REQUIRE_NATIVE=1 mise exec ruby@4.0.10 -- bundle exec rake test bench
DISABLE_MATRYOSHKA_NATIVE=1 mise exec ruby@4.0.10 -- bundle exec rake test bench
mise exec ruby@jruby-10.1.3.0 java@latest -- bundle exec rake compile:jvm test
```
