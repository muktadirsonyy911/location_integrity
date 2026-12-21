#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint location_integrity.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'location_integrity'
  s.version          = '0.1.0'
  s.summary          = 'Location integrity and device checks for Flutter.'
  s.description      = <<-DESC
Detects jailbreak, simulator, debugger and hooking frameworks for location_integrity.
                       DESC
  s.homepage         = 'https://github.com/muktadirsonyy911/location_integrity'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Muktadir' => 'https://github.com/muktadirsonyy911' }
  s.source           = { :path => '.' }
  s.source_files = 'location_integrity/Sources/location_integrity/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'location_integrity_privacy' => ['location_integrity/Sources/location_integrity/PrivacyInfo.xcprivacy']}
end
