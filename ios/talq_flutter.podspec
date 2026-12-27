Pod::Spec.new do |s|
  s.name             = 'talq_flutter'
  s.version          = '2.0.0'
  s.summary          = 'Talq customer support chat.'
  s.homepage         = 'https://usetalq.app'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'Talq'
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
