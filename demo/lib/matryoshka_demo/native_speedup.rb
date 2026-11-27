# frozen_string_literal: true

# DISABLE_MATRYOSHKA_NATIVE turns off every matryoshka gem's native tier,
# DISABLE_MATRYOSHKADEMO_NATIVE only this one's.
return if ENV['DISABLE_MATRYOSHKA_NATIVE'] || ENV['DISABLE_MATRYOSHKADEMO_NATIVE']

begin
  require 'matryoshka_demo_native/matryoshka_demo_native'
rescue LoadError
  # Not compiled, no Cargo, or a Ruby without the C API: the pure Ruby tier stays.
  return
end

module MatryoshkaDemo
  # The Rust tier, prepended so it answers first. The extension reads its
  # arguments with matryona's readers, so it raises what PrimeCounter raises.
  module NativeSpeedup
    module ClassMethods
      def count_primes(limit) = MatryoshkaDemoNative.count_primes(limit)
      def nth_prime(n) = MatryoshkaDemoNative.nth_prime(n)
    end

    def self.prepended(base) = base.singleton_class.prepend(ClassMethods)
  end

  PrimeCounter.prepend(NativeSpeedup)
end
