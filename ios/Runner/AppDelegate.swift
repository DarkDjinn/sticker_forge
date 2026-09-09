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
    // `applicationRegistrar.messenger()` is the app-level `FlutterBinaryMessenger`
    // (FlutterEngine.h: `FlutterImplicitEngineBridge.applicationRegistrar`,
    // FlutterPlugin.h: `FlutterBaseRegistrar.messenger()`).
    WebPEncoderChannel.register(with: engineBridge.applicationRegistrar.messenger())
    AnimatedWebPEncoderChannel.register(with: engineBridge.applicationRegistrar.messenger())
    VideoFrameExtractorChannel.register(with: engineBridge.applicationRegistrar.messenger())
    WhatsAppBridge.register(with: engineBridge.applicationRegistrar.messenger())
    SegmentationChannel.register(with: engineBridge.applicationRegistrar.messenger())
  }
}
