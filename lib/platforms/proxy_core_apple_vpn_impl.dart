import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/services.dart';
import 'package:proxy_core/gen/bindings/ProxyCoreService.pb.dart';
import 'package:proxy_core/models/proxy_core_config.dart';
import 'package:proxy_core/models/proxy_core_exception.dart';
import 'package:proxy_core/platforms/proxy_core_interface.dart';

/// NetworkExtension-backed implementation shared by iOS and macOS.
///
/// The proxy core itself runs in the Packet Tunnel extension. The containing
/// Flutter application only manages the tunnel through method/event channels.
class ProxyCoreAppleVpnImpl implements ProxyCoreInterface {
  static const MethodChannel _channel = MethodChannel('proxy_core/vpn');
  static const EventChannel _eventChannel = EventChannel(
    'proxy_core/vpn_events',
  );

  String? _appName;
  String? _appTunnelBundle;
  Future<void> Function(bool isRunning)? _onCoreStateChanged;
  StreamSubscription<dynamic>? _vpnStatusSubscription;
  bool _isInitialized = false;

  void setAppleTunnelInfo(String name, String bundle) {
    final String normalizedName = name.trim();
    final String normalizedBundle = bundle.trim();
    if (normalizedName.isEmpty || normalizedBundle.isEmpty) {
      throw ProxyCoreException(
        'The Apple tunnel app name and bundle identifier must not be empty.',
      );
    }
    _appName = normalizedName;
    _appTunnelBundle = normalizedBundle;
  }

  /// Backwards-compatible alias retained for existing iOS integrations.
  @Deprecated('Use setAppleTunnelInfo instead.')
  void setIosTunnelInfo(String name, String bundle) {
    setAppleTunnelInfo(name, bundle);
  }

  Map<String, Object> get _tunnelInfo {
    final String? name = _appName;
    final String? bundle = _appTunnelBundle;
    if (name == null || bundle == null) {
      throw ProxyCoreException(
        'Call setAppleTunnelInfo() before initializing ProxyCore.',
      );
    }
    return <String, Object>{'appName': name, 'appTunnelBundle': bundle};
  }

  Future<T?> _invokeMethod<T>(
    String method, [
    Object? arguments,
    String? operation,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error, stackTrace) {
      throw ProxyCoreException(
        'Failed to ${operation ?? method}: ${error.message ?? error.code}',
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      throw ProxyCoreException(error, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> initialize({
    Future<void> Function(bool isRunning)? onCoreStateChanged,
  }) async {
    _onCoreStateChanged = onCoreStateChanged ?? _onCoreStateChanged;
    await _invokeMethod<bool>(
      'setTunnelInfo',
      _tunnelInfo,
      'configure Apple tunnel',
    );

    if (_vpnStatusSubscription == null && _onCoreStateChanged != null) {
      _vpnStatusSubscription = _eventChannel.receiveBroadcastStream().listen((
        dynamic status,
      ) {
        if (status is bool) {
          unawaited(_onCoreStateChanged?.call(status));
        }
      });
    }

    // Always validate that the native tunnel manager is reachable, even when
    // the caller did not register a state callback. A null-aware invocation
    // would otherwise skip evaluating getTunnelStatus() altogether.
    final bool isRunning = await getTunnelStatus();
    _isInitialized = true;
    await _onCoreStateChanged?.call(isRunning);
  }

  Future<void> _prepareVPN() async {
    ensureInitialized();
    await _invokeMethod<bool>('prepare', _tunnelInfo, 'prepare VPN');
  }

  @override
  Future<bool> get isRunning async {
    ensureInitialized();
    return await _invokeMethod<bool>(
          'isCoreRunning',
          _tunnelInfo,
          'check core status',
        ) ??
        false;
  }

  @override
  Future<String> get version async {
    ensureInitialized();
    return await _invokeMethod<String>(
          'getVersion',
          _tunnelInfo,
          'get version',
        ) ??
        'unknown';
  }

  @override
  Future<void> start(ProxyCoreConfig config) async {
    ensureInitialized();
    if (!config.vpnMode) {
      throw ProxyCoreException(
        'Proxy mode is not supported by the Apple Packet Tunnel backend.',
      );
    }
    if (await getTunnelStatus()) {
      await simpleStart(config);
      return;
    }

    await _prepareVPN();
    await _invokeMethod<bool>(
        'startVPN',
        <String, Object>{
          ..._tunnelInfo,
          'coreName': config.core.name,
          'config': config.config,
          'cacheDir': config.dir,
          'port': config.proxyPort,
        },
        'start VPN tunnel');
  }

  @override
  Future<void> simpleStart(ProxyCoreConfig config) async {
    ensureInitialized();
    if (!config.vpnMode) {
      throw ProxyCoreException(
        'Proxy mode is not supported by the Apple Packet Tunnel backend.',
      );
    }

    // A stopped tunnel must receive the complete configuration in its launch
    // options. Sending a provider message immediately after start races the
    // extension process and intermittently loses the configuration.
    if (!await getTunnelStatus()) {
      await start(config);
      return;
    }

    await _invokeMethod<bool>('simpleStop', _tunnelInfo, 'stop current core');
    final String? response = await _invokeMethod<String>(
        'simpleStart',
        <String, Object>{
          ..._tunnelInfo,
          'coreName': config.core.name,
          'config': config.config,
          'cacheDir': config.dir,
          'port': config.proxyPort,
        },
        'restart core');
    if (response != 'true') {
      throw ProxyCoreException(response ?? 'The Packet Tunnel did not reply.');
    }
  }

  @override
  Future<void> stop() async {
    ensureInitialized();
    await _invokeMethod<bool>('stopVPN', _tunnelInfo, 'stop VPN');
  }

  @override
  Future<List<PingResult>> measurePing(List<String> urls) async {
    ensureInitialized();
    final String? pingString = await _invokeMethod<String>(
      'measurePing',
      <String, Object>{..._tunnelInfo, 'urls': urls.join(',')},
      'measure ping',
    );

    try {
      final List<String> parts = pingString?.split(',') ?? <String>[];
      return <PingResult>[
        for (int index = 0;
            index < parts.length && index < urls.length;
            index++)
          PingResult(
            url: urls[index],
            delay: parts[index].isEmpty ? null : Int64.parseInt(parts[index]),
          ),
      ];
    } on FormatException catch (error, stackTrace) {
      throw ProxyCoreException(error, stackTrace: stackTrace);
    }
  }

  @override
  Future<LogResponse> fetchLogs() async {
    ensureInitialized();
    final String? logs = await _invokeMethod<String>(
      'fetchLogs',
      _tunnelInfo,
      'fetch logs',
    );
    return LogResponse(logs: logs ?? '');
  }

  @override
  Future<Empty> clearLogs() async {
    ensureInitialized();
    await _invokeMethod<Object>('clearLogs', _tunnelInfo, 'clear logs');
    return Empty();
  }

  Future<bool> getTunnelStatus() async {
    final String? status = await _invokeMethod<String>(
      'getTunnelStatus',
      _tunnelInfo,
      'get tunnel status',
    );
    return status == 'connected';
  }

  @override
  Future<String> getMemoryUsage() async {
    ensureInitialized();
    return await _invokeMethod<String>(
          'getMemoryUsage',
          _tunnelInfo,
          'get memory usage',
        ) ??
        '0';
  }

  @override
  Future<String> getCpuUsage() async {
    ensureInitialized();
    return await _invokeMethod<String>(
          'getCpuUsage',
          _tunnelInfo,
          'get CPU usage',
        ) ??
        '0';
  }

  @override
  Future<TrafficStatsResponse> getTrafficStats() async {
    // The containing app reads interface counters from the shared App Group.
    return TrafficStatsResponse(
      uplinkTotal: Int64.ZERO,
      downlinkTotal: Int64.ZERO,
    );
  }

  @override
  void ensureInitialized() {
    if (!_isInitialized) {
      throw ProxyCoreException(
        'ProxyCore is not initialized. Call initialize() first.',
      );
    }
  }

  Future<void> dispose() async {
    await _vpnStatusSubscription?.cancel();
    _vpnStatusSubscription = null;
    _isInitialized = false;
  }
}
