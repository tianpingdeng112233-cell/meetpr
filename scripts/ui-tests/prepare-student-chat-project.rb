# Generate the standalone XCTest runner without changing the shipping app project.
require 'xcodeproj'

project = Xcodeproj::Project.new(ARGV.fetch(0))
target = project.new_target(:ui_test_bundle, 'StudentChatUI', :ios, '17.0')
source = File.join(__dir__, 'StudentChatFirstMessageTests.swift')
target.add_file_references([project.main_group.new_file(source, :absolute)])
target.frameworks_build_phase.files.to_a.each(&:remove_from_project)
target.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.meetpr.tests.studentChatViewport',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'SWIFT_VERSION' => '5.0',
    'TARGETED_DEVICE_FAMILY' => '1'
  )
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.add_test_target(target)
scheme.save_as(project.path, target.name)
