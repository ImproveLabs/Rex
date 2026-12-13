Pod::Spec.new do |s|
  s.name             = 'RexCore'
  s.version          = '0.1.0'
  s.summary          = 'Rex runtime for Apple platforms'
  s.license          = 'MIT'
  s.author           = 'ImproveLabs'
  s.homepage         = 'https://github.com/ImproveLabs/Rex'
  s.platforms        = { :ios => '18.0', :osx => '15.0' }
  s.swift_version    = '6.0'
  s.source           = { git: 'https://github.com/ImproveLabs/Rex.git' }
  s.static_framework = true

  prefix = File.directory?(File.join(__dir__, 'Sources')) ? 'Sources/' : ''
  macros_rel = prefix.empty? ? 'bin/RexMacros' : '.build/release/RexMacros'
  macros_flag = File.exist?(File.join(__dir__, macros_rel)) ?
    " -load-plugin-executable \"${PODS_TARGET_SRCROOT}/#{macros_rel}#RexMacros\"" : ''

  s.default_subspec = 'Core'

  s.subspec 'Core' do |ss|
    # The descriptor registry is independent of JSI. Rust registers at load even in a native-only host.
    ss.source_files = "#{prefix}RexCore/*.swift", "#{prefix}RexCoreC/rex_buffers.c", "#{prefix}rex-jsi/Registry.cpp"
    ss.libraries = 'c++'
    ss.preserve_paths = "#{prefix}RexCoreC/**", 'bin/**', '.build/release/RexMacros'
    ss.pod_target_xcconfig = {
      'DEFINES_MODULE' => 'YES',
      'CLANG_CXX_LANGUAGE_STANDARD' => 'c++20',
      'SWIFT_COMPILATION_MODE' => 'wholemodule',
      'HEADER_SEARCH_PATHS' => "\"${PODS_TARGET_SRCROOT}/#{prefix}RexCoreC/include\"",
      'OTHER_SWIFT_FLAGS' => "$(inherited) -Xfrontend -internalize-at-link#{macros_flag} -Xcc -fmodule-map-file=\"${PODS_TARGET_SRCROOT}/#{prefix}RexCoreC/module.modulemap\"",
    }
  end

  s.subspec 'Expo' do |ss|
    ss.dependency 'RexCore/Core'
    ss.dependency 'ExpoModulesCore'
    ss.dependency 'React-jsi'
    ss.source_files = "#{prefix}rex-jsi/*.cpp", "#{prefix}RexExpoJSI/*.cpp"
    ss.preserve_paths = "#{prefix}rex-jsi/**", "#{prefix}RexExpoJSI/**"
    ss.pod_target_xcconfig = {
      'CLANG_CXX_LANGUAGE_STANDARD' => 'c++20',
      'HEADER_SEARCH_PATHS' => "\"${PODS_TARGET_SRCROOT}/#{prefix}rex-jsi\" \"${PODS_TARGET_SRCROOT}/#{prefix}RexExpoJSI/include\"",
      'OTHER_SWIFT_FLAGS' => '$(inherited) -DREX_EXPO_JSI',
    }
  end
end
