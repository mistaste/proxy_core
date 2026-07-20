import AppKit
import FlutterMacOS
import Foundation
import NetworkExtension
import os.log

final class ProxyCorePluginMacOSImpl: NSObject, FlutterStreamHandler,
  VpnStatusDelegate
{
  private let vpnService = VpnService.shared
  private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "ProxyCore",
    category: "ProxyCorePlugin"
  )
  private var eventSink: FlutterEventSink?

  override init() {
    super.init()
    vpnService.statusDelegate = self
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appDidBecomeActive),
      name: NSApplication.didBecomeActiveNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  func handleMethodCall(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "setTunnelInfo":
      guard let identity = tunnelIdentity(from: call, result: result) else {
        return
      }
      vpnService.setTunnelIdentity(
        appName: identity.name,
        appTunnelBundle: identity.bundle
      )
      result(true)

    case "prepare":
      guard let identity = tunnelIdentity(from: call, result: result) else {
        return
      }
      vpnService.prepareVPN(
        appName: identity.name,
        appTunnelBundle: identity.bundle
      ) { preparationResult in
        self.complete(
          preparationResult,
          flutterResult: result,
          errorCode: "PREPARE_FAILED"
        )
      }

    case "startVPN", "simpleStartVpn":
      handleStartVPN(call, result: result)

    case "stopVPN":
      vpnService.stopVPN { stopResult in
        self.complete(
          stopResult,
          flutterResult: result,
          errorCode: "STOP_FAILED"
        )
      }

    case "simpleStart":
      handleSimpleStart(call, result: result)

    case "simpleStop":
      vpnService.sendTunnelMessage(["command": "SIMPLE_STOP_CORE"]) {
        response in
        self.reply(result, response?.lowercased() == "true")
      }

    case "isCoreRunning":
      vpnService.sendTunnelMessage(["command": "IS_CORE_RUNNING"]) {
        response in
        self.reply(result, response?.lowercased() == "true")
      }

    case "measurePing":
      guard let arguments = call.arguments as? [String: Any],
            let urls = arguments["urls"] as? String
      else {
        invalidArguments("Missing urls for measurePing", result: result)
        return
      }
      vpnService.sendTunnelMessage([
        "command": "measurePing",
        "urls": urls,
      ]) { response in
        self.reply(result, response)
      }

    case "fetchLogs":
      sendValueCommand("FETCH_LOGS", errorCode: "FETCH_LOGS_FAILED", result)

    case "clearLogs":
      vpnService.sendTunnelMessage(["command": "CLEAR_LOGS"]) { response in
        self.reply(result, response)
      }

    case "getVersion":
      sendValueCommand("GET_VERSION", errorCode: "GET_VERSION_FAILED", result)

    case "getMemoryUsage":
      sendValueCommand(
        "GET_MEMORY_USAGE",
        errorCode: "GET_MEMORY_USAGE_FAILED",
        result
      )

    case "getCpuUsage":
      sendValueCommand(
        "GET_CPU_USAGE",
        errorCode: "GET_CPU_USAGE_FAILED",
        result
      )

    case "getTunnelStatus":
      getTunnelStatus(result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    refreshVpnStatus()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  func vpnStatusDidChange(_ status: NEVPNStatus) {
    guard status == .connected else {
      sendVpnStatus(false)
      return
    }
    vpnService.sendTunnelMessage(["command": "IS_CORE_RUNNING"]) {
      [weak self] response in
      self?.sendVpnStatus(response?.lowercased() == "true")
    }
  }

  @objc private func appDidBecomeActive() {
    refreshVpnStatus()
  }

  private func refreshVpnStatus() {
    vpnService.loadManager { [weak self] success in
      guard let self else { return }
      guard success, let manager = self.vpnService.vpnManager else {
        self.sendVpnStatus(false)
        return
      }

      let isTunnelConnected = manager.connection.status == .connected
      guard isTunnelConnected else {
        self.sendVpnStatus(false)
        return
      }
      self.vpnService.sendTunnelMessage(["command": "IS_CORE_RUNNING"]) {
        response in
        self.sendVpnStatus(response?.lowercased() == "true")
      }
    }
  }

  private func sendVpnStatus(_ isConnected: Bool) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(isConnected)
    }
  }

  private func handleStartVPN(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard let identity = tunnelIdentity(from: call, result: result),
          let arguments = call.arguments as? [String: Any]
    else {
      return
    }

    let port = (arguments["port"] as? NSNumber)?.int32Value ?? 2080
    let startMode = call.method == "simpleStartVpn" ? "simple" : "normal"
    vpnService.startVPN(
      startMode: startMode,
      coreName: arguments["coreName"] as? String,
      config: arguments["config"] as? String,
      cacheDir: arguments["cacheDir"] as? String,
      port: port,
      appName: identity.name,
      appTunnelBundle: identity.bundle
    ) { startResult in
      self.complete(
        startResult,
        flutterResult: result,
        errorCode: "START_FAILED"
      )
    }
  }

  private func handleSimpleStart(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard let arguments = call.arguments as? [String: Any],
          let coreName = arguments["coreName"] as? String,
          let config = arguments["config"] as? String,
          let cacheDir = arguments["cacheDir"] as? String
    else {
      invalidArguments("Missing core configuration for simpleStart", result: result)
      return
    }
    let port = (arguments["port"] as? NSNumber)?.int32Value ?? 2080
    vpnService.sendTunnelMessage([
      "command": "SIMPLE_START_CORE",
      "coreName": coreName,
      "config": config,
      "cacheDir": cacheDir,
      "port": String(port),
    ]) { response in
      self.reply(result, response)
    }
  }

  private func sendValueCommand(
    _ command: String,
    errorCode: String,
    _ result: @escaping FlutterResult
  ) {
    vpnService.sendTunnelMessage(["command": command]) { response in
      guard let response else {
        self.reply(
          result,
          FlutterError(
            code: errorCode,
            message: "The Packet Tunnel did not reply to \(command).",
            details: nil
          )
        )
        return
      }
      self.reply(result, response)
    }
  }

  private func getTunnelStatus(_ result: @escaping FlutterResult) {
    if let manager = vpnService.vpnManager {
      replyTunnelStatus(manager, result: result)
      return
    }
    vpnService.loadManager { success in
      guard success, let manager = self.vpnService.vpnManager else {
        self.reply(result, "disconnected")
        return
      }
      self.replyTunnelStatus(manager, result: result)
    }
  }

  private func replyTunnelStatus(
    _ manager: NETunnelProviderManager,
    result: @escaping FlutterResult
  ) {
    let status = manager.connection.status
    guard status == .connected else {
      reply(result, statusString(status))
      return
    }

    // NetworkExtension can remain connected briefly while the embedded core
    // is stopped or still booting. Only expose "connected" once the provider
    // confirms that the core is ready to carry traffic.
    vpnService.sendTunnelMessage(["command": "IS_CORE_RUNNING"]) {
      response in
      self.reply(
        result,
        response?.lowercased() == "true" ? "connected" : "disconnected"
      )
    }
  }

  private func statusString(_ status: NEVPNStatus) -> String {
    switch status {
    case .connected:
      return "connected"
    case .connecting, .reasserting:
      return "connecting"
    case .disconnecting:
      return "disconnecting"
    case .disconnected, .invalid:
      return "disconnected"
    @unknown default:
      return "disconnected"
    }
  }

  private func tunnelIdentity(
    from call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) -> (name: String, bundle: String)? {
    guard let arguments = call.arguments as? [String: Any],
          let name = arguments["appName"] as? String,
          !name.isEmpty,
          let bundle = arguments["appTunnelBundle"] as? String,
          !bundle.isEmpty
    else {
      invalidArguments(
        "Missing appName or appTunnelBundle for \(call.method)",
        result: result
      )
      return nil
    }
    return (name, bundle)
  }

  private func invalidArguments(
    _ message: String,
    result: @escaping FlutterResult
  ) {
    result(FlutterError(code: "INVALID_ARGUMENTS", message: message, details: nil))
  }

  private func complete(
    _ operationResult: Result<Void, Error>,
    flutterResult: @escaping FlutterResult,
    errorCode: String
  ) {
    switch operationResult {
    case .success:
      reply(flutterResult, true)
    case .failure(let error):
      logger.error("\(errorCode, privacy: .public): \(error.localizedDescription, privacy: .public)")
      reply(
        flutterResult,
        FlutterError(
          code: errorCode,
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }

  private func reply(_ result: @escaping FlutterResult, _ value: Any?) {
    DispatchQueue.main.async {
      result(value)
    }
  }
}
