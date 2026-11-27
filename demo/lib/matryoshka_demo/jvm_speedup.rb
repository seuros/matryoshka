# frozen_string_literal: true

# JRuby-specific Java backend
# Only loads on JRuby, provides native JVM performance

# Check if we're on JRuby
return unless RUBY_ENGINE == 'jruby'

# Check if JVM speedup is explicitly disabled
if !ENV.fetch('DISABLE_MATRYOSHKA_NATIVE', '').empty? || !ENV.fetch('DISABLE_MATRYOSHKADEMO_NATIVE', '').empty?
  return
end

begin
  require 'java'

  # Add compiled classes directory to classpath
  classes_dir = File.expand_path('../../ext/jvm/classes', __dir__)
  $CLASSPATH << classes_dir if File.directory?(classes_dir)

  # Import Java class
  java_import 'io.matryoshka.demo.PrimeCounter'

  module MatryoshkaDemo
    module JvmSpeedup
      module ClassMethods
        def count_primes(limit)
          integer!(limit, 'limit', PrimeCounter::MAX_LIMIT)
          JvmSpeedup.memory { Java::IoMatryoshkaDemo::PrimeCounter.countPrimes(limit) }
        end

        def nth_prime(n)
          return nil if integer!(n, 'n', PrimeCounter::MAX_N) < 1

          JvmSpeedup.memory { Java::IoMatryoshkaDemo::PrimeCounter.nthPrime(n) }
        end
      end

      # The JVM's OutOfMemoryError as the NoMemoryError the other tiers raise.
      def self.memory
        yield
      rescue Java::JavaLang::OutOfMemoryError
        raise NoMemoryError, 'failed to allocate memory'
      end

      def self.prepended(base)
        base.singleton_class.prepend(ClassMethods)
      end
    end

    PrimeCounter.prepend(JvmSpeedup)

    # Debug: confirm JVM backend loaded
    unless ENV.fetch('DEBUG_MATRYOSHKA', '').empty?
      warn "MatryoshkaDemo: JVM backend loaded (JRuby)"
    end
  end

rescue LoadError, NameError => e
  # Java class not found or compilation failed
  # Silently fall back to pure Ruby
  unless ENV.fetch('DEBUG_MATRYOSHKA', '').empty?
    warn "MatryoshkaDemo: JVM backend failed to load: #{e.message}"
    warn "Falling back to pure Ruby"
  end
end
