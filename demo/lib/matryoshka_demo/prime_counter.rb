# frozen_string_literal: true

module MatryoshkaDemo
  # Pure Ruby tier: the Sieve of Eratosthenes, and the argument contract
  # every other tier (Rust, Java) honours byte for byte.
  class PrimeCounter
    I64_MIN = -(2**63)

    # Largest `limit` count_primes takes; the Rust core's MAX_LIMIT.
    MAX_LIMIT = 2**32

    # A number at least as large as the nth prime: the Rust core's
    # `upper_bound`, same integers (Rosser's bound, `ln` replaced by
    # `2 * bit_length`), so both tiers agree on which `n` fit.
    def self.upper_bound(n)
      n < 6 ? 15 : n * n.bit_length * 2
    end

    # Largest `n` nth_prime takes: the last one whose sieve fits MAX_LIMIT.
    MAX_N = (1..MAX_LIMIT).bsearch { |n| upper_bound(n) > MAX_LIMIT } - 1

    # Exactly an Integer (no `to_int`) in I64_MIN..=max, or TypeError /
    # RangeError naming the argument: matryona's `integer_in` messages.
    def self.integer!(value, name, max)
      raise TypeError, "#{name} must be an Integer" unless Integer === value
      raise RangeError, "#{name} must be in #{I64_MIN}..=#{max}" unless value.between?(I64_MIN, max)

      value
    end
    private_class_method :integer!

    # Count all prime numbers up to `limit` (inclusive).
    # @param limit [Integer] at most MAX_LIMIT
    # @return [Integer]
    def self.count_primes(limit)
      integer!(limit, 'limit', MAX_LIMIT)
      return 0 if limit < 2

      sieve(limit).count(true)
    end

    # The nth prime number, 1-indexed; nil for n < 1.
    # @param n [Integer] at most MAX_N
    # @return [Integer, nil]
    def self.nth_prime(n)
      integer!(n, 'n', MAX_N)
      return nil if n < 1

      seen = 0
      sieve(upper_bound(n)).each_with_index do |prime, i|
        next unless prime

        seen += 1
        return i if seen == n
      end
      nil # unreachable: upper_bound is never below the nth prime
    end

    # true at every prime index in 0..limit.
    def self.sieve(limit)
      is_prime = Array.new(limit + 1, true)
      is_prime[0] = false
      is_prime[1] = false

      i = 2
      while i * i <= limit
        if is_prime[i]
          j = i * i
          while j <= limit
            is_prime[j] = false
            j += i
          end
        end
        i += 1
      end
      is_prime
    end
    private_class_method :sieve
  end
end
