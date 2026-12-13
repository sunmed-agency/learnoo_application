# Adds the "ScreenShare" Broadcast Upload Extension target to Runner.xcodeproj
# (full-device screen sharing for a teacher in a live session, LiveKit /
# flutter_webrtc). Run on the Codemagic Mac before `pod install`; it does
# nothing when the target is already there. Version numbers follow pubspec.yaml,
# because the App Store requires the extension's to match the app's.
#
#   ruby ios/scripts/add_screen_share_extension.rb
require 'xcodeproj'

root = File.expand_path('..', __dir__)
project_path = File.join(root, 'Runner.xcodeproj')
project = Xcodeproj::Project.open(project_path)
NAME = 'ScreenShare'
BUNDLE_ID = 'app.learnoo.ScreenShare'

pubspec = File.read(File.join(root, '..', 'pubspec.yaml'))
version = pubspec[/^version:\s*([0-9.]+)\+(\d+)/, 1] || '1.0.0'
build = pubspec[/^version:\s*[0-9.]+\+(\d+)/, 1] || '1'

runner = project.targets.find { |t| t.name == 'Runner' } or abort('Runner target not found')
target = project.targets.find { |t| t.name == NAME }

unless target
  target = project.new_target(:app_extension, NAME, :ios, '15.1', nil, :swift)
  group = project.main_group.find_subpath(NAME, true)
  group.set_source_tree('<group>')
  group.set_path(NAME)
  %w[Atomic DarwinNotificationCenter SampleHandler SampleUploader SocketConnection].each do |file|
    target.add_file_references([group.new_reference("#{file}.swift")])
  end
  group.new_reference('Info.plist')
  group.new_reference("#{NAME}.entitlements")
  replaykit = project.frameworks_group.new_file('System/Library/Frameworks/ReplayKit.framework', :sdk_root)
  target.frameworks_build_phase.add_file_reference(replaykit)

  # Runner embeds the extension and builds it first.
  runner.add_dependency(target)
  embed = runner.copy_files_build_phases.find { |p| p.name == 'Embed App Extensions' } ||
          runner.new_copy_files_build_phase('Embed App Extensions')
  embed.dst_subfolder_spec = '13' # PlugIns
  file = embed.add_file_reference(target.product_reference)
  file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
  # Flutter's "Thin Binary" / embed scripts must run after the extension is embedded.
  runner.build_phases.move(embed, runner.build_phases.index(runner.frameworks_build_phase) + 1)
end

target.build_configurations.each do |config|
  s = config.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = BUNDLE_ID
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['INFOPLIST_FILE'] = "#{NAME}/Info.plist"
  s['CODE_SIGN_ENTITLEMENTS'] = "#{NAME}/#{NAME}.entitlements"
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '15.1'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['SKIP_INSTALL'] = 'YES'
  s['MARKETING_VERSION'] = version
  s['CURRENT_PROJECT_VERSION'] = build
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
  s['DEVELOPMENT_TEAM'] = runner.build_configurations.first.build_settings['DEVELOPMENT_TEAM'] if runner.build_configurations.first.build_settings['DEVELOPMENT_TEAM']
end

project.save
puts "#{NAME} extension ready (#{BUNDLE_ID}, #{version} (#{build}))"
