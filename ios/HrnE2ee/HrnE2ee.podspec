# The xcframework is built by native/hrn_e2ee_ffi/build-ios.sh before `pod install`.
Pod::Spec.new do |s|
  s.name             = 'HrnE2ee'
  s.version          = '0.1.0'
  s.summary          = 'pq-e2ee-v1 client core (Rust, C ABI in native/hrn_e2ee_ffi)'
  s.homepage         = 'https://github.com/hrn-rs/hrn-mobile'
  s.license          = { :type => 'MIT' }
  s.author           = 'hrn'
  s.source           = { :path => '.' }
  s.platform         = :ios, '15.0'
  s.vendored_frameworks = 'HrnE2ee.xcframework'

  # Dart looks the hc_* symbols up at runtime (DynamicLibrary.process), so nothing references
  # them at link time: force_load keeps them, and global symbols must survive stripping.
  s.user_target_xcconfig = {
    'HRN_E2EE_SLICE[sdk=iphoneos*]' => 'ios-arm64',
    'HRN_E2EE_SLICE[sdk=iphonesimulator*]' => 'ios-arm64_x86_64-simulator',
    'OTHER_LDFLAGS' => '$(inherited) -force_load "${PODS_ROOT}/../HrnE2ee/HrnE2ee.xcframework/$(HRN_E2EE_SLICE)/libhrn_e2ee.a"',
    'STRIP_STYLE' => 'non-global',
  }
end
