import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Para que los recordatorios se vean también con IRIS en primer plano.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Con escenas, `window` aún es nil al terminar el arranque: los plugins
  // propios se registran aquí, cuando el motor ya existe.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IrisClipboardPlugin") {
      IrisClipboardPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IrisCapturePlugin") {
      IrisCapturePlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IrisUsdzPlugin") {
      IrisUsdzPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IrisQuickLookPlugin") {
      IrisQuickLookPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IrisPencilPlugin") {
      IrisPencilPlugin.register(with: registrar)
    }
  }
}

/// El doble toque y el apretón del Apple Pencil: cambian a la goma y vuelven,
/// respetando lo elegido en Ajustes › Apple Pencil.
final class IrisPencilPlugin: NSObject, FlutterPlugin, UIPencilInteractionDelegate {
  private let channel: FlutterMethodChannel
  private var interaction: UIPencilInteraction?

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.iris_dp/pencil",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(IrisPencilPlugin(channel: channel), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "listen" else {
      result(FlutterMethodNotImplemented)
      return
    }
    listen()
    result(nil)
  }

  private func listen() {
    guard interaction == nil else { return }
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.rootViewController is FlutterViewController }
    guard let view = window?.rootViewController?.view else { return }
    let pencil = UIPencilInteraction()
    pencil.delegate = self
    view.addInteraction(pencil)
    interaction = pencil
  }

  private func send(_ action: UIPencilPreferredAction) {
    let name: String
    switch action {
    case .ignore: return
    case .switchPrevious: name = "previous"
    case .switchEraser: name = "eraser"
    default: name = "palette"
    }
    channel.invokeMethod("tap", arguments: name)
  }

  func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
    send(UIPencilInteraction.preferredTapAction)
  }

  @available(iOS 17.5, *)
  func pencilInteraction(
    _ interaction: UIPencilInteraction,
    didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
  ) {
    if squeeze.phase == .ended {
      send(UIPencilInteraction.preferredSqueezeAction)
    }
  }
}
