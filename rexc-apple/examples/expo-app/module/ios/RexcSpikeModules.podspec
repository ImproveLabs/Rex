# The Rexc spike's modules: the Rexc modules, the harness that the JavaScript driver calls, and the Rust static library that calls
# the same modules from Rust. Autolinking finds the modules by scanning the Swift sources.
Pod::Spec.new do |s|
  s.name           = 'RexcSpikeModules'
  s.version        = '0.0.1'
  s.summary        = 'Rexc modules called from Hermes and from Rust'
  s.license        = 'MIT'
  s.author         = 'Rexc'
  s.homepage       = 'https://example.invalid/rexc'
  s.platforms      = { :ios => '18.0' }
  s.swift_version  = '6.0'
  s.source         = { git: 'https://example.invalid/rexc.git' }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'
  s.dependency 'RexcCore'

  s.source_files = '*.swift', 'Rexc/generated/*.swift'
  s.preserve_paths = 'RexcCoreC/**', 'bin/**', 'rust/**'
  # The Rust staticlib (rexc-spike, aarch64-apple-ios-sim). The app links it with `-l`, so the linker
  # takes only what the app reaches, and dead stripping applies to it as to the rest.
  s.vendored_libraries = 'rust/librexc_spike.a'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'SWIFT_COMPILATION_MODE' => 'wholemodule',
    # -internalize-at-link: swiftc marks public symbols (the @c vtables too) [no dead strip];
    # with it, dead stripping keeps the vtables that Rust references and drops the others.
    'OTHER_SWIFT_FLAGS' => '$(inherited) -Xfrontend -internalize-at-link -load-plugin-executable "${PODS_TARGET_SRCROOT}/bin/RexcMacros#RexcMacros" -Xcc -fmodule-map-file="${PODS_TARGET_SRCROOT}/RexcCoreC/module.modulemap"',
  }
end
