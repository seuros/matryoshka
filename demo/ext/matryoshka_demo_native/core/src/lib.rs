//! Prime counting with a bit sieve. `no_std` + `alloc`, no Ruby types.
//!
//! The sieve's size comes from the caller, so it is bounded before anything
//! is allocated: `limit` up to [`MAX_LIMIT`] (a 512 MiB bitset at most), `n`
//! up to [`MAX_N`] (the largest `n` whose sieve fits under that). Past those
//! the call refuses with [`Refusal::TooLarge`]; an allocator that cannot
//! deliver the bitset refuses with [`Refusal::NoMemory`]. Neither panics or
//! aborts.
#![no_std]
#![cfg_attr(not(test), deny(clippy::indexing_slicing))]

extern crate alloc;
use alloc::vec::Vec;
use core::fmt;

/// Largest `limit` [`count_primes`] takes: 2^32 numbers, one bit each.
pub const MAX_LIMIT: u64 = 1 << 32;

/// Largest `n` [`nth_prime`] takes: the last `n` whose [`upper_bound`] is
/// within [`MAX_LIMIT`].
pub const MAX_N: u64 = max_n();

/// Why a call was not honoured. Nothing is allocated either way.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// The sieve would exceed [`MAX_LIMIT`], or this platform's `usize`.
    TooLarge,
    /// The allocator could not provide the bitset.
    NoMemory,
}

impl fmt::Display for Refusal {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::TooLarge => "the sieve would exceed its size limit",
            Self::NoMemory => "failed to allocate memory",
        })
    }
}

/// Count prime numbers up to and including `limit`.
///
/// # Errors
///
/// [`Refusal::TooLarge`] past [`MAX_LIMIT`], [`Refusal::NoMemory`] if the
/// bitset cannot be allocated.
pub fn count_primes(limit: u64) -> Result<u64, Refusal> {
    if limit > MAX_LIMIT {
        return Err(Refusal::TooLarge);
    }
    if limit < 2 {
        return Ok(0);
    }
    let mut sieve = BitSieve::new(limit)?;
    sieve.run();
    Ok(sieve.count())
}

/// The `n`th prime, 1-indexed; `None` for `n == 0`.
///
/// # Errors
///
/// [`Refusal::TooLarge`] past [`MAX_N`], [`Refusal::NoMemory`] if the bitset
/// cannot be allocated.
pub fn nth_prime(n: u64) -> Result<Option<u64>, Refusal> {
    if n == 0 {
        return Ok(None);
    }
    let bound = match upper_bound(n) {
        Some(bound) if bound <= MAX_LIMIT => bound,
        _ => return Err(Refusal::TooLarge),
    };
    let mut sieve = BitSieve::new(bound)?;
    sieve.run();
    let found = sieve.nth(n);
    debug_assert!(found.is_some(), "upper_bound({n}) is below the {n}th prime");
    Ok(found)
}

/// A number at least as large as the `n`th prime, or `None` if it overflows.
///
/// Rosser: `p_n < n (ln n + ln ln n)` for `n >= 6`. `2 * bit_width(n)` is at
/// least `2 log2 n = 2.885 ln n`, which covers both terms; integers only,
/// since `no_std` has no `ln`. Loose (about 2.5x past `n = 10^6`), never short.
#[must_use]
pub const fn upper_bound(n: u64) -> Option<u64> {
    if n < 6 {
        return Some(15);
    }
    // u32 -> u64 widening: lossless (`From` is not const).
    let bits = n.bit_width() as u64;
    match n.checked_mul(bits) {
        Some(product) => product.checked_mul(2),
        None => None,
    }
}

/// Binary search for the last `n` with `upper_bound(n) <= MAX_LIMIT`;
/// `upper_bound` never decreases.
const fn max_n() -> u64 {
    const fn fits(n: u64) -> bool {
        matches!(upper_bound(n), Some(bound) if bound <= MAX_LIMIT)
    }
    let (mut lo, mut hi) = (1, MAX_LIMIT);
    while lo < hi {
        let mid = hi - (hi - lo) / 2; // rounds up, cannot overflow
        if fits(mid) {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }
    lo
}

/// One bit per number in `0..=limit`; set = still possibly prime.
struct BitSieve {
    bits: Vec<u8>,
    limit: usize,
}

impl BitSieve {
    fn new(limit: u64) -> Result<Self, Refusal> {
        let limit = usize::try_from(limit).map_err(|_| Refusal::TooLarge)?;
        let size = limit.checked_add(1).ok_or(Refusal::TooLarge)?;
        let bytes = size.div_ceil(8);

        let mut bits = Vec::new();
        bits.try_reserve_exact(bytes).map_err(|_| Refusal::NoMemory)?;
        bits.resize(bytes, 0xFF); // within the reserved capacity: no reallocation

        // Bits past `limit` in the last byte are not numbers.
        let spare = bytes * 8 - size;
        if let Some(last) = bits.last_mut() {
            *last >>= spare;
        }

        let mut sieve = Self { bits, limit };
        sieve.clear(0);
        sieve.clear(1);
        Ok(sieve)
    }

    fn is_set(&self, n: usize) -> bool {
        self.bits.get(n / 8).is_some_and(|byte| byte & (1 << (n % 8)) != 0)
    }

    fn clear(&mut self, n: usize) {
        if let Some(byte) = self.bits.get_mut(n / 8) {
            *byte &= !(1 << (n % 8));
        }
    }

    fn run(&mut self) {
        let root = isqrt(self.limit);
        for i in 2..=root {
            if self.is_set(i) {
                let mut j = i * i; // i <= sqrt(limit): no overflow
                while j <= self.limit {
                    self.clear(j);
                    match j.checked_add(i) {
                        Some(next) => j = next,
                        None => break,
                    }
                }
            }
        }
    }

    fn count(&self) -> u64 {
        self.bits.iter().map(|byte| u64::from(byte.count_ones())).sum()
    }

    fn nth(&self, n: u64) -> Option<u64> {
        let mut seen = 0;
        for i in 0..=self.limit {
            if self.is_set(i) {
                seen += 1;
                if seen == n {
                    return u64::try_from(i).ok();
                }
            }
        }
        None
    }
}

/// Integer square root (Newton), `no_std`.
const fn isqrt(n: usize) -> usize {
    if n < 2 {
        return n;
    }
    let mut x = n;
    let mut y = x.div_ceil(2);
    while y < x {
        x = y;
        y = x.midpoint(n / x);
    }
    x
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn count_primes_known() {
        for (limit, count) in [(0, 0), (1, 0), (2, 1), (3, 2), (10, 4), (100, 25), (1000, 168)] {
            assert_eq!(count_primes(limit), Ok(count), "limit {limit}");
        }
        assert_eq!(count_primes(10_000), Ok(1229));
        assert_eq!(count_primes(1_000_000), Ok(78_498));
    }

    #[test]
    fn count_primes_every_byte_boundary() {
        // The spare bits of the last byte must never count.
        let is_prime = |k: u64| k >= 2 && (2..k).take_while(|d| d * d <= k).all(|d| !k.is_multiple_of(d));
        let mut expected = 0;
        for limit in 0..200_u64 {
            if is_prime(limit) {
                expected += 1;
            }
            assert_eq!(count_primes(limit), Ok(expected), "limit {limit}");
        }
    }

    #[test]
    fn nth_prime_known() {
        assert_eq!(nth_prime(0), Ok(None));
        for (n, p) in [(1, 2), (2, 3), (3, 5), (4, 7), (5, 11), (6, 13), (100, 541), (1000, 7919)] {
            assert_eq!(nth_prime(n), Ok(Some(p)), "n {n}");
        }
        assert_eq!(nth_prime(10_000), Ok(Some(104_729)));
    }

    #[test]
    fn nth_prime_agrees_with_count_primes() {
        for n in 1..=500 {
            let p = nth_prime(n).unwrap().unwrap();
            assert_eq!(count_primes(p), Ok(n));
            assert_eq!(count_primes(p - 1), Ok(n - 1));
        }
    }

    #[test]
    fn ceilings_refuse_before_allocating() {
        assert_eq!(count_primes(MAX_LIMIT + 1), Err(Refusal::TooLarge));
        assert_eq!(count_primes(u64::MAX), Err(Refusal::TooLarge));
        assert_eq!(nth_prime(MAX_N + 1), Err(Refusal::TooLarge));
        assert_eq!(nth_prime(u64::MAX), Err(Refusal::TooLarge)); // used to wrap
    }

    #[test]
    fn max_n_is_the_last_n_that_fits() {
        assert!(upper_bound(MAX_N).is_some_and(|b| b <= MAX_LIMIT));
        assert!(upper_bound(MAX_N + 1).is_none_or(|b| b > MAX_LIMIT));
        assert_eq!(MAX_N, 79_536_431);
    }

    #[test]
    fn upper_bound_never_short() {
        for n in 1..=1_000 {
            let p = nth_prime(n).unwrap().unwrap();
            assert!(upper_bound(n).unwrap() >= p, "n {n}");
        }
        assert_eq!(upper_bound(u64::MAX), None);
    }
}
