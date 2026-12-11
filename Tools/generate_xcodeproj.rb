require 'xcodeproj'
root = ARGV[0]
Dir.chdir(root)
path = 'TooManySelfies.xcodeproj'
FileUtils.rm_rf(path)
project = Xcodeproj::Project.new(path)
target = project.new_target(:application, 'TooManySelfies', :ios, '18.0')
main = project.main_group.new_group('TooManySelfies', 'TooManySelfies')
groups = {}
Dir.glob('TooManySelfies/**/*.swift').sort.each do |f|
  rel = f.sub('TooManySelfies/', '')
  dir = File.dirname(rel)
  g = dir == '.' ? main : (groups[dir] ||= main.new_group(dir, dir))
  ref = g.new_reference(File.basename(rel))
  target.add_file_references([ref])
end
assets = main.new_reference('Assets.xcassets')
target.add_resources([assets])
target.build_configurations.each do |c|
  s = c.build_settings
  s['PRODUCT_NAME'] = 'TooManySelfies'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.toomanyselfies.app.k7q3'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
  s['TARGETED_DEVICE_FAMILY'] = '1'
  s['SWIFT_VERSION'] = '5.0'
  s['SWIFT_STRICT_CONCURRENCY'] = 'minimal'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  # Not a secret (it's in every signed build). Change it to build under another account.
  s['DEVELOPMENT_TEAM'] = 'J4NK4HMU2T'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['INFOPLIST_KEY_CFBundleDisplayName'] = 'TooManySelfies'
  s['INFOPLIST_KEY_NSPhotoLibraryUsageDescription'] = 'Full access lets TooManySelfies compare all your photos, find your largest videos, and delete the ones you choose. Nothing leaves your iPhone.'
  s['INFOPLIST_KEY_ITSAppUsesNonExemptEncryption'] = 'NO'
  s['INFOPLIST_KEY_UILaunchScreen_Generation'] = 'YES'
  # Dark everywhere (launch screen, alerts and sheets included): photos are the content.
  s['INFOPLIST_KEY_UIUserInterfaceStyle'] = 'Dark'
  s['INFOPLIST_KEY_UIApplicationSceneManifest_Generation'] = 'YES'
  s['INFOPLIST_KEY_UISupportedInterfaceOrientations'] = 'UIInterfaceOrientationPortrait'
  s['MARKETING_VERSION'] = '1.0'
  s['CURRENT_PROJECT_VERSION'] = '1'
  s['ENABLE_PREVIEWS'] = 'YES'
  s['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
  s['ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME'] = 'AccentColor'
  # Merged into the generated Info.plist: the keys a build setting can't express (lists).
  s['INFOPLIST_FILE'] = 'TooManySelfies/Info.plist'
end
# UI tests: they drive the app in the simulator, system prompts included.
ui_tests = project.new_target(:ui_test_bundle, 'TooManySelfiesUITests', :ios, '18.0')
ui_group = project.main_group.new_group('TooManySelfiesUITests', 'TooManySelfiesUITests')
Dir.glob('TooManySelfiesUITests/**/*.swift').sort.each do |f|
  ui_tests.add_file_references([ui_group.new_reference(File.basename(f))])
end
ui_tests.add_dependency(target)
ui_tests.build_configurations.each do |c|
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.toomanyselfies.app.k7q3.uitests'
  s['TEST_TARGET_NAME'] = 'TooManySelfies'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
  s['TARGETED_DEVICE_FAMILY'] = '1'
  s['SWIFT_VERSION'] = '5.0'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['DEVELOPMENT_TEAM'] = 'J4NK4HMU2T'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s.delete('INFOPLIST_FILE')
end
scheme = Xcodeproj::XCScheme.new
scheme.configure_with_targets(target, ui_tests, launch_target: true)
scheme.save_as(path, 'TooManySelfies', true)
project.save
puts "ok"
