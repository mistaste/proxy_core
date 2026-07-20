import FlutterMacOS
import Foundation

public final class ProxyCorePlugin: NSObject, FlutterPlugin {
  private let implementation = ProxyCorePluginMacOSImpl()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = ProxyCorePlugin()
    let methodChannel = FlutterMethodChannel(
      name: "proxy_core/vpn",
      binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(instance, channel: methodChannel)

    let eventChannel = FlutterEventChannel(
      name: "proxy_core/vpn_events",
      binaryMessenger: registrar.messenger
    )
    eventChannel.setStreamHandler(instance.implementation)
  }

  public func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    implementation.handleMethodCall(call, result: result)
  }
}
