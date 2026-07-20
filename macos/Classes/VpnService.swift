import Combine
import Foundation
import NetworkExtension
import os.log

protocol VpnServiceProtocol: AnyObject {
  var vpnManager: NETunnelProviderManager? { get }
  var statusDelegate: VpnStatusDelegate? { get set }

  func setTunnelIdentity(appName: String, appTunnelBundle: String)
  func loadManager(completion: @escaping (Bool) -> Void)
  func prepareVPN(
    appName: String,
    appTunnelBundle: String,
    completion: @escaping (Result<Void, Error>) -> Void
  )
  func startVPN(
    startMode: String,
    coreName: String?,
    config: String?,
    cacheDir: String?,
    port: Int32,
    appName: String,
    appTunnelBundle: String,
    completion: @escaping (Result<Void, Error>) -> Void
  )
  func stopVPN(completion: @escaping (Result<Void, Error>) -> Void)
  func sendTunnelMessage(
    _ message: [String: String],
    completion: ((String?) -> Void)?
  )
}

protocol VpnStatusDelegate: AnyObject {
  func vpnStatusDidChange(_ status: NEVPNStatus)
}

enum VpnServiceError: Error, LocalizedError {
  case tunnelIdentityMissing
  case managerNotInitialized
  case invalidSession
  case messageEncodingFailed
  case restartTimedOut

  var errorDescription: String? {
    switch self {
    case .tunnelIdentityMissing:
      return "The Packet Tunnel bundle identifier has not been configured."
    case .managerNotInitialized:
      return "The VPN manager is not initialized."
    case .invalidSession:
      return "The VPN manager did not create a tunnel provider session."
    case .messageEncodingFailed:
      return "The Packet Tunnel message could not be encoded."
    case .restartTimedOut:
      return "The previous VPN session did not stop in time."
    }
  }
}

final class VpnService: VpnServiceProtocol {
  static let shared = VpnService()

  private(set) var vpnManager: NETunnelProviderManager?
  weak var statusDelegate: VpnStatusDelegate?

  private var appName: String?
  private var appTunnelBundle: String?
  private var vpnStatusCancellable: AnyCancellable?
  private var lastLoggedStatus: NEVPNStatus?
  private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "ProxyCore",
    category: "VpnService"
  )

  private init() {}

  func setTunnelIdentity(appName: String, appTunnelBundle: String) {
    self.appName = appName
    self.appTunnelBundle = appTunnelBundle
  }

  func loadManager(completion: @escaping (Bool) -> Void) {
    guard let appTunnelBundle, !appTunnelBundle.isEmpty else {
      logger.error("Cannot load VPN manager before tunnel identity is set")
      completion(false)
      return
    }

    Task {
      do {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = matchingManager(
          in: managers,
          providerBundleIdentifier: appTunnelBundle
        ) else {
          vpnManager = nil
          logger.info("No VPN manager exists for \(appTunnelBundle, privacy: .public)")
          completion(false)
          return
        }
        try await manager.loadFromPreferences()
        vpnManager = manager
        observeVPNStatus(manager)
        logger.info("Loaded VPN manager for \(appTunnelBundle, privacy: .public)")
        completion(true)
      } catch {
        vpnManager = nil
        logger.error("Failed to load VPN manager: \(error.localizedDescription, privacy: .public)")
        completion(false)
      }
    }
  }

  func prepareVPN(
    appName: String,
    appTunnelBundle: String,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    setTunnelIdentity(appName: appName, appTunnelBundle: appTunnelBundle)

    Task {
      do {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let manager = matchingManager(
          in: managers,
          providerBundleIdentifier: appTunnelBundle
        ) ?? NETunnelProviderManager()

        try configureVPNManager(
          manager,
          appName: appName,
          appTunnelBundle: appTunnelBundle,
          port: 2080
        )
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()

        vpnManager = manager
        observeVPNStatus(manager)
        completion(.success(()))
      } catch {
        logger.error("Failed to prepare VPN: \(error.localizedDescription, privacy: .public)")
        completion(.failure(error))
      }
    }
  }

  func startVPN(
    startMode: String,
    coreName: String?,
    config: String?,
    cacheDir: String?,
    port: Int32,
    appName: String,
    appTunnelBundle: String,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    setTunnelIdentity(appName: appName, appTunnelBundle: appTunnelBundle)

    Task {
      do {
        guard let manager = vpnManager,
              providerBundleIdentifier(of: manager) == appTunnelBundle else {
          throw VpnServiceError.managerNotInitialized
        }

        try await manager.loadFromPreferences()
        try configureVPNManager(
          manager,
          appName: appName,
          appTunnelBundle: appTunnelBundle,
          port: port
        )
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()

        if manager.connection.status == .connected
          || manager.connection.status == .connecting
          || manager.connection.status == .reasserting
        {
          manager.connection.stopVPNTunnel()
          try await waitUntilStopped(manager)
        }

        let options: [String: NSObject] = [
          "startMode": startMode as NSString,
          "coreName": (coreName ?? "") as NSString,
          "port": NSNumber(value: port),
          "address": "127.0.0.1" as NSString,
          "mtu": NSNumber(value: 1280),
          "config": (config ?? "") as NSString,
          "cacheDir": (cacheDir ?? "") as NSString,
        ]

        try manager.connection.startVPNTunnel(options: options)
        logger.info("Packet Tunnel launch requested")
        completion(.success(()))
      } catch {
        logger.error("VPN start failed: \(error.localizedDescription, privacy: .public)")
        completion(.failure(error))
      }
    }
  }

  func stopVPN(completion: @escaping (Result<Void, Error>) -> Void) {
    Task {
      do {
        guard let manager = vpnManager else {
          throw VpnServiceError.managerNotInitialized
        }
        try await manager.loadFromPreferences()
        switch manager.connection.status {
        case .connected, .connecting, .reasserting, .disconnecting:
          manager.connection.stopVPNTunnel()
        default:
          break
        }
        completion(.success(()))
      } catch {
        logger.error("VPN stop failed: \(error.localizedDescription, privacy: .public)")
        completion(.failure(error))
      }
    }
  }

  func sendTunnelMessage(
    _ message: [String: String],
    completion: ((String?) -> Void)? = nil
  ) {
    Task {
      do {
        guard let manager = vpnManager else {
          throw VpnServiceError.managerNotInitialized
        }
        try await manager.loadFromPreferences()
        guard let session = manager.connection as? NETunnelProviderSession else {
          throw VpnServiceError.invalidSession
        }
        guard JSONSerialization.isValidJSONObject(message) else {
          throw VpnServiceError.messageEncodingFailed
        }
        let data = try JSONSerialization.data(withJSONObject: message)
        try session.sendProviderMessage(data) { responseData in
          completion?(responseData.flatMap { String(data: $0, encoding: .utf8) })
        }
      } catch {
        logger.error("Tunnel message failed: \(error.localizedDescription, privacy: .public)")
        completion?(nil)
      }
    }
  }

  private func matchingManager(
    in managers: [NETunnelProviderManager],
    providerBundleIdentifier: String
  ) -> NETunnelProviderManager? {
    managers.first {
      self.providerBundleIdentifier(of: $0) == providerBundleIdentifier
    }
  }

  private func providerBundleIdentifier(
    of manager: NETunnelProviderManager
  ) -> String? {
    (manager.protocolConfiguration as? NETunnelProviderProtocol)?
      .providerBundleIdentifier
  }

  private func configureVPNManager(
    _ manager: NETunnelProviderManager,
    appName: String,
    appTunnelBundle: String,
    port: Int32
  ) throws {
    manager.localizedDescription = appName

    let tunnelProtocol = NETunnelProviderProtocol()
    tunnelProtocol.providerBundleIdentifier = appTunnelBundle
    tunnelProtocol.serverAddress = appName
    let storedConfiguration: [String: Any] = [
      "address": "127.0.0.1",
      "port": Int(port),
      "mtu": 1280,
    ]
    guard JSONSerialization.isValidJSONObject(storedConfiguration) else {
      throw VpnServiceError.messageEncodingFailed
    }
    tunnelProtocol.providerConfiguration = [
      "config": try JSONSerialization.data(withJSONObject: storedConfiguration)
    ]

    // Guardex is a full-tunnel VPN. Make the routing policy explicit so
    // locally-installed routes cannot silently bypass the packet tunnel.
    tunnelProtocol.includeAllNetworks = true
    tunnelProtocol.enforceRoutes = true
    tunnelProtocol.excludeLocalNetworks = false

    manager.protocolConfiguration = tunnelProtocol
    manager.isEnabled = true
    manager.isOnDemandEnabled = false
    manager.onDemandRules = []
  }

  private func waitUntilStopped(_ manager: NETunnelProviderManager) async throws {
    for _ in 0..<50 {
      switch manager.connection.status {
      case .disconnected, .invalid:
        return
      default:
        try await Task.sleep(nanoseconds: 100_000_000)
      }
    }
    throw VpnServiceError.restartTimedOut
  }

  private func observeVPNStatus(_ manager: NETunnelProviderManager) {
    vpnStatusCancellable?.cancel()
    vpnStatusCancellable = NotificationCenter.default.publisher(
      for: .NEVPNStatusDidChange,
      object: manager.connection
    ).sink { [weak self, weak manager] _ in
      guard let self, let manager else { return }
      self.updateVPNStatus(manager.connection.status)
    }
    updateVPNStatus(manager.connection.status)
  }

  private func updateVPNStatus(_ status: NEVPNStatus) {
    guard lastLoggedStatus != status else { return }
    lastLoggedStatus = status
    logger.info("VPN status changed to \(status.rawValue)")
    statusDelegate?.vpnStatusDidChange(status)
  }
}
