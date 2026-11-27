# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/matryoshka_demo'

class PrimeCounterTest < Minitest::Test
  def test_count_primes_small
    assert_equal 0, MatryoshkaDemo.count_primes(0)
    assert_equal 0, MatryoshkaDemo.count_primes(1)
    assert_equal 1, MatryoshkaDemo.count_primes(2)
    assert_equal 2, MatryoshkaDemo.count_primes(3)
    assert_equal 4, MatryoshkaDemo.count_primes(10)
  end

  def test_count_primes_100
    # Primes up to 100: 2,3,5,7,11,13,17,19,23,29,31,37,41,43,47,53,59,61,67,71,73,79,83,89,97
    assert_equal 25, MatryoshkaDemo.count_primes(100)
  end

  def test_count_primes_1000
    assert_equal 168, MatryoshkaDemo.count_primes(1000)
  end

  def test_count_primes_10000
    assert_equal 1229, MatryoshkaDemo.count_primes(10_000)
  end

  def test_nth_prime_small
    assert_equal 2, MatryoshkaDemo.nth_prime(1)
    assert_equal 3, MatryoshkaDemo.nth_prime(2)
    assert_equal 5, MatryoshkaDemo.nth_prime(3)
    assert_equal 7, MatryoshkaDemo.nth_prime(4)
    assert_equal 11, MatryoshkaDemo.nth_prime(5)
  end

  def test_nth_prime_100
    # 100th prime is 541
    assert_equal 541, MatryoshkaDemo.nth_prime(100)
  end

  def test_nth_prime_1000
    # 1000th prime is 7919
    assert_equal 7919, MatryoshkaDemo.nth_prime(1000)
  end

  def test_nth_prime_invalid
    assert_nil MatryoshkaDemo.nth_prime(0)
    assert_nil MatryoshkaDemo.nth_prime(-1)
  end

  def test_non_integer_is_type_error
    [2.5, '10', nil, 10r].each do |value|
      error = assert_raises(TypeError) { MatryoshkaDemo.count_primes(value) }
      assert_equal 'limit must be an Integer', error.message
      assert_raises(TypeError) { MatryoshkaDemo.nth_prime(value) }
    end
  end

  def test_to_int_is_not_consulted
    sneaky = Object.new
    def sneaky.to_int = 10
    assert_raises(TypeError) { MatryoshkaDemo.count_primes(sneaky) }
  end

  MAX_LIMIT = MatryoshkaDemo::PrimeCounter::MAX_LIMIT
  MAX_N = MatryoshkaDemo::PrimeCounter::MAX_N

  def test_ceilings_match_the_rust_core
    assert_equal 2**32, MAX_LIMIT
    assert_equal 79_536_431, MAX_N
  end

  # Every tier raises this exact text: it is matryona's `integer_in` message,
  # and the Ruby tier's. The ceiling is checked before anything is allocated.
  def test_past_the_limit_is_range_error_naming_the_bound
    [MAX_LIMIT + 1, 2**62, 2**64].each do |limit|
      error = assert_raises(RangeError) { MatryoshkaDemo.count_primes(limit) }
      assert_equal "limit must be in -9223372036854775808..=#{MAX_LIMIT}", error.message
    end
  end

  def test_past_max_n_is_range_error_naming_the_bound
    [MAX_N + 1, 2**63 - 1, 2**64].each do |n|
      error = assert_raises(RangeError) { MatryoshkaDemo.nth_prime(n) }
      assert_equal "n must be in -9223372036854775808..=#{MAX_N}", error.message
    end
  end

  def test_below_i64_is_range_error
    assert_raises(RangeError) { MatryoshkaDemo.count_primes(-(2**64)) }
    assert_raises(RangeError) { MatryoshkaDemo.nth_prime(-(2**64)) }
  end

  def test_nth_prime_agrees_with_count_primes
    [1, 2, 5, 6, 7, 100, 1000, 9_999].each do |n|
      p = MatryoshkaDemo.nth_prime(n)
      assert_equal n, MatryoshkaDemo.count_primes(p)
      assert_equal n - 1, MatryoshkaDemo.count_primes(p - 1)
    end
  end

  def test_negative_limit_has_no_primes
    assert_equal 0, MatryoshkaDemo.count_primes(-5)
  end
end

class BackendTest < Minitest::Test
  def test_native_tier_loaded_when_required
    skip 'set REQUIRE_NATIVE=1 to assert the Rust tier' if ENV.fetch('REQUIRE_NATIVE', '').empty?
    why = MatryoshkaDemo.const_defined?(:NATIVE_LOAD_ERROR) ? MatryoshkaDemo::NATIVE_LOAD_ERROR : 'loaded but not prepended, or disabled by env'
    assert MatryoshkaDemo.native?, "expected the Rust tier: #{why}"
  end
end

# The migration check: the Rust port and the Ruby original, side by side in
# one process, on the same inputs. `super_method` skips the prepended tier and
# reaches the pure Ruby implementation it replaced.
class DifferentialTest < Minitest::Test
  EDGES = [-(2**64), -(2**63), -1, 0, 1, 2, 3, 5, 6, 7, 8, 9, 15, 16, 17, 63, 64, 65,
           MatryoshkaDemo::PrimeCounter::MAX_N, MatryoshkaDemo::PrimeCounter::MAX_N + 1,
           MatryoshkaDemo::PrimeCounter::MAX_LIMIT + 1, 2**63, 2.5, '7', nil, 7r].freeze

  def setup
    skip 'no faster tier loaded; nothing to compare' unless faster_tier?
  end

  def test_tiers_agree_on_random_inputs
    rng = Random.new(42)
    300.times do
      assert_same_outcome(:count_primes, rng.rand(0..20_000))
      assert_same_outcome(:nth_prime, rng.rand(0..2_000))
    end
  end

  def test_tiers_agree_on_edges_and_errors
    EDGES.each do |value|
      assert_same_outcome(:count_primes, value) unless large_valid?(value, :count_primes)
      assert_same_outcome(:nth_prime, value) unless large_valid?(value, :nth_prime)
    end
  end

  private

  def faster_tier?
    counter = MatryoshkaDemo::PrimeCounter
    counter.method(:count_primes).owner != counter.singleton_class
  end

  # Valid but slow (a sieve of millions in pure Ruby): skipped.
  def large_valid?(value, name)
    max = name == :count_primes ? MatryoshkaDemo::PrimeCounter::MAX_LIMIT : MatryoshkaDemo::PrimeCounter::MAX_N
    value.is_a?(Integer) && value > 1_000_000 && value <= max
  end

  def assert_same_outcome(name, value)
    fast = MatryoshkaDemo::PrimeCounter.method(name)
    original = fast.super_method
    assert_equal outcome(original, value), outcome(fast, value), "#{name}(#{value.inspect})"
  end

  def outcome(method, value)
    [:ok, method.call(value)]
  rescue StandardError => e
    [e.class, e.message]
  end
end
