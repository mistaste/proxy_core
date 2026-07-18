
Pod::Spec.new do |s|
  s.name             = 'proxy_core'
  s.version          = '7.2.0'
  s.summary          = 'Guardex cross-platform proxy core bridge.'
  s.description      = 'Runs the Guardex Xray core inside an iOS Packet Tunnel.'
  s.homepage         = 'https://github.com/mistaste/proxy_core'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Osyris Corp' => 'support@guardex-vpn.com' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '15.6'

  s.source_files = 'Classes/**/*'

  s.dependency 'Flutter'
  s.ios.deployment_target = '15.6'

  s.libraries = "resolv"

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
  }

  s.swift_version = '5.0'
end
