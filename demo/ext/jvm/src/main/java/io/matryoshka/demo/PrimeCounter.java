package io.matryoshka.demo;

/**
 * JVM tier of MatryoshkaDemo: the same bit sieve as the Rust core.
 *
 * The Ruby wrapper checks every argument first (exactly an Integer, limit
 * up to 2^32, n up to MAX_N), so this class only sees valid input. It is
 * long-indexed throughout: java.util.BitSet and int casts stop at 2^31.
 */
public final class PrimeCounter {

    /** Largest limit countPrimes takes; the Rust core's MAX_LIMIT. */
    public static final long MAX_LIMIT = 1L << 32;

    private PrimeCounter() {}

    /** Count primes up to and including limit (0 for limit below 2). */
    public static long countPrimes(long limit) {
        checkLimit(limit);
        if (limit < 2) {
            return 0;
        }
        long[] sieve = sieve(limit);
        long count = 0;
        for (long word : sieve) {
            count += Long.bitCount(word);
        }
        return count;
    }

    /** The nth prime, 1-indexed; n must be at least 1. */
    public static long nthPrime(long n) {
        if (n < 1) {
            throw new IllegalArgumentException("n must be at least 1");
        }
        long bound = upperBound(n);
        checkLimit(bound);
        long[] sieve = sieve(bound);
        long seen = 0;
        for (long i = 2; i <= bound; i++) {
            if (isSet(sieve, i) && ++seen == n) {
                return i;
            }
        }
        throw new IllegalStateException("upperBound(" + n + ") is below the nth prime");
    }

    /** The Rust core's upper_bound: n * bit_length(n) * 2, 15 below 6. */
    static long upperBound(long n) {
        if (n < 6) {
            return 15;
        }
        long bits = 64 - Long.numberOfLeadingZeros(n);
        return Math.multiplyExact(Math.multiplyExact(n, bits), 2L);
    }

    private static void checkLimit(long limit) {
        if (limit > MAX_LIMIT) {
            throw new IllegalArgumentException("limit exceeds " + MAX_LIMIT);
        }
    }

    /** Bit i set = i is prime, for i in 0..=limit; bits past limit clear. */
    private static long[] sieve(long limit) {
        long size = limit + 1;
        long[] bits = new long[Math.toIntExact((size + 63) >>> 6)];
        java.util.Arrays.fill(bits, -1L);
        int spare = (int) (bits.length * 64L - size);
        bits[bits.length - 1] >>>= spare;
        clear(bits, 0);
        clear(bits, 1);

        for (long i = 2; i * i <= limit; i++) {
            if (isSet(bits, i)) {
                for (long j = i * i; j <= limit; j += i) {
                    clear(bits, j);
                }
            }
        }
        return bits;
    }

    private static boolean isSet(long[] bits, long i) {
        return (bits[(int) (i >>> 6)] & (1L << (i & 63))) != 0;
    }

    private static void clear(long[] bits, long i) {
        bits[(int) (i >>> 6)] &= ~(1L << (i & 63));
    }
}
