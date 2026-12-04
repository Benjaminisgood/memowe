Pod::Spec.new do |s|
  s.name = 'memowe_notifications'
  s.version = '0.1.0'
  s.summary = 'Memowe device notification registration'
  s.homepage = 'https://developer.apple.com/documentation/usernotifications'
  s.author = 'Memowe'
  s.license = { :type => 'Proprietary' }
  s.source = { :path => '.' }
  s.source_files = 'memowe_notifications/Sources/memowe_notifications/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.swift_version = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
