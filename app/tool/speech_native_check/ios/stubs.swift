// Bản giả của Flutter, Speech, AVFoundation, os.log: vừa đủ để biên dịch và chạy SpeechToTextPlugin.swift trên Linux.
// Chữ ký hàm chép theo tài liệu Apple và Flutter; không thay được việc dựng bằng Xcode.
import Foundation

// ── os.log: ghi lại để kiểm không có nội dung nhận diện
final class OSLog { init(subsystem: String, category: String) {} }
enum OSLogType { case debug, info, error }
let logLock = NSLock()
nonisolated(unsafe) var logs: [String] = []
func os_log(_ m: StaticString, log: OSLog, type: OSLogType, _ args: Any...) {
  logLock.lock(); logs.append("\(m) \(args)"); logLock.unlock()
}
func catchExceptionAsError<T>(_ run: () throws -> T) throws -> T { try run() }

// ── Flutter
typealias FlutterResult = (Any?) -> Void
final class FlutterMethodNotImplementedType {}
nonisolated(unsafe) let FlutterMethodNotImplemented = FlutterMethodNotImplementedType()
final class FlutterError { let code: String; init(code: String, message: String?, details: Any?) { self.code = code } }
final class FlutterMethodCall {
  let method: String, arguments: Any?
  init(_ method: String, _ arguments: Any?) { self.method = method; self.arguments = arguments }
}
protocol FlutterBinaryMessenger {}
final class Messenger: FlutterBinaryMessenger {}
class FlutterMethodChannel {
  var sent: [(String, Any?)] = []
  init(name: String, binaryMessenger: FlutterBinaryMessenger) {}
  func invokeMethod(_ m: String, arguments: Any?) { sent.append((m, arguments)) }
}
protocol FlutterPlugin {}
protocol FlutterPluginRegistrar {
  func messenger() -> FlutterBinaryMessenger
  func addMethodCallDelegate(_ d: SpeechToTextPlugin, channel: FlutterMethodChannel)
  func lookupKey(forAsset: String) -> String
}

// ── AVFoundation
typealias AVAudioFrameCount = UInt32
final class AVAudioSession {
  struct Category { static let playAndRecord = Category(), ambient = Category() }
  struct CategoryOptions: OptionSet {
    let rawValue: Int
    static let defaultToSpeaker = CategoryOptions(rawValue: 1), allowBluetooth = CategoryOptions(rawValue: 2)
    static let allowBluetoothA2DP = CategoryOptions(rawValue: 4), mixWithOthers = CategoryOptions(rawValue: 8)
  }
  struct SetActiveOptions: OptionSet { let rawValue: Int; static let notifyOthersOnDeactivation = SetActiveOptions(rawValue: 1) }
  struct Mode { static let `default` = Mode() }
  enum RecordPermission { case granted, denied }
  nonisolated(unsafe) static let shared = AVAudioSession()
  static func sharedInstance() -> AVAudioSession { shared }
  var active = false, failActivate = false
  var category = Category.ambient, categoryOptions: CategoryOptions = []
  var sampleRate = 44100.0
  var recordPermission = RecordPermission.granted
  func requestRecordPermission(_ r: @escaping (Bool) -> Void) { r(true) }
  func setCategory(_ c: Category, options: CategoryOptions) throws { category = c; categoryOptions = options }
  func setPreferredSampleRate(_ v: Double) throws {}
  func setMode(_ m: Mode) throws {}
  func setActive(_ on: Bool, options: SetActiveOptions) throws {
    if on && failActivate { throw NSError(domain: "test", code: 1) }
    active = on
  }
  func setAllowHapticsAndSystemSoundsDuringRecording(_ on: Bool) throws {}
}
enum AVAudioCommonFormat { case pcmFormatFloat32 }
final class AVAudioFormat {
  let commonFormat = AVAudioCommonFormat.pcmFormatFloat32, channelCount: UInt32 = 1, isInterleaved = false
  init() {}
  init?(commonFormat: AVAudioCommonFormat, sampleRate: Double, channels: UInt32, interleaved: Bool) {}
}
final class AVAudioPCMBuffer { var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>?; var frameLength: AVAudioFrameCount = 0; var stride = 1 }
final class AVAudioTime {}
final class AVAudioInputNode {
  var tapped = false
  func inputFormat(forBus: Int) -> AVAudioFormat { AVAudioFormat() }
  func outputFormat(forBus: Int) -> AVAudioFormat { AVAudioFormat() }
  func installTap(onBus: Int, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) { tapped = true }
  func removeTap(onBus: Int) { tapped = false }
}
nonisolated(unsafe) var engines: [AVAudioEngine] = []
final class AVAudioEngine {
  let inputNode = AVAudioInputNode()
  var running = false
  init() { engines.append(self) }
  func prepare() {}
  func start() throws { running = true }
  func stop() { running = false }
}
protocol AVAudioPlayerDelegate: AnyObject { func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) }
nonisolated(unsafe) var players: [AVAudioPlayer] = []
final class AVAudioPlayer {
  weak var delegate: AVAudioPlayerDelegate?
  var playing = false
  init(contentsOf: URL) throws { players.append(self) }
  func play() { playing = true }
  func stop() { playing = false }
}
enum AVAuthorizationStatus { case authorized, notDetermined, denied, restricted }
final class AVCaptureDevice {
  enum Media { case audio }
  static func authorizationStatus(for: Media) -> AVAuthorizationStatus { .authorized }
  static func requestAccess(for: Media, completionHandler: @escaping (Bool) -> Void) { completionHandler(true) }
}

// ── Speech
enum SFSpeechRecognizerAuthorizationStatus { case authorized, notDetermined, denied, restricted }
enum SFSpeechRecognitionTaskHint { case unspecified, dictation, search, confirmation }
final class SFTranscriptionSegment { let confidence: Float = 0.9 }
final class SFTranscription { let formattedString: String; let segments = [SFTranscriptionSegment()]; init(_ s: String) { formattedString = s } }
final class SFSpeechRecognitionMetadata {}
final class SFSpeechRecognitionResult {
  let transcriptions: [SFTranscription], isFinal: Bool, speechRecognitionMetadata: SFSpeechRecognitionMetadata? = nil
  init(_ s: String, isFinal: Bool) { transcriptions = [SFTranscription(s)]; self.isFinal = isFinal }
}
protocol SFSpeechRecognizerDelegate: AnyObject {}
protocol SFSpeechRecognitionTaskDelegate: AnyObject {
  func speechRecognitionTaskFinishedReadingAudio(_ task: SFSpeechRecognitionTask)
  func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask)
  func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool)
  func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didHypothesizeTranscription transcription: SFTranscription)
  func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition recognitionResult: SFSpeechRecognitionResult)
}
final class SFSpeechAudioBufferRecognitionRequest {
  var shouldReportPartialResults = false, requiresOnDeviceRecognition = false, addsPunctuation = false
  var taskHint = SFSpeechRecognitionTaskHint.unspecified
  var ended = false
  func append(_ b: AVAudioPCMBuffer) {}
  func endAudio() { ended = true }
}
nonisolated(unsafe) var tasks: [SFSpeechRecognitionTask] = []
final class SFSpeechRecognitionTask {
  weak var delegate: SFSpeechRecognitionTaskDelegate?
  var error: Error?
  var cancelled = false, finished = false
  func cancel() { cancelled = true }
  func finish() { finished = true }
}
final class SFSpeechRecognizer {
  weak var delegate: SFSpeechRecognizerDelegate?
  let supportsOnDeviceRecognition = false
  init?(locale: Locale) {}
  static func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus { .authorized }
  static func requestAuthorization(_ r: @escaping (SFSpeechRecognizerAuthorizationStatus) -> Void) { r(.authorized) }
  static func supportedLocales() -> Set<Locale> { [Locale(identifier: "vi_VN")] }
  func recognitionTask(with: SFSpeechAudioBufferRecognitionRequest, delegate: SFSpeechRecognitionTaskDelegate) -> SFSpeechRecognitionTask {
    let t = SFSpeechRecognitionTask(); t.delegate = delegate; tasks.append(t); return t
  }
}
