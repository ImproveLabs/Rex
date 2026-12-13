Pod::Spec.new do |s|
  s.name           = '__MODULE__'
  s.version        = '0.1.0'
  s.summary        = 'A Rex module'
  s.license        = 'MIT'
  s.author         = ''
  s.homepage       = 'https://example.invalid'
  s.platforms      = { :ios => '18.0' }
  s.swift_version  = '6.0'
  s.source         = { git: '' }
  s.static_framework = true

  s.source_files = '*.swift', 'generated/*.swift'
  # RexCore and the Swift flags for Rex's macros, from the Podfile's `require` of @improvelabs/rex's rex_modules.rb.
  rex_module_dependencies(s) if defined?(rex_module_dependencies)
end
