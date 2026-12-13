# RexCore, the runtime that Rust calls (copied in by expo-app.mjs from rex-apple/Sources/RexCore and
# RexCoreC). With ExpoModulesCore present it compiles its Expo half (RexExpo.swift).
Pod::Spec.new do |s|
  s.name           = 'RexCore'
  s.version        = '0.0.1'
  s.summary        = 'Rex runtime for Apple platforms'
  s.license        = 'MIT'
  s.author         = 'Rex'
  s.homepage       = 'https://example.invalid/rex'
  s.platforms      = { :ios => '18.0' }
  s.swift_version  = '6.0'
  s.source         = { git: 'https://example.invalid/rex.git' }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'
  s.dependency 'React-jsi'

  # rex_buffers.c is RexCoreC's buffer block, which Swift and the Rust library both call; rex-jsi and RexExpoJSI back Rust-implemented JS modules.
  s.source_files = 'RexCore/*.swift', 'RexCoreC/rex_buffers.c', 'rex-jsi/*.cpp', 'RexExpoJSI/*.cpp'
  s.preserve_paths = 'RexCoreC/**', 'rex-jsi/**', 'RexExpoJSI/**', 'bin/**'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'USE_HEADERMAP' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++20',
    'SWIFT_COMPILATION_MODE' => 'wholemodule',
    'HEADER_SEARCH_PATHS' => '"${PODS_TARGET_SRCROOT}/rex-jsi" "${PODS_TARGET_SRCROOT}/RexExpoJSI/include"',
    'OTHER_SWIFT_FLAGS' => '$(inherited) -Xfrontend -internalize-at-link -load-plugin-executable "${PODS_TARGET_SRCROOT}/bin/RexMacros#RexMacros" -Xcc -fmodule-map-file="${PODS_TARGET_SRCROOT}/RexCoreC/module.modulemap" -Xcc -fmodule-map-file="${PODS_TARGET_SRCROOT}/RexExpoJSI/include/module.modulemap"',
  }
  # The modules that import RexCore see its C types (RexCoreC) and expand its macros too.
  s.user_target_xcconfig = {
    'OTHER_SWIFT_FLAGS' => '$(inherited) -Xcc -fmodule-map-file="${PODS_ROOT}/../../modules/rex-spike-modules/ios/RexCoreC/module.modulemap"',
  }
end
