import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxy_core/models/proxy_core_config.dart';
import 'package:proxy_core/models/proxy_core_exception.dart';
import 'package:proxy_core/platforms/proxy_core_apple_vpn_impl.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('proxy_core/vpn');
  final List<MethodCall> calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return switch (call.method) {
        'setTunnelInfo' => true,
        'getTunnelStatus' => 'disconnected',
        'prepare' => true,
        'startVPN' => true,
        'simpleStop' => true,
        'simpleStart' => 'true',
        'stopVPN' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('requires tunnel identity before initialization', () async {
    final ProxyCoreAppleVpnImpl core = ProxyCoreAppleVpnImpl();

    await expectLater(core.initialize(), throwsA(isA<ProxyCoreException>()));
  });

  test('configures the native plugin before reading tunnel status', () async {
    final ProxyCoreAppleVpnImpl core = ProxyCoreAppleVpnImpl()
      ..setAppleTunnelInfo('Guardex', 'app.guardex.vpn.PacketTunnelProvider');

    await core.initialize();

    expect(
      calls.map((MethodCall call) => call.method),
      <String>['setTunnelInfo', 'getTunnelStatus'],
    );
    expect(calls.first.arguments, <String, Object>{
      'appName': 'Guardex',
      'appTunnelBundle': 'app.guardex.vpn.PacketTunnelProvider',
    });
  });

  test('retains the iOS tunnel identity alias', () async {
    final ProxyCoreAppleVpnImpl core = ProxyCoreAppleVpnImpl()
      // ignore: deprecated_member_use_from_same_package
      ..setIosTunnelInfo('Guardex', 'app.guardex.vpn.PacketTunnelProvider');

    await core.initialize();

    expect(calls.first.method, 'setTunnelInfo');
    expect(calls.first.arguments, <String, Object>{
      'appName': 'Guardex',
      'appTunnelBundle': 'app.guardex.vpn.PacketTunnelProvider',
    });
  });

  test('passes the selected proxy port to a new Packet Tunnel', () async {
    final ProxyCoreAppleVpnImpl core = ProxyCoreAppleVpnImpl()
      ..setAppleTunnelInfo('Guardex', 'app.guardex.vpn.PacketTunnelProvider');
    await core.initialize();
    calls.clear();

    await core.start(
      ProxyCoreConfig.inVpnMode(
        dir: '/tmp/guardex',
        config: '{"inbounds":[]}',
        proxyPort: 32123,
      ),
    );

    expect(
      calls.map((MethodCall call) => call.method),
      <String>['getTunnelStatus', 'prepare', 'startVPN'],
    );
    final MethodCall start = calls.last;
    expect((start.arguments as Map<Object?, Object?>)['port'], 32123);
  });

  test('rejects an empty Apple tunnel identity', () {
    final ProxyCoreAppleVpnImpl core = ProxyCoreAppleVpnImpl();

    expect(
      () => core.setAppleTunnelInfo('Guardex', '  '),
      throwsA(isA<ProxyCoreException>()),
    );
  });
}
