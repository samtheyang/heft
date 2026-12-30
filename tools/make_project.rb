# Writes Heft.xcodeproj from the files on disk. Rerun after adding or removing a Swift file.
# Run: gem install xcodeproj && ruby tools/make_project.rb
require "xcodeproj"

# Numbers its entries. Random ids would make the project look changed after every run.
class NumberedProject < Xcodeproj::Project
  def generate_uuid
    @last_id = (@last_id || 0) + 1
    format("AF%022X", @last_id)
  end
end

root = File.expand_path("..", __dir__)
path = File.join(root, "Heft.xcodeproj")
FileUtils.rm_rf(path)
project = NumberedProject.new(path)
app = project.new_target(:application, "Heft", :ios, "16.0", nil, :swift)
tests = project.new_target(:unit_test_bundle, "HeftTests", :ios, "16.0", nil, :swift)
# new_target links Foundation by an SDK-versioned path. Swift links frameworks from its imports.
ui_tests = project.new_target(:ui_test_bundle, "HeftUITests", :ios, "16.0", nil, :swift)
[app, tests, ui_tests].each { |t| t.frameworks_build_phase.clear }
project.frameworks_group.remove_from_project

add = lambda do |dir, target|
  group = project.main_group.new_group(File.basename(dir), dir)
  Dir[File.join(root, dir, "*.swift")].sort.each { |f| target.add_file_references([group.new_file(File.basename(f))]) }
end
add.call("Heft/App", app)
add.call("Heft/Core", app)
add.call("Tests/HeftCoreTests", tests)
add.call("Tests/HeftUITests", ui_tests)
resources = project.main_group.new_group("Resources", "Heft/Resources")
app.add_resources(%w[Assets.xcassets PrivacyInfo.xcprivacy].map { |f| resources.new_file(f) })
project.main_group.new_file("Heft/Info.plist")

[tests, ui_tests].each { |t| t.add_dependency(app) }

project.build_configurations.each do |c|
  c.build_settings.merge!("SWIFT_VERSION" => "5.0", "IPHONEOS_DEPLOYMENT_TARGET" => "16.0")
end
app.build_configurations.each do |c|
  c.build_settings.merge!(
    "PRODUCT_NAME" => "Heft",
    "PRODUCT_BUNDLE_IDENTIFIER" => "app.heft.photos",
    "MARKETING_VERSION" => "1.0",
    "CURRENT_PROJECT_VERSION" => "1",
    "TARGETED_DEVICE_FAMILY" => "1,2",
    "CODE_SIGN_STYLE" => "Automatic",
    "ASSETCATALOG_COMPILER_APPICON_NAME" => "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME" => "AccentColor",
    "GENERATE_INFOPLIST_FILE" => "YES",
    "INFOPLIST_FILE" => "Heft/Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName" => "Heft",
    "INFOPLIST_KEY_LSApplicationCategoryType" => "public.app-category.photography",
    "INFOPLIST_KEY_UILaunchScreen_Generation" => "YES",
    "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents" => "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone" =>
      "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad" =>
      "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "INFOPLIST_KEY_NSPhotoLibraryUsageDescription" =>
      "Heft shows your photos and videos sorted by size, date and length. Nothing leaves your device.",
    "LD_RUNPATH_SEARCH_PATHS" => ["$(inherited)", "@executable_path/Frameworks"],
    "ENABLE_USER_SCRIPT_SANDBOXING" => "YES"
  )
end
tests.build_configurations.each do |c|
  c.build_settings.merge!(
    "PRODUCT_NAME" => "HeftTests",
    "PRODUCT_BUNDLE_IDENTIFIER" => "app.heft.photos.tests",
    "GENERATE_INFOPLIST_FILE" => "YES",
    "TEST_HOST" => "$(BUILT_PRODUCTS_DIR)/Heft.app/Heft",
    "BUNDLE_LOADER" => "$(TEST_HOST)",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "$(inherited) XCODE_TESTS"
  )
end
ui_tests.build_configurations.each do |c|
  c.build_settings.merge!(
    "PRODUCT_NAME" => "HeftUITests",
    "PRODUCT_BUNDLE_IDENTIFIER" => "app.heft.photos.uitests",
    "GENERATE_INFOPLIST_FILE" => "YES",
    "TEST_TARGET_NAME" => "Heft"
  )
end
project.save

scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(tests)
scheme.add_test_target(ui_tests)
scheme.set_launch_target(app)
scheme.save_as(path, "Heft", true)
puts "Wrote #{path}"
