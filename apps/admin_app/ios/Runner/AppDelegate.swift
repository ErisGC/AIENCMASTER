import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Cubierta que tapa la app al salir de ella: iOS toma la imagen del
  /// selector de apps justo después, y sin esto quedarían a la vista el
  /// enlace de una invitación, una contraseña temporal o un chat.
  private var cubiertas: [UIView] = []

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let centro = NotificationCenter.default
    centro.addObserver(
      self, selector: #selector(taparContenido),
      name: UIApplication.willResignActiveNotification, object: nil)
    centro.addObserver(
      self, selector: #selector(destaparContenido),
      name: UIApplication.didBecomeActiveNotification, object: nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  @objc private func taparContenido() {
    guard cubiertas.isEmpty else { return }
    for escena in UIApplication.shared.connectedScenes {
      guard let escenaVentanas = escena as? UIWindowScene else { continue }
      for ventana in escenaVentanas.windows {
        let cubierta = UIView(frame: ventana.bounds)
        cubierta.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cubierta.backgroundColor = .systemBackground
        ventana.addSubview(cubierta)
        cubiertas.append(cubierta)
      }
    }
  }

  @objc private func destaparContenido() {
    cubiertas.forEach { $0.removeFromSuperview() }
    cubiertas.removeAll()
  }
}
