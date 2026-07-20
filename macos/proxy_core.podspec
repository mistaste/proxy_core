Pod::Spec.new do |s|
  s.name             = 'proxy_core'
  s.version          = '7.2.2'
  s.summary          = 'NetworkExtension bridge for Proxy Core on macOS.'
  s.description      = <<-DESC
Controls a macOS Packet Tunnel extension from Flutter. The native Go core is
linked into the application extension separately and never runs in the host.
                       DESC
  s.homepage         = 'https://github.com/mistaste/proxy_core'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Osyris Corp' => 'support@guardex-vpn.com' }
  s.source           = { :path => '.' }

  s.source_files     = 'Classes/**/*'
  s.dependency 'FlutterMacOS'
  s.frameworks       = 'NetworkExtension'
  s.platform         = :osx, '12.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version    = '5.0'
end
