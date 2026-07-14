import 'package:proxy_core/platforms/proxy_core_apple_vpn_impl.dart';

export 'package:proxy_core/platforms/proxy_core_apple_vpn_impl.dart'
    show ProxyCoreAppleVpnImpl;

/// Backwards-compatible name retained for existing proxy_core consumers.
@Deprecated('Use ProxyCoreAppleVpnImpl instead.')
typedef ProxyCoreIosVpnImpl = ProxyCoreAppleVpnImpl;
