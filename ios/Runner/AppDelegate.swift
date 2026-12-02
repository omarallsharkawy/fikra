import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var glassPowerChannel: FlutterMethodChannel?
  private var shareChannel: FlutterMethodChannel?
  private var voiceStorageChannel: FlutterMethodChannel?
  private var powerStateObserver: NSObjectProtocol?
  private let shareQueue = DispatchQueue(label: "com.fikra.app.share", qos: .userInitiated)

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FikrahPlatformChannels") else {
      return
    }
    let messenger = registrar.messenger()
    registerGlassPowerChannel(messenger: messenger)
    registerShareChannel(messenger: messenger)
    registerVoiceStorageChannel(messenger: messenger)
  }

  private func registerGlassPowerChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "fikra/glass_power", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "isPowerSaveMode" {
        result(ProcessInfo.processInfo.isLowPowerModeEnabled)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    glassPowerChannel = channel
    if let existing = powerStateObserver {
      NotificationCenter.default.removeObserver(existing)
    }
    powerStateObserver = NotificationCenter.default.addObserver(
      forName: Notification.Name.NSProcessInfoPowerStateDidChange,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.glassPowerChannel?.invokeMethod(
        "powerSaveModeChanged",
        arguments: ProcessInfo.processInfo.isLowPowerModeEnabled
      )
    }
  }

  private func registerShareChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "fikrah/share", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "share", message: nil, details: nil))
        return
      }
      guard call.method == "file" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let typedData = args["bytes"] as? FlutterStandardTypedData,
        let filename = args["filename"] as? String,
        let mime = args["mime"] as? String
      else {
        result(FlutterError(code: "share", message: nil, details: nil))
        return
      }

      let data = typedData.data
      let validName = filename.range(of: "^[A-Za-z0-9_-]+\\.(png|json)$", options: .regularExpression) != nil
      let validMime = (mime == "image/png" || mime == "application/json")
      guard data.count <= 16 * 1024 * 1024, validName, validMime else {
        result(FlutterError(code: "share", message: nil, details: nil))
        return
      }

      self.shareQueue.async {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("shared_notes", isDirectory: true)
        do {
          try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
          if let existingFiles = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
          ) {
            let cutoff = Date().addingTimeInterval(-86400)
            for item in existingFiles {
              if let values = try? item.resourceValues(forKeys: [.contentModificationDateKey]),
                 let modified = values.contentModificationDate,
                 modified < cutoff {
                try? fm.removeItem(at: item)
              }
            }
          }
          let fileURL = dir.appendingPathComponent(filename)
          try data.write(to: fileURL, options: .atomic)
          DispatchQueue.main.async {
            guard let presenter = self.topViewController() else {
              result(FlutterError(code: "share", message: nil, details: nil))
              return
            }
            let activity = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
              popover.sourceView = presenter.view
              popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
              )
              popover.permittedArrowDirections = []
            }
            presenter.present(activity, animated: true) {
              result(nil)
            }
          }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "share", message: nil, details: nil))
          }
        }
      }
    }
    shareChannel = channel
  }

  private func registerVoiceStorageChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "fikra/voice_text_storage", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "availableBytes" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        let homeURL = URL(fileURLWithPath: NSHomeDirectory())
        let values = try homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let bytes = values.volumeAvailableCapacityForImportantUsage {
          result(NSNumber(value: bytes))
        } else {
          result(FlutterError(code: "storage", message: "Cannot read available storage", details: nil))
        }
      } catch {
        result(FlutterError(code: "storage", message: "Cannot read available storage", details: nil))
      }
    }
    voiceStorageChannel = channel
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  deinit {
    if let observer = powerStateObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }
}
