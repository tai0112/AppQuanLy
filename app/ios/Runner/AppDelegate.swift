import Flutter
import Photos
import PhotosUI // presentLimitedLibraryPicker nằm trong PhotosUI (không có trong Photos)
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Bắt buộc để thông báo hiện khi app đang mở và để bấm thông báo mở đúng màn (flutter_local_notifications).
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Đăng ký sau khi FlutterFire đã gắn trình nhận callback vào engine.
    DispatchQueue.main.async {
      UIApplication.shared.registerForRemoteNotifications()
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LHTRecentPhoto") {
      RecentPhotoBridge.shared.attach(messenger: registrar.messenger())
    }
  }
}

/// Gợi ý "ảnh gần nhất" khi thêm giao dịch (kênh `lht/recent_photo`).
/// - Chỉ đọc khi người dùng đã cấp quyền readWrite (đầy đủ hoặc "Ảnh được chọn"); add-only KHÔNG đọc được.
/// - Chỉ chạy khi app đang mở, không theo dõi thư viện ở nền, không ghi log id / metadata ảnh.
/// - Ảnh thu nhỏ: chỉ bản đã có trên máy (không tải iCloud). Ảnh để quét: chỉ khi người dùng bấm "Dùng ảnh này".
final class RecentPhotoBridge {
  static let shared = RecentPhotoBridge()
  private var channel: FlutterMethodChannel?
  private let manager = PHImageManager.default()

  func attach(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "lht/recent_photo", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(FlutterMethodNotImplemented) }
      self.handle(call, result)
    }
    channel = ch
  }

  private static func statusName(_ s: PHAuthorizationStatus) -> String {
    switch s {
    case .authorized: return "full"
    case .limited: return "limited"
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    case .denied: return "denied"
    @unknown default: return "denied"
    }
  }

  private func canRead() -> Bool {
    let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    return s == .authorized || s == .limited
  }

  private func asset(_ id: String?) -> PHAsset? {
    guard let id = id else { return nil }
    return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "status":
      result(Self.statusName(PHPhotoLibrary.authorizationStatus(for: .readWrite)))
    case "request":
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in
        DispatchQueue.main.async { result(Self.statusName(s)) }
      }
    case "latest":
      guard canRead() else { return result([]) }
      let limit = min(max(args["limit"] as? Int ?? 12, 1), 30)
      DispatchQueue.global(qos: .userInitiated).async {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        opts.fetchLimit = limit
        var out: [[String: Any]] = []
        PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in
          var m: [String: Any] = [
            "id": a.localIdentifier,
            "screenshot": a.mediaSubtypes.contains(.photoScreenshot),
            "w": a.pixelWidth,
            "h": a.pixelHeight,
          ]
          // Thời điểm TẠO (chụp); không dùng modificationDate.
          if let d = a.creationDate { m["created"] = Int64(d.timeIntervalSince1970 * 1000) }
          out.append(m)
        }
        DispatchQueue.main.async { result(out) }
      }
    case "thumbnail":
      guard canRead(), let a = asset(args["id"] as? String) else { return result(nil) }
      let side = CGFloat(min(max(args["size"] as? Int ?? 180, 40), 400))
      let o = PHImageRequestOptions()
      o.isNetworkAccessAllowed = false
      o.deliveryMode = .highQualityFormat // một lần gọi lại duy nhất
      o.resizeMode = .fast
      manager.requestImage(for: a, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: o) { img, _ in
        let data = img?.jpegData(compressionQuality: 0.7)
        DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    case "export":
      guard canRead() else { return result(FlutterError(code: "denied", message: nil, details: nil)) }
      guard let a = asset(args["id"] as? String) else { return result(FlutterError(code: "gone", message: nil, details: nil)) }
      let maxSide = CGFloat(min(max(args["maxSide"] as? Int ?? 2200, 800), 4000))
      let o = PHImageRequestOptions()
      o.isNetworkAccessAllowed = true // ảnh chỉ có trên iCloud: tải khi người dùng đã chọn
      o.deliveryMode = .highQualityFormat
      o.version = .current
      manager.requestImageDataAndOrientation(for: a, options: o) { data, _, _, info in
        let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
        DispatchQueue.global(qos: .userInitiated).async {
          func fail(_ code: String) { DispatchQueue.main.async { result(FlutterError(code: code, message: nil, details: nil)) } }
          // HEIC / PNG / JPEG đều qua UIImage; vẽ lại để áp hướng ảnh (EXIF) và thu nhỏ vừa đủ nét cho OCR.
          guard let data = data, let img = UIImage(data: data), img.size.width > 0, img.size.height > 0 else {
            return fail(inCloud || info?[PHImageErrorKey] != nil ? "cloud" : "failed")
          }
          let scale = min(1, maxSide / max(img.size.width, img.size.height))
          let size = CGSize(width: floor(img.size.width * scale), height: floor(img.size.height * scale))
          let fmt = UIGraphicsImageRendererFormat.default()
          fmt.scale = 1
          fmt.opaque = true
          let out = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            img.draw(in: CGRect(origin: .zero, size: size))
          }
          guard let jpg = out.jpegData(compressionQuality: 0.9) else { return fail("failed") }
          let url = FileManager.default.temporaryDirectory.appendingPathComponent("lht_recent_\(UUID().uuidString).jpg")
          do {
            try jpg.write(to: url, options: [.atomic, .completeFileProtection])
            DispatchQueue.main.async { result(url.path) }
          } catch {
            fail("failed")
          }
        }
      }
    case "manageLimited":
      guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited, let vc = Self.topController() else { return result(nil) }
      PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: vc) { _ in
        DispatchQueue.main.async { result(nil) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func topController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    var vc = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
  }
}
