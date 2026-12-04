import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let pdfQueue = DispatchQueue(label: "app.memowe.private-pdf")

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MemowePrivatePreview") else { return }
    _ = PlaceVoiceAudio(messenger: registrar.messenger())
    let channel = FlutterMethodChannel(name: "memowe/private-preview", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "pdfPage" || call.method == "buildPdf" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.pdfQueue.async {
        let args = call.arguments as? [String: Any]
        let value: Any? = autoreleasepool {
          if call.method == "pdfPage",
             let path = args?["path"] as? String, let index = args?["index"] as? Int,
             let pdf = CGPDFDocument(URL(fileURLWithPath: path) as CFURL), pdf.isUnlocked,
             let page = pdf.page(at: index + 1) {
            let bounds = page.getBoxRect(.cropBox)
            let rotated = abs(page.rotationAngle) % 180 == 90
            let width = rotated ? bounds.height : bounds.width
            let height = rotated ? bounds.width : bounds.height
            guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
            let scale = 1600 / max(width, height)
            let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
            let frame = CGRect(origin: .zero, size: size)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { render in
              let ctx = render.cgContext
              ctx.setFillColor(UIColor.white.cgColor)
              ctx.fill(frame)
              ctx.translateBy(x: 0, y: size.height)
              ctx.scaleBy(x: 1, y: -1)
              ctx.concatenate(page.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
              ctx.drawPDFPage(page)
            }
            return ["pages": pdf.numberOfPages, "bytes": FlutterStandardTypedData(bytes: data)] as [String: Any]
          } else if call.method == "buildPdf",
                    let frames = args?["frames"] as? [FlutterStandardTypedData], (1...8).contains(frames.count) {
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
            var valid = true
            let data = renderer.pdfData { render in
              for frame in frames {
                autoreleasepool {
                  guard let image = UIImage(data: frame.data) else { valid = false; return }
                  let bounds = CGRect(x: 0, y: 0, width: image.size.width / 2, height: image.size.height / 2)
                  render.beginPage(withBounds: bounds, pageInfo: [:])
                  image.draw(in: bounds)
                }
              }
            }
            return valid ? FlutterStandardTypedData(bytes: data) : nil
          }
          return nil
        }
        DispatchQueue.main.async {
          result(value ?? FlutterError(code: "pdf_error", message: "无法处理此 PDF", details: nil))
        }
      }
    }
  }
}
