# RexcCore, the runtime that Rust calls (copied in by expo-app.mjs from rexc-apple/Sources/RexcCore and
# RexcCoreC). With ExpoModulesCore present it compiles its Expo half (RexcExpo.swift).
Pod::Spec.new do |s|
  s.name           = 'RexcCore'
  s.version        = '0.0.1'
  s.summary        = 'Rexc runtime for Apple platforms'
  s.license        = 'MIT'
  s.author         = 'Rexc'
  s.homepage       = 'https://example.invalid/rexc'
  s.platforms      = { :ios => '18.0' }
  s.swift_version  = '6.0'
  s.source         = { git: 'https://example.invalid/rexc.git' }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'
  s.dependency 'React-jsi'

  # rexc_buffers.c is RexcCoreC's buffer block, which Swift and the Rust library both call; rexc-jsi and RexcExpoJSI back Rust-implemented JS modules.
  s.source_files = 'RexcCore/*.swift', 'RexcCoreC/rexc_buffers.c', 'rexc-jsi/*.cpp', 'RexcExpoJSI/*.cpp'
  s.preserve_paths = 'RexcCoreC/**', 'rexc-jsi/**', 'RexcExpoJSI/**', 'bin/**'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'USE_HEADERMAP' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++20',
    'SWIFT_COMPILATION_MODE' => 'wholemodule',
    'HEADER_SEARCH_PATHS' => '"${PODS_TARGET_SRCROOT}/rexc-jsi" "${PODS_TARGET_SRCROOT}/RexcExpoJSI/include"',
    'OTHER_SWIFT_FLAGS' => '$(inherited) -DREXC_EXPO_JSI -Xfrontend -internalize-at-link -load-plugin-executable "${PODS_TARGET_SRCROOT}/bin/RexcMacros#RexcMacros" -Xcc -fmodule-map-file="${PODS_TARGET_SRCROOT}/RexcCoreC/module.modulemap"',
  }
  # The modules that import RexcCore see its C types (RexcCoreC) and expand its macros too.
  s.user_target_xcconfig = {
    'OTHER_SWIFT_FLAGS' => '$(inherited) -Xcc -fmodule-map-file="${PODS_ROOT}/../../modules/rexc-spike-modules/ios/RexcCoreC/module.modulemap"',
  }
end
