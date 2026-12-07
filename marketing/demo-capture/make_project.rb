# Generates a standalone UI-test project that drives the installed Roam app by bundle ID.
require 'xcodeproj'

dir = File.expand_path(__dir__)
path = File.join(dir, 'RoamDemo.xcodeproj')
proj = Xcodeproj::Project.new(path)
target = proj.new_target(:ui_test_bundle, 'RoamDemoUITests', :ios, '17.0')
group = proj.main_group.new_group('RoamDemoUITests', 'RoamDemoUITests')
target.add_file_references([group.new_file('DemoTour.swift')])
target.build_configurations.each do |c|
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.roamstudy.DemoUITests'
  s['PRODUCT_NAME'] = 'RoamDemoUITests'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  s['CODE_SIGN_STYLE'] = 'Manual'
  s['CODE_SIGN_IDENTITY'] = ''
  s['CODE_SIGNING_REQUIRED'] = 'NO'
  s['TARGETED_DEVICE_FAMILY'] = '1'
end
proj.save

scheme = Xcodeproj::XCScheme.new
scheme.add_test_target(target)
scheme.save_as(path, 'RoamDemoUITests', true)
puts "wrote #{path}"
