# A Rex module's pod: its Swift and the Swift Spec generated from ../rust/src/rex.rs. Its Rust is linked by the
# app (RexLink), so the pod vendors no library.
Pod::Spec.new do |s|
  s.name           = 'RexFixtureGreeter'
  s.version        = '0.1.0'
  s.summary        = 'A Rex module implemented in Swift'
  s.license        = 'MIT'
  s.author         = 'Rex'
  s.homepage       = 'https://github.com/ImproveLabs/Rex'
  s.platforms      = { :ios => '18.0', :osx => '15.0' }
  s.swift_version  = '6.0'
  s.source         = { git: 'https://github.com/ImproveLabs/Rex.git' }
  s.static_framework = true

  s.source_files = '*.swift', 'generated/*.swift'
  # RexCore, and the Swift flags for Rex's macros, from the Podfile's `require` of rex_modules.rb.
  rex_module_dependencies(s) if defined?(rex_module_dependencies)
end
