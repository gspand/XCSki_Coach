import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var storage: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Freier Speicher für «Daten sichern & übertragen» (lib/device_storage.dart).
    let storage = FlutterMethodChannel(
      name: "at.skybase.xcski/storage",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    self.storage = storage
    storage.setMethodCallHandler { call, reply in
      guard call.method == "freeBytes" else {
        reply(FlutterMethodNotImplemented)
        return
      }
      let home = URL(fileURLWithPath: NSHomeDirectory())
      let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
      reply(values?.volumeAvailableCapacityForImportantUsage.map { Int($0) })
    }

    super.awakeFromNib()
  }
}
