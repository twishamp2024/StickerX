import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WhatsAppStickersPlugin") {
      WhatsAppStickersPlugin.register(with: registrar)
    }
  }
}


/// Official iOS "add sticker pack" flow from the WhatsApp/stickers sample:
/// the pack JSON (Base64 WebP stickers + PNG tray) is placed on the general
/// pasteboard under WhatsApp's sticker-pack type, then `whatsapp://stickerPack`
/// is opened. No private API is used.
final class WhatsAppStickersPlugin: NSObject, FlutterPlugin {
  private static let pasteboardType = "net.whatsapp.third-party.sticker-pack"
  private static let url = URL(string: "whatsapp://stickerPack")!

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "app.stickerx/whatsapp", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(WhatsAppStickersPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status":
      result(["consumerInstalled": UIApplication.shared.canOpenURL(Self.url)])
    case "sendToWhatsApp":
      guard let args = call.arguments as? [String: Any],
            let json = args["json"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "bad_args", message: "Missing pack JSON", details: nil))
        return
      }
      guard UIApplication.shared.canOpenURL(Self.url) else {
        result(FlutterError(code: "not_installed", message: "WhatsApp is not installed.", details: nil))
        return
      }
      UIPasteboard.general.setItems(
        [[Self.pasteboardType: json.data]],
        options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)])
      UIApplication.shared.open(Self.url, options: [:]) { ok in result(["ok": ok]) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
