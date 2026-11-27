# frozen_string_literal: true

# magnus needs CRuby's C API. JRuby has none (its ruby.h is an #error);
# TruffleRuby 40 lacks RBasic.flags/klass and the GC write barriers magnus
# uses. A failing `make` fails `gem install`, so write a no-op Makefile and
# let the pure Ruby (or JVM) tier answer. See ../../IMPLEMENTATIONS.md.
if %w[jruby truffleruby].include?(RUBY_ENGINE)
  puts "Skipping native extension on #{RUBY_ENGINE}; MatryoshkaDemo uses its Ruby/JVM tier"
  File.write('Makefile', "all:\n\t@echo 'Skipping'\ninstall:\n\t@echo 'Skipping'\n")
  exit 0
end

# Check Cargo availability
def cargo_available?
  system('cargo --version > /dev/null 2>&1')
end

unless cargo_available?
  warn 'WARNING: Cargo not found!'
  warn 'MatryoshkaDemo will fall back to pure Ruby.'
  warn 'To enable Rust speedup, install Rust: https://rustup.rs'
  File.write('Makefile', "all:\n\t@echo 'Skipping'\ninstall:\n\t@echo 'Skipping'\n")
  exit 0
end

# Build with rb-sys
require 'mkmf'
require 'rb_sys/mkmf'

create_rust_makefile('matryoshka_demo_native/matryoshka_demo_native') do |r|
  r.ext_dir = 'ffi'
  r.profile = ENV.fetch('RB_SYS_CARGO_PROFILE', :release).to_sym
end
