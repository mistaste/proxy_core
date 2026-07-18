import 'package:flutter/services.dart';
import 'package:proxy_core/constants/vpn_mode_methods.dart';
import 'package:proxy_core/models/proxy_core_config.dart';

mixin class VpnModeChannelMixin {
  static const MethodChannel _methCh = MethodChannel('proxy_core/vpn');

  bool _isVpnRunning = false;

  bool get isVPNRunning => _isVpnRunning;

  Future<ProxyCoreConfig> prepareConfigForVpnIfNeeded(
      ProxyCoreConfig config) async {
    if (config.vpnMode) {
      await _prepareVpnProfile();
      final fd = await _startVPN(
        config.blockedApps,
        config.isString ? config.config : null,
      );
      config.parcelFileId = fd;
    }
    return config;
  }

  Future<int> _startVPN(
    List<String>? blockedApps,
    String? xrayConfig,
  ) async {
    final int fd = await _methCh.invokeMethod(
      VpnModeMethods.startVPN.name,
      <String, dynamic>{
        if (blockedApps != null && blockedApps.isNotEmpty)
          'blockedApps': blockedApps,
        if (xrayConfig != null) 'xrayConfig': xrayConfig,
      },
    );
    await setVpnStatus();
    return fd;
  }

  Future stopVPN() async {
    await _methCh.invokeMethod(VpnModeMethods.stopVPN.name);
    await setVpnStatus();
  }

  Future<bool> setVpnStatus() async {
    final result = await _methCh.invokeMethod(VpnModeMethods.isVPNRunning.name);

    _isVpnRunning = result == true || result == 1;
    return _isVpnRunning;
  }

  Future<void> _prepareVpnProfile() async =>
      await _methCh.invokeMethod(VpnModeMethods.prepare.name);

  Future<void> stopAnyRunningVPN() async {
    await _prepareVpnProfile();
    await stopVPN();
  }

  Future<Map<String, bool>> windowsServiceStatus() async {
    final dynamic raw = await _methCh.invokeMethod('serviceStatus');
    if (raw is Map) {
      return <String, bool>{
        'installed': raw['installed'] == true,
        'running': raw['running'] == true,
      };
    }
    return <String, bool>{'installed': false, 'running': false};
  }

  Future<void> ensureWindowsService() async {
    await _methCh.invokeMethod('ensureService');
  }

  Future<void> uninstallWindowsService() async {
    await _methCh.invokeMethod('uninstallService');
  }

  Future<void> startVPNWindows({
    required String adapterName,
    required String proxyAddress,
    required String serverIP,
    List<String> dnsServers = const <String>[],
    int mtu = 1500,
  }) async {
    await _methCh.invokeMethod(
      'startVPNWindows',
      <String, dynamic>{
        'adapterName': adapterName,
        'proxyAddress': proxyAddress,
        'serverIP': serverIP,
        'dnsServers': dnsServers,
        'mtu': mtu,
      },
    );
    await setVpnStatus();
  }
}
