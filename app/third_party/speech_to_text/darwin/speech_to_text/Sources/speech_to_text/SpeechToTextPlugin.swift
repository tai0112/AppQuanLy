import Speech
import CwlCatchException
import os.log

#if os(OSX)
  import FlutterMacOS
  import Cocoa
  import AVFoundation
#else
  import Flutter
  import UIKit
#endif

public enum SwiftSpeechToTextMethods: String {
  case has_permission
  case initialize
  case listen
  case stop
  case cancel
  case locales
  case unknown  // just for testing
}

public enum SwiftSpeechToTextCallbackMethods: String {
  case textRecognition
  case notifyStatus
  case notifyError
  case soundLevelChange
}

public enum SpeechToTextStatus: String {
  case listening
  case notListening
  case unavailable
  case available
  case done
  case doneNoResult
}

public enum SpeechToTextErrors: String {
  case onDeviceError
  case noRecognizerError
  case listenFailedError
  case missingOrInvalidArg
}

public enum ListenMode: Int {
  case deviceDefault = 0
  case dictation = 1
  case search = 2
  case confirmation = 3
}

public enum ResultType: Int {
  case partial = 0
  case finalResult = 2
}

struct SpeechRecognitionWords: Codable {
  let recognizedWords: String
  let recognizedPhrases: [String]?
  let confidence: Decimal
}

struct SpeechRecognitionResult: Codable {
  let alternates: [SpeechRecognitionWords]
  let resultType: Int
}

struct SpeechRecognitionError: Codable {
  let errorMsg: String
  let permanent: Bool
}

enum SpeechToTextError: Error {
  case runtimeError(String)
}

@available(iOS 10.0, macOS 10.15, *)
public class SpeechToTextPlugin: NSObject, FlutterPlugin {
  private var channel: FlutterMethodChannel
  private var registrar: FlutterPluginRegistrar
  private var recognizer: SFSpeechRecognizer?
  // LinTin: lượt nghe mới nhất. Mọi thứ của một lượt nằm trong ListenSession, không dùng chung giữa các lượt.
  private var current: ListenSession?
  // LinTin: mọi lệnh mở, dừng, hủy và mọi báo cáo của tác vụ chạy lần lượt trên một hàng đợi. Bản gốc mở mỗi lệnh trong một Task riêng,
  // nên lệnh hủy có thể chạy trước lệnh mở và micro mở ra không ai đóng.
  fileprivate let work = DispatchQueue(label: "com.csdcorp.speechToText.sessions")
  private var listeningSound: AVAudioPlayer?
  private var successSound: AVAudioPlayer?
  private var cancelSound: AVAudioPlayer?

  #if os(iOS)
    private let audioSession = AVAudioSession.sharedInstance()
  #endif

  private var previousLocale: Locale?
  private var onPlayEnd: (() -> Void)?
  private var onDeviceStatus: Bool = false
  private let jsonEncoder = JSONEncoder()
  private let busForNodeTap = 0
  private let speechBufferSize: AVAudioFrameCount = 1024
  private static var subsystem = Bundle.main.bundleIdentifier!
  private let pluginLog = OSLog(subsystem: "com.csdcorp.speechToText", category: "plugin")

  public static func register(with registrar: FlutterPluginRegistrar) {

    var channel: FlutterMethodChannel
    #if os(OSX)
      channel = FlutterMethodChannel(
        name: "plugin.csdcorp.com/speech_to_text", binaryMessenger: registrar.messenger)
    #else
      channel = FlutterMethodChannel(
        name: "plugin.csdcorp.com/speech_to_text", binaryMessenger: registrar.messenger())

    #endif

    let instance = SpeechToTextPlugin(channel, registrar: registrar)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  init(_ channel: FlutterMethodChannel, registrar: FlutterPluginRegistrar) {
    self.channel = channel
    self.registrar = registrar
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case SwiftSpeechToTextMethods.has_permission.rawValue:
      hasPermission(result)
    case SwiftSpeechToTextMethods.initialize.rawValue:
        work.async {
            self.initialize(result)
        }
    case SwiftSpeechToTextMethods.listen.rawValue:
      guard let argsArr = call.arguments as? [String: AnyObject],
        let partialResults = argsArr["partialResults"] as? Bool,
        let onDevice = argsArr["onDevice"] as? Bool,
        let listenModeIndex = argsArr["listenMode"] as? Int,
        let sampleRate = argsArr["sampleRate"] as? Int,
        let autoPunctuation = argsArr["autoPunctuation"] as? Bool,
        let enableHaptics = argsArr["enableHaptics"] as? Bool
      else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: SpeechToTextErrors.missingOrInvalidArg.rawValue,
              message:
                "Missing arg partialResults, onDevice, listenMode, autoPunctuatio, enableHaptics and sampleRate are required",
              details: nil))
        }
        return
      }
      var localeStr: String? = nil
      if let localeParam = argsArr["localeId"] as? String {
        localeStr = localeParam
      }
      guard let listenMode = ListenMode(rawValue: listenModeIndex) else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: SpeechToTextErrors.missingOrInvalidArg.rawValue,
              message: "invalid value for listenMode, must be 0-2, was \(listenModeIndex)",
              details: nil))
        }
        return
      }
        let localeId = localeStr
        let session = ListenSession(plugin: self, token: argsArr["session"] as? String, partialResults: partialResults)
        work.async {
            self.listenForSpeech(
                result, session: session, localeStr: localeId, onDevice: onDevice,
                listenMode: listenMode, sampleRate: sampleRate, autoPunctuation: autoPunctuation,
                enableHaptics: enableHaptics)
        }
    case SwiftSpeechToTextMethods.stop.rawValue:
        let token = sessionToken(call)
        work.async {
            self.stopSpeech(result, token: token)
        }
    case SwiftSpeechToTextMethods.cancel.rawValue:
        let token = sessionToken(call)
        work.async {
            self.cancelSpeech(result, token: token)
        }
    case SwiftSpeechToTextMethods.locales.rawValue:
        if #available(iOS 13.0, *) {
            Task {
                locales(result)
            }
        } else {
            locales(result)
        }
    default:
      os_log("Unrecognized method: %{PUBLIC}@", log: pluginLog, type: .error, call.method)
      DispatchQueue.main.async {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func sessionToken(_ call: FlutterMethodCall) -> String? {
    return (call.arguments as? [String: AnyObject])?["session"] as? String
  }

  private func hasPermission(_ result: @escaping FlutterResult) {
    var has =
      SFSpeechRecognizer.authorizationStatus() == SFSpeechRecognizerAuthorizationStatus.authorized
    #if os(iOS)
      has = has && self.audioSession.recordPermission == AVAudioSession.RecordPermission.granted
    #else
      has = has && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    #endif

    DispatchQueue.main.async {
      result(has)
    }
  }

  private func initialize(_ result: @escaping FlutterResult) {
    var success = false
    let status = SFSpeechRecognizer.authorizationStatus()
    switch status {
    case SFSpeechRecognizerAuthorizationStatus.notDetermined:
      SFSpeechRecognizer.requestAuthorization({ (status) -> Void in
        success = status == SFSpeechRecognizerAuthorizationStatus.authorized
        if success {

          #if os(iOS)

            self.audioSession.requestRecordPermission({ (granted: Bool) -> Void in
              if granted {
                self.work.async { self.setupSpeechRecognition(result) }
              } else {
                self.sendBoolResult(false, result)
                os_log("User denied permission", log: self.pluginLog, type: .info)
              }
            })

          #else
            self.requestMacOSMicrophonePermission { success in
              if success {
                self.work.async { self.setupSpeechRecognition(result) }
              } else {
                self.sendBoolResult(false, result)
                os_log("User denied permission", log: self.pluginLog, type: .info)
              }
            }
          #endif
        } else {
          self.sendBoolResult(false, result)
        }
      })
    case SFSpeechRecognizerAuthorizationStatus.denied:
      os_log("Permission permanently denied", log: self.pluginLog, type: .info)
      sendBoolResult(false, result)
    case SFSpeechRecognizerAuthorizationStatus.restricted:
      os_log("Device restriction prevented initialize", log: self.pluginLog, type: .info)
      sendBoolResult(false, result)
    default:
      os_log("Has permissions continuing with setup", log: self.pluginLog, type: .debug)
      setupSpeechRecognition(result)
    }
  }

  fileprivate func sendBoolResult(_ value: Bool, _ result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      result(value)
    }
  }

  fileprivate func setupListeningSound() {
    listeningSound = loadSound("assets/sounds/speech_to_text_listening.m4r")
    successSound = loadSound("assets/sounds/speech_to_text_stop.m4r")
    cancelSound = loadSound("assets/sounds/speech_to_text_cancel.m4r")
  }

  fileprivate func loadSound(_ assetPath: String) -> AVAudioPlayer? {
    var player: AVAudioPlayer? = nil
    let soundKey = registrar.lookupKey(forAsset: assetPath)
    guard !soundKey.isEmpty else {
      return player
    }
    
    if let soundPath = Bundle.main.path(forResource: soundKey, ofType: nil) {
      let soundUrl = URL(fileURLWithPath: soundPath)
      do {
        player = try AVAudioPlayer(contentsOf: soundUrl)
        player?.delegate = self
      } catch {
        // no audio
      }
    }
    return player
  }

  private func requestMacOSMicrophonePermission(completion: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      completion(true)

    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        if granted {
          completion(granted)
        } else {
          completion(granted)
        }
      }

    case .denied, .restricted:
      completion(false)

    @unknown default:
      completion(false)
    }
  }

  private func setupSpeechRecognition(_ result: @escaping FlutterResult) {
    setupRecognizerForLocale(locale: Locale.current)
    guard recognizer != nil else {
      sendBoolResult(false, result)
      return
    }
    if #available(iOS 13.0, *), let localRecognizer = recognizer {
      onDeviceStatus = localRecognizer.supportsOnDeviceRecognition
    }
    recognizer?.delegate = self
    setupListeningSound()

    sendBoolResult(true, result)
  }

  private func initAudioEngine(_ session: ListenSession, _ result: @escaping FlutterResult) -> Bool {
    let engine = AVAudioEngine()
    session.audioEngine = engine
    session.inputNode = engine.inputNode
    if session.inputNode == nil {
      os_log("Error no input node", log: pluginLog, type: .error)
      sendBoolResult(false, result)
    }
    return session.inputNode != nil
  }

  private func setupRecognizerForLocale(locale: Locale) {
    if previousLocale == locale {
      return
    }
    previousLocale = locale
    recognizer = SFSpeechRecognizer(locale: locale)
  }

  private func getLocale(_ localeStr: String?) -> Locale {
    guard let aLocaleStr = localeStr else {
      return Locale.current
    }
    let locale = Locale(identifier: aLocaleStr)
    return locale
  }

  /// LinTin: lệnh có mã phiên chỉ tác động lên đúng lượt đó, tới muộn thì không đụng lượt sau.
  private func sessionFor(_ token: String?) -> ListenSession? {
    guard let session = current, !session.closed else { return nil }
    if let token = token, token != session.token { return nil }
    return session
  }

  private func stopSpeech(_ result: @escaping FlutterResult, token: String?) {
    guard let session = sessionFor(token), session.listening else {
      sendBoolResult(false, result)
      return
    }
    session.stopping = true
    stopAllPlayers()
    session.task?.finish()
    afterSound(successSound) {
      self.stopCurrentListen(session)
      self.sendBoolResult(true, result)
    }
  }

  private func cancelSpeech(_ result: @escaping FlutterResult, token: String?) {
    guard let session = sessionFor(token) else {
      sendBoolResult(false, result)
      return
    }
    // LinTin: vô hiệu lượt này TRƯỚC khi hủy tác vụ, kể cả lượt đã dừng thu mà còn chờ kết quả cuối.
    session.closed = true
    session.stopping = true
    stopAllPlayers()
    session.task?.cancel()
    afterSound(cancelSound) {
      self.stopCurrentListen(session)
      self.sendBoolResult(true, result)
    }
  }

  /// Phát [sound] rồi chạy [end]; không có âm thanh thì chạy ngay. Việc còn chờ của âm thanh trước được làm trước, không bị thay mất.
  private func afterSound(_ sound: AVAudioPlayer?, _ end: @escaping () -> Void) {
    flushPlayEnd()
    guard let sound = sound else {
      end()
      return
    }
    onPlayEnd = end
    sound.play()
  }

  private func flushPlayEnd() {
    let end = onPlayEnd
    onPlayEnd = nil
    end?()
  }

  private func stopAllPlayers() {
    cancelSound?.stop()
    successSound?.stop()
    listeningSound?.stop()
  }

  /// Trả micro và phiên âm thanh của [session]. Chỉ làm một lần cho mỗi lượt, nên lượt cũ kết thúc muộn không tắt micro của lượt sau.
  private func stopCurrentListen(_ session: ListenSession) {
    if !session.holdsAudio {
      return
    }
    session.holdsAudio = false
    session.request?.endAudio()
    stopAllPlayers()
    do {
      try catchExceptionAsError {
        session.audioEngine?.stop()
      }
    } catch {
      os_log(
        "Error stopping engine: %{PUBLIC}@", log: pluginLog, type: .error,
        error.localizedDescription)
    }
    do {
      try catchExceptionAsError {
        session.inputNode?.removeTap(onBus: self.busForNodeTap)
      }
    } catch {
      os_log(
        "Error removing trap: %{PUBLIC}@", log: pluginLog, type: .error, error.localizedDescription)
    }
    #if os(iOS)
      do {
        if let rememberedAudioCategory = session.rememberedAudioCategory,
          let rememberedAudioCategoryOptions = session.rememberedAudioCategoryOptions
        {
          try self.audioSession.setCategory(
            rememberedAudioCategory, options: rememberedAudioCategoryOptions)
        }
      } catch {
        os_log(
          "Error stopping listen: %{PUBLIC}@", log: pluginLog, type: .error,
          error.localizedDescription)
      }
      do {
        try self.audioSession.setActive(false, options: .notifyOthersOnDeactivation)
      } catch {
        os_log(
          "Error deactivation: %{PUBLIC}@", log: pluginLog, type: .info, error.localizedDescription)
      }

    #endif
    send(
      session, SwiftSpeechToTextCallbackMethods.notifyStatus,
      arguments: SpeechToTextStatus.done.rawValue)

    session.audioEngine = nil
    session.inputNode = nil
    session.listening = false
    session.stopping = false
  }

  private func listenForSpeech(
    _ result: @escaping FlutterResult, session: ListenSession, localeStr: String?,
    onDevice: Bool, listenMode: ListenMode, sampleRate: Int, autoPunctuation: Bool,
    enableHaptics: Bool
  ) {
    if let previous = current {
      if previous.holdsAudio && !previous.stopping {
        sendBoolResult(false, result)
        return
      }
      // LinTin: lượt trước đã dừng thu nhưng còn nợ kết quả cuối, hoặc đang phát âm báo dừng → bỏ hẳn rồi mới mở lượt mới.
      flushPlayEnd()
      if !previous.closed {
        previous.closed = true
        previous.task?.cancel()
      }
      stopCurrentListen(previous)
    }
    current = session
    do {
      //    let inErrorTest = true
      setupRecognizerForLocale(locale: getLocale(localeStr))
      guard let localRecognizer = recognizer else {
        result(
          FlutterError(
            code: SpeechToTextErrors.noRecognizerError.rawValue,
            message: "Failed to create speech recognizer",
            details: nil))
        return
      }
      if onDevice {
        if #available(iOS 13.0, *), !localRecognizer.supportsOnDeviceRecognition {
          result(
            FlutterError(
              code: SpeechToTextErrors.onDeviceError.rawValue,
              message: "on device recognition is not supported on this device",
              details: nil))
        }
      }

      #if os(iOS)
        session.rememberedAudioCategory = self.audioSession.category
        session.rememberedAudioCategoryOptions = self.audioSession.categoryOptions
        session.holdsAudio = true
        try self.audioSession.setCategory(
          AVAudioSession.Category.playAndRecord,
          options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .mixWithOthers])
        //            try self.audioSession.setMode(AVAudioSession.Mode.measurement)
        if sampleRate > 0 {
          try self.audioSession.setPreferredSampleRate(Double(sampleRate))
        }
        try self.audioSession.setMode(AVAudioSession.Mode.default)
        try self.audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        if #available(iOS 13.0, *) {
          try self.audioSession.setAllowHapticsAndSystemSoundsDuringRecording(enableHaptics)
        }
      #endif
      session.holdsAudio = true
      if let sound = listeningSound {
        self.onPlayEnd = { () -> Void in
          if session.holdsAudio && !session.closed {
            session.listening = true
            self.send(
              session, SwiftSpeechToTextCallbackMethods.notifyStatus,
              arguments: SpeechToTextStatus.listening.rawValue)

          }
        }
        sound.play()
      }
      if !initAudioEngine(session, result) {
        stopCurrentListen(session)
        return
      }
      if session.inputNode?.inputFormat(forBus: 0).channelCount == 0 {
        throw SpeechToTextError.runtimeError("Not enough available inputs.")
      }
      let currentRequest = SFSpeechAudioBufferRecognitionRequest()
      session.request = currentRequest
      currentRequest.shouldReportPartialResults = true
      if #available(iOS 13.0, *), onDevice {
        currentRequest.requiresOnDeviceRecognition = true
      }
      switch listenMode {
      case ListenMode.dictation:
        currentRequest.taskHint = SFSpeechRecognitionTaskHint.dictation
        break
      case ListenMode.search:
        currentRequest.taskHint = SFSpeechRecognitionTaskHint.search
        break
      case ListenMode.confirmation:
        currentRequest.taskHint = SFSpeechRecognitionTaskHint.confirmation
        break
      default:
        break
      }
      if #available(iOS 16.0, macOS 13, *) {
        currentRequest.addsPunctuation = autoPunctuation
      }
      // LinTin: mỗi tác vụ báo về đúng đối tượng của lượt đã tạo ra nó.
      session.task = localRecognizer.recognitionTask(with: currentRequest, delegate: session)
      let recordingFormat = session.inputNode?.outputFormat(forBus: self.busForNodeTap)
      var fmt: AVAudioFormat!
      #if os(iOS)

        let theSampleRate = audioSession.sampleRate

        fmt = AVAudioFormat(
          commonFormat: recordingFormat!.commonFormat, sampleRate: theSampleRate,
          channels: recordingFormat!.channelCount, interleaved: recordingFormat!.isInterleaved)

      #else
        let bus = 0
        fmt = session.inputNode?.inputFormat(forBus: bus)

      #endif
      try catchExceptionAsError {
        session.inputNode?.installTap(
          onBus: self.busForNodeTap, bufferSize: self.speechBufferSize, format: fmt
        ) { [weak session] (buffer: AVAudioPCMBuffer, when: AVAudioTime) in
          currentRequest.append(buffer)
          if let session = session {
            self.updateSoundLevel(session, buffer: buffer)
          }
        }
      }
      //    if ( inErrorTest ){
      //        throw SpeechToTextError.runtimeError("for testing only")
      //    }
      session.audioEngine?.prepare()
      try session.audioEngine?.start()
      if nil == listeningSound {
        session.listening = true
        send(
          session, SwiftSpeechToTextCallbackMethods.notifyStatus,
          arguments: SpeechToTextStatus.listening.rawValue)
      }
      sendBoolResult(true, result)
    } catch {
      onPlayEnd = nil
      os_log(
        "Error starting listen: %{PUBLIC}@", log: pluginLog, type: .error,
        error.localizedDescription)
      send(
        session, SwiftSpeechToTextCallbackMethods.notifyStatus,
        arguments: SpeechToTextStatus.notListening.rawValue)
      session.task?.cancel()
      stopCurrentListen(session)
      sendBoolResult(false, result)
      // ensure the not listening signal is sent in the error case
      let speechError = SpeechRecognitionError(errorMsg: "error_listen_failed", permanent: true)
      do {
        let errorResult = try jsonEncoder.encode(speechError)
        send(
          session, SwiftSpeechToTextCallbackMethods.notifyError,
          arguments: String(data: errorResult, encoding: .utf8))
        send(
          session, SwiftSpeechToTextCallbackMethods.notifyStatus,
          arguments: SpeechToTextStatus.doneNoResult.rawValue)
      } catch {
        os_log("Could not encode JSON", log: pluginLog, type: .error)
      }
    }
  }

  private func updateSoundLevel(_ session: ListenSession, buffer: AVAudioPCMBuffer) {
    guard
      let channelData = buffer.floatChannelData
    else {
      return
    }

    let channelDataValue = channelData.pointee
    let channelDataValueArray = stride(
      from: 0,
      to: Int(buffer.frameLength),
      by: buffer.stride
    ).map { channelDataValue[$0] }
    let frameLength = Float(buffer.frameLength)
    let rms = sqrt(channelDataValueArray.map { $0 * $0 }.reduce(0, +) / frameLength)
    let avgPower = 20 * log10(rms)
    send(session, SwiftSpeechToTextCallbackMethods.soundLevelChange, arguments: avgPower)
  }

  /// Build a list of localId:name with the current locale first
  private func locales(_ result: @escaping FlutterResult) {
    var localeNames = [String]()
    let locales = SFSpeechRecognizer.supportedLocales()
    var currentLocaleId = Locale.current.identifier
    if Locale.preferredLanguages.count > 0 {
      currentLocaleId = Locale.preferredLanguages[0]
    }
    if let idName = buildIdNameForLocale(forIdentifier: currentLocaleId) {
      localeNames.append(idName)
    }
    for locale in locales {
      if locale.identifier == currentLocaleId {
        continue
      }
      if let idName = buildIdNameForLocale(forIdentifier: locale.identifier) {
        localeNames.append(idName)
      }
    }
    DispatchQueue.main.async {
      result(localeNames)
    }
  }

  private func buildIdNameForLocale(forIdentifier: String) -> String? {
    var idName: String?
    if let name = Locale.current.localizedString(forIdentifier: forIdentifier) {
      let sanitizedName = name.replacingOccurrences(of: ":", with: " ")
      idName = "\(forIdentifier):\(sanitizedName)"
    }
    return idName
  }

  private func handleResult(
    _ session: ListenSession, _ transcriptions: [SFTranscription], isFinal: Bool, maybeFinal: Bool
  ) {
    if session.closed || session.finalSent {
      return
    }
    if !isFinal && !session.partialResults {
      return
    }
    session.finalSent = isFinal
    session.aggregateResults = session.aggregateResults.addResult(
      transcriptions, isFinal: isFinal, maybeFinal: maybeFinal)
    let speechInfo = session.aggregateResults.results
    do {
      let speechMsg = try jsonEncoder.encode(speechInfo)
      if let speechStr = String(data: speechMsg, encoding: .utf8) {
        // LinTin: không ghi nội dung nhận diện vào log hệ thống (bản gốc ghi speechStr ở dạng công khai).
        os_log("Encoded JSON result", log: pluginLog, type: .debug)
        send(session, SwiftSpeechToTextCallbackMethods.textRecognition, arguments: speechStr)
      }
    } catch {
      os_log("Could not encode JSON", log: pluginLog, type: .error)
    }
  }

  private func confidenceIn(_ transcription: SFTranscription) -> Decimal {
    guard transcription.segments.count > 0 else {
      return 0
    }
    var totalConfidence: Float = 0.0
    for segment in transcription.segments {
      totalConfidence += segment.confidence
    }
    let avgConfidence: Float = totalConfidence / Float(transcription.segments.count)
    let confidence: Float = (avgConfidence * 1000).rounded() / 1000
    return Decimal(string: String(describing: confidence))!
  }

  /// LinTin: gửi sự kiện của đúng lượt [session], kèm mã phiên mà bên gọi đã đưa lúc mở. Lượt đã hủy thì không gửi gì nữa.
  /// Bên gọi cũ không đưa mã phiên thì nhận y như bản gốc.
  private func send(
    _ session: ListenSession, _ method: SwiftSpeechToTextCallbackMethods, arguments: Any?
  ) {
    guard let token = session.token else {
      invokeFlutter(method, arguments: arguments)
      return
    }
    if session.closed {
      return
    }
    let tagged: [String: Any] = ["session": token, "data": arguments ?? NSNull()]
    invokeFlutter(method, arguments: tagged)
  }

  private func invokeFlutter(_ method: SwiftSpeechToTextCallbackMethods, arguments: Any?) {
    if method != SwiftSpeechToTextCallbackMethods.soundLevelChange {
      os_log("invokeFlutter %{PUBLIC}@", log: pluginLog, type: .debug, method.rawValue)
    }
    DispatchQueue.main.async {
      self.channel.invokeMethod(method.rawValue, arguments: arguments)
    }
  }

}

@available(iOS 10.0, macOS 10.15, *)
extension SpeechToTextPlugin: SFSpeechRecognizerDelegate {
  public func speechRecognizer(
    _ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool
  ) {
    let availability =
      available ? SpeechToTextStatus.available.rawValue : SpeechToTextStatus.unavailable.rawValue
    os_log("Availability changed: %{PUBLIC}@", log: pluginLog, type: .debug, availability)
    invokeFlutter(SwiftSpeechToTextCallbackMethods.notifyStatus, arguments: availability)
  }
}

// LinTin: báo cáo của tác vụ nhận diện, luôn kèm lượt đã tạo ra tác vụ đó. Chạy trên hàng đợi work.
@available(iOS 10.0, macOS 10.15, *)
extension SpeechToTextPlugin {
  fileprivate func taskNotListening(_ session: ListenSession, source: String, error: Error?) {
    reportError(source: source, error: error)
    send(
      session, SwiftSpeechToTextCallbackMethods.notifyStatus,
      arguments: SpeechToTextStatus.notListening.rawValue)
  }

  fileprivate func taskDidFinish(_ session: ListenSession, successfully: Bool, error: Error?) {
    reportError(source: "FinishSuccessfully", error: error)
    os_log("FinishSuccessfully", log: pluginLog, type: .debug)
    if !successfully {
      send(
        session, SwiftSpeechToTextCallbackMethods.notifyStatus,
        arguments: SpeechToTextStatus.doneNoResult.rawValue)
      if let err = error as NSError? {
        var errorMsg: String
        switch err.code {
        case 102:
          errorMsg = "error_assets_not_installed"
        case 201:
          errorMsg = "error_speech_recognizer_disabled"
        case 203:
          errorMsg = "error_retry"
        case 301:
          errorMsg = "error_request_cancelled"
        case 1100:
          errorMsg = "error_speech_recognizer_already_active"
        case 1101:
          errorMsg = "error_speech_recognizer_connection_invalidated"
        case 1107:
          errorMsg = "error_speech_recognizer_connection_interrupted"
        case 1110:
          errorMsg = "error_no_match"
        case 1700:
          errorMsg = "error_speech_recognizer_request_not_authorized"
        default:
          errorMsg = "error_unknown (\(err.code))"
        }
        let speechError = SpeechRecognitionError(errorMsg: errorMsg, permanent: true)
        do {
          let errorResult = try jsonEncoder.encode(speechError)
          send(
            session, SwiftSpeechToTextCallbackMethods.notifyError,
            arguments: String(data: errorResult, encoding: .utf8))
        } catch {
          os_log("Could not encode JSON", log: pluginLog, type: .error)
        }
      }
    }
    if session.holdsAudio && !session.stopping {
      session.stopping = true
      afterSound(successfully ? successSound : cancelSound) {
        self.stopCurrentListen(session)
      }
    }
  }

  fileprivate func taskDidHypothesize(
    _ session: ListenSession, _ transcription: SFTranscription, error: Error?
  ) {
    os_log("HypothesizeTranscription", log: pluginLog, type: .debug)
    reportError(source: "HypothesizeTranscription", error: error)
    handleResult(session, [transcription], isFinal: false, maybeFinal: false)
  }

  fileprivate func taskDidRecognize(
    _ session: ListenSession, _ recognitionResult: SFSpeechRecognitionResult, error: Error?
  ) {
    reportError(source: "FinishRecognition", error: error)
    os_log(
      "FinishRecognition %{PUBLIC}@", log: pluginLog, type: .debug,
      recognitionResult.isFinal.description)
    var pseudoFinal = false
    if #available(iOS 14.0, macOS 13.0, *) {
      pseudoFinal = recognitionResult.speechRecognitionMetadata != nil
    }
    handleResult(
      session, recognitionResult.transcriptions, isFinal: recognitionResult.isFinal,
      maybeFinal: pseudoFinal)
  }

  private func reportError(source: String, error: Error?) {
    if nil != error {
      os_log(
        "%{PUBLIC}@ with error: %{PUBLIC}@", log: pluginLog, type: .debug, source,
        error.debugDescription)
    }
  }
}

@available(iOS 10.0, macOS 10.15, *)
extension SpeechToTextPlugin: AVAudioPlayerDelegate {

  public func audioPlayerDidFinishPlaying(
    _ player: AVAudioPlayer,
    successfully flag: Bool
  ) {
    work.async {
      self.flushPlayEnd()
    }
  }
}

/// LinTin: một lượt nghe. Bản gốc dùng plugin làm delegate của mọi tác vụ và một bộ trạng thái chung, nên bản cuối, lỗi hoặc báo xong trễ
/// của lượt trước rơi vào lượt sau và còn tắt micro của lượt sau. Ở đây mỗi lượt là delegate của chính tác vụ của nó, giữ mã phiên,
/// micro và phần chữ riêng. Trừ các hàm delegate, chỉ đọc và sửa trên hàng đợi work của plugin.
@available(iOS 10.0, macOS 10.15, *)
private final class ListenSession: NSObject, SFSpeechRecognitionTaskDelegate {
  let token: String?
  let partialResults: Bool
  private weak var plugin: SpeechToTextPlugin?
  var request: SFSpeechAudioBufferRecognitionRequest?
  var task: SFSpeechRecognitionTask?
  var audioEngine: AVAudioEngine?
  var inputNode: AVAudioInputNode?
  var aggregateResults: SpeechResultAggregator = SpeechResultAggregator()
  /// Đang giữ micro và phiên âm thanh, chưa trả.
  var holdsAudio = false
  /// Đã báo "listening" và chưa ngừng thu.
  var listening = false
  /// Đang chờ âm báo dừng / hủy phát xong để trả micro.
  var stopping = false
  /// Đã hủy hoặc bị lượt khác thay: không còn quyền gửi kết quả.
  var closed = false
  var finalSent = false
  #if os(iOS)
    var rememberedAudioCategory: AVAudioSession.Category?
    var rememberedAudioCategoryOptions: AVAudioSession.CategoryOptions?
  #endif

  init(plugin: SpeechToTextPlugin, token: String?, partialResults: Bool) {
    self.plugin = plugin
    self.token = token
    self.partialResults = partialResults
    super.init()
  }

  private func report(_ run: @escaping (SpeechToTextPlugin) -> Void) {
    guard let plugin = plugin else { return }
    plugin.work.async {
      run(plugin)
    }
  }

  func speechRecognitionTaskFinishedReadingAudio(_ task: SFSpeechRecognitionTask) {
    let error = task.error
    report { $0.taskNotListening(self, source: "FinishedReadingAudio", error: error) }
  }

  func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask) {
    let error = task.error
    report { $0.taskNotListening(self, source: "TaskWasCancelled", error: error) }
  }

  func speechRecognitionTask(
    _ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool
  ) {
    let error = task.error
    report { $0.taskDidFinish(self, successfully: successfully, error: error) }
  }

  func speechRecognitionTask(
    _ task: SFSpeechRecognitionTask, didHypothesizeTranscription transcription: SFTranscription
  ) {
    let error = task.error
    report { $0.taskDidHypothesize(self, transcription, error: error) }
  }

  func speechRecognitionTask(
    _ task: SFSpeechRecognitionTask,
    didFinishRecognition recognitionResult: SFSpeechRecognitionResult
  ) {
    let error = task.error
    report { $0.taskDidRecognize(self, recognitionResult, error: error) }
  }
}

@available(iOS 10.0, macOS 10.15, *)
private class SpeechResultAggregator {
    private var speechTranscriptions: [SFTranscription]
    private var previousTranscriptions: [[SFTranscription]]
    private let isFinal: Bool
    private let interimFinal: Bool
    
    init() {
        speechTranscriptions = []
        previousTranscriptions = []
        isFinal = false
        interimFinal = false
    }
    
    init( withTranscriptions: [SFTranscription], final: Bool, maybeFinal: Bool) {
        speechTranscriptions = []
        speechTranscriptions.append( contentsOf: withTranscriptions)
        previousTranscriptions = []
        isFinal = final
        interimFinal = maybeFinal
    }
    
    init( withTranscriptions: [SFTranscription], existingTranscriptions: [[SFTranscription]], final: Bool, maybeFinal: Bool) {
        speechTranscriptions = []
        speechTranscriptions.append( contentsOf: withTranscriptions)
        previousTranscriptions = []
        previousTranscriptions.append(contentsOf: existingTranscriptions)
        isFinal = final
        interimFinal = maybeFinal
    }
    
    /// returns a new SpeechResultAggregator.
    /// If the existing aggregator has no content then return a new aggregator with just the
    /// new content. If the existing is not empty and keepPrevious is true then append the
    /// current transcription to the previous transcriptions and then return a new aggregator
    /// with that set of transcriptions and the new content.
    public func addResult( _ newResult: [SFTranscription], isFinal: Bool, maybeFinal: Bool ) -> SpeechResultAggregator {
        if isEmpty {
            return SpeechResultAggregator(withTranscriptions: newResult, final: isFinal, maybeFinal:  interimFinal)
        }
        if !maybeFinal && interimFinal {
            previousTranscriptions.append(speechTranscriptions)
        }
        return SpeechResultAggregator(withTranscriptions: newResult, existingTranscriptions: previousTranscriptions, final: isFinal, maybeFinal: maybeFinal)
    }
    
    public var isEmpty: Bool {
        get {
            speechTranscriptions.isEmpty
        }
    }
    
    public var hasPreviousTranscriptions: Bool {
        get {
            return !previousTranscriptions.isEmpty
        }
    }
    
    /// If there are previous transcriptions then generate a new transcription and insert it as
    /// the first entry in the returned results.
    /// This behaviour was created to handle an apparent bug in the iOS speech
    /// recognition API. When the speaker pauses for a few seconds the recognition
    /// engine discards the previous transcriptions and returns a transcription
    /// with just the words after the pause. This is a change in behaviour that
    /// happened some time in iOS 17 or 18. This class tries to simulate the previous
    /// behaviour of returning the complete transcription including the words before
    /// and after the pause.
    public var results: SpeechRecognitionResult {
        var speechWords: [SpeechRecognitionWords] = []
        if hasPreviousTranscriptions {
            var lowestConfidence: Decimal = 1.0
            var aggregatePhrase = ""
            var recognizedPhrases: [String] = []
            for previousTranscription in previousTranscriptions {
                if let transcription = previousTranscription.first {
                    recognizedPhrases.append(transcription.formattedString)
                    lowestConfidence = min( lowestConfidence, confidenceIn(transcription))
                    if aggregatePhrase.count > 0 && aggregatePhrase.last != " " {
                        aggregatePhrase += " "
                    }
                    aggregatePhrase += transcription.formattedString
                }
            }
            if let transcription = speechTranscriptions.first {
                recognizedPhrases.append(transcription.formattedString)
                lowestConfidence = min( lowestConfidence, confidenceIn(transcription))
                if aggregatePhrase.count > 0 && aggregatePhrase.last != " " {
                    aggregatePhrase += " "
                }
                aggregatePhrase += transcription.formattedString
            }
            speechWords.append(SpeechRecognitionWords(recognizedWords: aggregatePhrase, recognizedPhrases: recognizedPhrases, confidence: lowestConfidence))
        }
        for transcription in speechTranscriptions {
            let words: SpeechRecognitionWords = SpeechRecognitionWords(
                recognizedWords: transcription.formattedString, recognizedPhrases: nil, confidence: confidenceIn(transcription))
            speechWords.append(words)
        }
        return SpeechRecognitionResult(alternates: speechWords, resultType: isFinal ? ResultType.finalResult.rawValue : ResultType.partial.rawValue )

    }
    
    private func confidenceIn(_ transcription: SFTranscription) -> Decimal {
      guard transcription.segments.count > 0 else {
        return 0
      }
      var totalConfidence: Float = 0.0
      for segment in transcription.segments {
        totalConfidence += segment.confidence
      }
      let avgConfidence: Float = totalConfidence / Float(transcription.segments.count)
      let confidence: Float = (avgConfidence * 1000).rounded() / 1000
      return Decimal(string: String(describing: confidence))!
    }
}
