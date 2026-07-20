import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxy_core/method_channel/vpn_mode_channel.dart';
import 'package:proxy_core/models/proxy_core_config.dart';

class _TestVpnModeChannel with VpnModeChannelMixin {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('proxy_core/vpn');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('passes Xray JSON to Android VPN setup', () async {
    const String configJson = '{"dns":{"servers":["8.8.8.8","8.8.4.4"]}}';
    MethodCall? startCall;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'prepare':
          return true;
        case 'startVPN':
          startCall = call;
          return 42;
        case 'isVPNRunning':
          return true;
        default:
          fail('Unexpected native call: ${call.method}');
      }
    });

    final ProxyCoreConfig config = ProxyCoreConfig.inVpnMode(
      dir: '/tmp',
      config: configJson,
      blockedApps: const <String>['example.blocked'],
    );

    await _TestVpnModeChannel().prepareConfigForVpnIfNeeded(config);

    expect(startCall?.arguments, <String, dynamic>{
      'blockedApps': <String>['example.blocked'],
      'xrayConfig': configJson,
    });
    expect(config.toGrpcModel().tunFD, 42);
  });

  test('does not pass a config file path as JSON', () async {
    MethodCall? startCall;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'prepare':
          return true;
        case 'startVPN':
          startCall = call;
          return 43;
        case 'isVPNRunning':
          return true;
        default:
          fail('Unexpected native call: ${call.method}');
      }
    });

    final ProxyCoreConfig config = ProxyCoreConfig.inVpnMode(
      dir: '/tmp',
      config: '/tmp/xray.json',
      isString: false,
    );

    await _TestVpnModeChannel().prepareConfigForVpnIfNeeded(config);

    expect(startCall?.arguments, isEmpty);
  });

  test('passes selected DNS servers to the Windows VPN setup', () async {
    MethodCall? startCall;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'startVPNWindows':
          startCall = call;
          return null;
        case 'isVPNRunning':
          return true;
        default:
          fail('Unexpected native call: ${call.method}');
      }
    });

    await _TestVpnModeChannel().startVPNWindows(
      adapterName: 'Guardex',
      proxyAddress: '127.0.0.1:2080',
      serverIP: '203.0.113.10',
      dnsServers: const <String>['9.9.9.9', '149.112.112.112'],
      mtu: 1280,
    );

    expect(startCall?.arguments, <String, dynamic>{
      'adapterName': 'Guardex',
      'proxyAddress': '127.0.0.1:2080',
      'serverIP': '203.0.113.10',
      'dnsServers': <String>['9.9.9.9', '149.112.112.112'],
      'mtu': 1280,
    });
  });
}
