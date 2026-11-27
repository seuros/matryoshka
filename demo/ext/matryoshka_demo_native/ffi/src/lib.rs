//! The middle doll: reads Ruby values with matryona's readers, hands plain
//! Rust values to the core, raises its refusals. No `as` casts, no coercion
//! methods, no `unsafe`, nothing the caller can turn into an abort.
use magnus::{Error, Ruby, Value, function};
use matryona_machines::ruby::integer_in;
use matryoshka_demo_core::{MAX_LIMIT, MAX_N, Refusal};

/// The core's ceiling as the reader's upper bound.
fn ceiling(max: u64) -> i64 {
    i64::try_from(max).unwrap_or(i64::MAX)
}

/// `TooLarge` only reaches here where `usize` is narrower than the ceiling;
/// `NoMemory` is what Ruby's own allocator raises.
fn raise(ruby: &Ruby, refusal: Refusal) -> Error {
    let class = match refusal {
        Refusal::TooLarge => ruby.exception_range_error(),
        Refusal::NoMemory => ruby.exception_no_mem_error(),
    };
    Error::new(class, refusal.to_string())
}

/// `limit`: exactly an Integer up to `MAX_LIMIT`, or `TypeError`/`RangeError`.
/// Below 2 there are no primes, negatives included (same as the Ruby tier).
fn count_primes(ruby: &Ruby, limit: Value) -> Result<u64, Error> {
    let limit = integer_in(limit, "limit", i64::MIN..=ceiling(MAX_LIMIT))?;
    let Ok(limit) = u64::try_from(limit) else {
        return Ok(0);
    };
    matryoshka_demo_core::count_primes(limit).map_err(|refusal| raise(ruby, refusal))
}

/// `n`: exactly an Integer up to `MAX_N`; `nil` for `n < 1`.
fn nth_prime(ruby: &Ruby, n: Value) -> Result<Option<u64>, Error> {
    let n = integer_in(n, "n", i64::MIN..=ceiling(MAX_N))?;
    let Ok(n) = u64::try_from(n) else {
        return Ok(None);
    };
    matryoshka_demo_core::nth_prime(n).map_err(|refusal| raise(ruby, refusal))
}

#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    let module = ruby.define_module("MatryoshkaDemoNative")?;
    module.define_module_function("count_primes", function!(count_primes, 1))?;
    module.define_module_function("nth_prime", function!(nth_prime, 1))?;
    Ok(())
}
