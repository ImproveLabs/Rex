require 'fileutils'
require 'json'
require 'pathname'
require 'shellwords'

module Rex
  module Autolinking
    class << self
      attr_accessor :current_resolution
    end

    def self.find_node
      return ENV['REX_NODE'] if ENV['REX_NODE'] && !ENV['REX_NODE'].empty?
      ['/opt/homebrew/bin/node', '/usr/local/bin/node', '/usr/bin/node'].each do |candidate|
        return candidate if File.executable?(candidate)
      end
      'node'
    end

    def self.find_cli
      pkg_root = File.expand_path('..', __dir__)
      pkg_json = JSON.parse(File.read(File.join(pkg_root, 'package.json')))
      bin_rel = (pkg_json['bin'] && pkg_json['bin']['rex']) || 'bin/rex.js'
      File.join(pkg_root, bin_rel)
    end

    def self.resolve(project_root)
      node = find_node
      cli = find_cli
      output = IO.popen([node, cli, 'autolinking', 'resolve', '--platform', 'apple', '--project', project_root, '--json'], &:read)
      raise "rex autolinking resolve failed (exit #{$?.exitstatus})" unless $?.success?
      JSON.parse(output)
    end

    def self.find_project_root(podfile_root)
      dir = File.expand_path(podfile_root)
      loop do
        return dir if File.exist?(File.join(dir, 'package.json'))
        parent = File.dirname(dir)
        raise "Rex autolinking: no package.json above #{podfile_root}" if parent == dir
        dir = parent
      end
    end

    def self.pods_relative(target_path)
      pods_dir = File.join(Pod::Config.instance.project_root, 'Pods')
      rel = Pathname.new(File.realpath(target_path)).relative_path_from(Pathname.new(File.expand_path(pods_dir))).to_s
      "${PODS_ROOT}/#{rel}"
    rescue StandardError
      target_path
    end

    def self.detect_expo(target_definition, project_root)
      return true if target_definition.dependencies.any? { |d| d.name == 'ExpoModulesCore' || d.name.start_with?('ExpoModulesCore/') }
      File.exist?(File.join(project_root, 'node_modules', 'expo-modules-core', 'package.json'))
    end

    def self.write_link_pod(resolution, node_exec)
      project_root = resolution['projectRoot']
      link = resolution['link']
      link_dir = File.join(project_root, '.rex', 'apple')
      FileUtils.mkdir_p(link_dir)

      header = <<~OBJC
        #import <Foundation/Foundation.h>
        @interface RexLinkBoot : NSObject
        + (BOOL)start;
        @end
      OBJC
      boot_m = <<~OBJC
        #import "RexLinkBoot.h"
        #include <stdbool.h>
        extern bool rex_link_start(void);

        @implementation RexLinkBoot
        + (void)load {
          if (#{link['autoStart'] ? 'YES' : 'NO'} && ![self start]) {
            [NSException raise:@"RexLink" format:@"Rust module registration failed"];
          }
        }
        + (BOOL)start {
          return rex_link_start() ? YES : NO;
        }
        @end
      OBJC
      { 'RexLinkBoot.h' => header, 'RexLinkBoot.m' => boot_m }.each do |file, contents|
        path = File.join(link_dir, file)
        File.write(path, contents) unless File.exist?(path) && File.read(path) == contents
      end

      lib_dir_expr = "#{pods_relative(link_dir)}/lib/${PLATFORM_NAME}-${CONFIGURATION}"
      modulemap = resolution['rex']['apple']['modulemap']
      other_swift_flags = "$(inherited)#{modulemap && File.exist?(modulemap) ? " -Xcc -fmodule-map-file=\"#{pods_relative(modulemap)}\"" : ''}"
      cli = resolution['rex']['cli']
      library = link['shippedLibrary'] || link['library']
      command = Shellwords.join([node_exec, cli, 'rust', 'build', '--platform', 'apple', '--project', project_root])
      script = <<~SH
        export PATH="$PATH:${CARGO_HOME:-$HOME/.cargo}/bin"
        #{command} --out "${PODS_TARGET_SRCROOT}/lib/${PLATFORM_NAME}-${CONFIGURATION}"
      SH

      podspec = <<~RUBY
        Pod::Spec.new do |s|
          s.name             = 'RexLink'
          s.version          = '0.1.0'
          s.summary          = 'Linked Rust library for Rex modules'
          s.license          = 'MIT'
          s.author           = 'Rex'
          s.homepage         = 'https://github.com/ImproveLabs/Rex'
          s.platforms        = { :ios => '18.0', :osx => '15.0' }
          s.source           = { git: '' }
          s.source_files     = 'RexLinkBoot.{h,m}'
          s.static_framework = true
          s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }

          s.script_phase = {
            :name => 'Build Rex Rust library',
            :script => #{script.inspect},
            :execution_position => :before_compile,
            :always_out_of_date => '1',
          }
          s.user_target_xcconfig = {
            'LIBRARY_SEARCH_PATHS' => "$(inherited) \\"#{lib_dir_expr}\\"",
            'OTHER_LDFLAGS' => "$(inherited) -ObjC -l#{library}",
            'OTHER_SWIFT_FLAGS' => #{other_swift_flags.inspect},
          }
        end
      RUBY
      podspec_path = File.join(link_dir, 'RexLink.podspec')
      File.write(podspec_path, podspec) unless File.exist?(podspec_path) && File.read(podspec_path) == podspec

      link_dir
    end
  end
end

def use_rex_modules!(options = {})
  podfile_root = Pod::Config.instance.project_root
  project_root = options[:project_root] || Rex::Autolinking.find_project_root(podfile_root)
  resolution = Rex::Autolinking.resolve(project_root)
  use_expo = options.key?(:expo) ? options[:expo] : Rex::Autolinking.detect_expo(@current_target_definition, project_root)
  Rex::Autolinking.current_resolution = resolution.merge('expo' => use_expo)
  rex_core_subspec = use_expo ? 'RexCore/Expo' : 'RexCore/Core'

  unless @current_target_definition.dependencies.any? { |d| d.name == 'RexCore' || d.name.start_with?('RexCore/') }
    pod rex_core_subspec, :path => resolution['rex']['apple']['core']
  end

  resolution['modules'].each do |mod|
    apple = mod['apple']
    next unless apple
    pod_name = apple['pod']
    if @current_target_definition.dependencies.any? { |d| d.name == pod_name || d.name.start_with?("#{pod_name}/") }
      Pod::UI.message "— #{mod['name']} is already added to the target"
      next
    end
    pod pod_name, :path => File.dirname(apple['podspec'])
  end

  link_dir = Rex::Autolinking.write_link_pod(resolution, Rex::Autolinking.find_node)
  pod 'RexLink', :path => link_dir unless @current_target_definition.dependencies.any? { |d| d.name == 'RexLink' }
end

def rex_module_dependencies(s)
  resolution = Rex::Autolinking.current_resolution
  # A module pod links the RexCore variant the app links: with Expo, RexCore/Expo, whose macros take the Expo
  # arguments (`@RexModule(views:)`). Depending on RexCore/Core alone made CocoaPods build a second, Core-only
  # RexCore for module pods, where those overloads do not exist.
  s.dependency(resolution && resolution['expo'] ? 'RexCore/Expo' : 'RexCore/Core')
  return unless resolution
  s.dependency 'ExpoModulesCore' if resolution['expo']

  macros = resolution['rex']['apple']['macros']
  modulemap = resolution['rex']['apple']['modulemap']

  flags = ['$(inherited)', '-Xfrontend', '-internalize-at-link']
  if macros && File.exist?(macros)
    macros_expr = Rex::Autolinking.pods_relative(macros)
    flags << "-load-plugin-executable \"#{macros_expr}#RexMacros\""
  end
  if modulemap && File.exist?(modulemap)
    modulemap_expr = Rex::Autolinking.pods_relative(modulemap)
    flags << "-Xcc -fmodule-map-file=\"#{modulemap_expr}\""
  end

  xcconfig = (s.attributes_hash['pod_target_xcconfig'] || {}).dup
  existing_swift = xcconfig['OTHER_SWIFT_FLAGS']
  combined_swift = existing_swift ? "#{existing_swift} #{flags.reject { |f| f == '$(inherited)' }.join(' ')}" : flags.join(' ')
  xcconfig['DEFINES_MODULE'] ||= 'YES'
  xcconfig['SWIFT_COMPILATION_MODE'] ||= 'wholemodule'
  xcconfig['OTHER_SWIFT_FLAGS'] = combined_swift
  s.pod_target_xcconfig = xcconfig
end
