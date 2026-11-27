# frozen_string_literal: true

# DISABLE_MATRYOSHKA_NATIVE turns off every matryoshka gem's native tier,
# DISABLE_MATRYOSHKADEMO_NATIVE only this one's. Set means non-empty: CI
# matrices write `VAR: ''` for "off", and '' is truthy in Ruby.
return if !ENV.fetch('DISABLE_MATRYOSHKA_NATIVE', '').empty? || !ENV.fetch('DISABLE_MATRYOSHKADEMO_NATIVE', '').empty?

begin
  require 'matryoshka_demo_native/matryoshka_demo_native'
rescue LoadError => e
  # Not compiled, no Cargo, or a Ruby without the C API: the pure Ruby tier
  # stays. Kept so a test that requires the Rust tier can say why it's missing.
  MatryoshkaDemo.const_set(:NATIVE_LOAD_ERROR, e.message) if defined?(MatryoshkaDemo)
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
