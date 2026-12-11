Pod::Spec.new do |s|
  s.name             = 'flutter_cyanbridge'
  s.version          = '1.0.0'
  s.summary          = 'Native platform bridge for Flutter CyanBridge applications.'
  s.description      = 'HeyCyan device control, media transfer, gated OTA/DFU and H264 preview with a typed Flutter API.'
  s.homepage         = 'https://github.com/devsoluxhq/flutter-cyanbridge'
  s.license          = { :type => 'MIT (CyanBridge sources); QCSDK under its vendor terms', :file => '../LICENSE' }
  s.author           = 'DevSolux'
  s.source           = { :git => 'https://github.com/devsoluxhq/flutter-cyanbridge.git', :tag => s.version.to_s }
  s.source_files     = 'flutter_cyanbridge/Sources/flutter_cyanbridge/**/*.swift'
  s.resource_bundles = { 'flutter_cyanbridge_privacy' => ['flutter_cyanbridge/Sources/flutter_cyanbridge/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.swift_version    = '5.9'
  # Link the supplied static framework only when Swift imports QCSDK on device.
  # There is no vendor simulator variant; simulator transport fails explicitly.
  s.preserve_paths = 'flutter_cyanbridge/Vendor/QCSDK.framework/**/*'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'FRAMEWORK_SEARCH_PATHS' => '$(inherited) "${PODS_TARGET_SRCROOT}/flutter_cyanbridge/Vendor"'
  }
  s.user_target_xcconfig = {
    'FRAMEWORK_SEARCH_PATHS' => '$(inherited) "${PODS_ROOT}/../.symlinks/plugins/flutter_cyanbridge/ios/flutter_cyanbridge/Vendor"'
  }
end
