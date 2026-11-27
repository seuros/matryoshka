# frozen_string_literal: true

require 'benchmark'
require_relative '../lib/matryoshka_demo'

puts "MatryoshkaDemo Benchmark"
puts "=" * 60
puts

# Whichever tier was prepended last answers; ask the method lookup, not a guess.
TIERS = {
  'MatryoshkaDemo::NativeSpeedup::ClassMethods' => 'Rust (magnus)',
  'MatryoshkaDemo::JvmSpeedup::ClassMethods' => 'Java (JRuby interop)',
  'MatryoshkaDemo::TruffleSpeedup::ClassMethods' => 'Java (TruffleRuby Polyglot)'
}.freeze
answering = MatryoshkaDemo::PrimeCounter.singleton_class.ancestors.first
backend = TIERS.fetch(answering.name.to_s, 'Pure Ruby')

puts "Ruby: #{RUBY_ENGINE} #{RUBY_VERSION}"
puts "Backend: #{backend}"
puts

# Cold start benchmark (first run)
puts "COLD START (first run, no warmup)"
puts "-" * 60

result = nil
cold_time = Benchmark.realtime do
  result = MatryoshkaDemo.count_primes(1_000_000)
end

puts "count_primes(1_000_000): #{(cold_time * 1000).round(2)}ms"
puts "Result: #{result} primes"
puts

# Warmup for JIT (especially important for JVM)
puts "Warming up JIT (20 iterations)..."
20.times { MatryoshkaDemo.count_primes(100_000) }
puts

# Hot benchmark (after JIT warmup)
puts "HOT (after JIT warmup)"
puts "-" * 60

hot_time = Benchmark.realtime do
  result = MatryoshkaDemo.count_primes(1_000_000)
end

puts "count_primes(1_000_000): #{(hot_time * 1000).round(2)}ms"
puts "Result: #{result} primes"
puts "Speedup vs cold: #{(cold_time / hot_time).round(2)}x"
puts

# Comparison at different scales
[10_000, 100_000, 1_000_000, 10_000_000].each do |limit|
  time = Benchmark.realtime do
    MatryoshkaDemo.count_primes(limit)
  end

  puts "count_primes(#{limit.to_s.rjust(10)}): #{(time * 1000).round(2).to_s.rjust(8)}ms"
end

puts
puts "nth_prime benchmark"
puts "-" * 60

[100, 1_000, 10_000, 100_000].each do |n|
  time = Benchmark.realtime do
    MatryoshkaDemo.nth_prime(n)
  end

  puts "nth_prime(#{n.to_s.rjust(7)}): #{(time * 1000).round(2).to_s.rjust(8)}ms"
end
