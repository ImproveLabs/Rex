# A Rexc module's pod: its Swift and the Swift Spec generated from ../rust/src/rexc.rs. Its Rust is linked by the
# app (RexcLink), so the pod vendors no library.
Pod::Spec.new do |s|
  s.name           = 'RexcFixtureGreeter'
  s.version        = '0.1.0'
  s.summary        = 'A Rexc module implemented in Swift'
  s.license        = 'MIT'
  s.author         = 'Rexc'
  s.homepage       = 'https://github.com/ImproveLabs/Rex'
  s.platforms      = { :ios => '18.0', :osx => '15.0' }
  s.swift_version  = '6.0'
  s.source         = { git: 'https://github.com/ImproveLabs/Rex.git' }
  s.static_framework = true

  s.source_files = '*.swift', 'generated/*.swift'
  # RexcCore, and the Swift flags for Rexc's macros, from the Podfile's `require` of rexc_modules.rb.
  rexc_module_dependencies(s) if defined?(rexc_module_dependencies)
end
