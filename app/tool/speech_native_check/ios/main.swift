// Chạy mã Swift THẬT của plugin với Speech / AVFoundation giả: sự kiện trễ của lượt A không được đụng tới lượt B (VO-03, VO-05).
import Foundation

final class Registrar: FlutterPluginRegistrar {
  var sounds = false
  func messenger() -> FlutterBinaryMessenger { Messenger() }
  func addMethodCallDelegate(_ d: SpeechToTextPlugin, channel: FlutterMethodChannel) {}
  func lookupKey(forAsset: String) -> String { "" }
}

var channel = FlutterMethodChannel(name: "", binaryMessenger: Messenger())
var plugin: SpeechToTextPlugin!
var failures = 0, checks = 0

func pump() { for _ in 0..<4 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.004)) } }
func call(_ m: String, _ args: [String: Any]? = nil) -> () -> Any? {
  var got: Any?
  plugin.handle(FlutterMethodCall(m, args as Any?)) { got = $0 }
  return { got }
}
func listen(_ token: String?) -> () -> Any? {
  var a: [String: Any] = [
    "partialResults": true, "onDevice": false, "listenMode": 1, "sampleRate": 0, "autoPunctuation": false, "enableHaptics": false, "localeId": "vi_VN",
  ]
  if let t = token { a["session"] = t }
  return call("listen", a)
}
/// Sự kiện đã gửi: "mã|loại|nội dung".
func events(_ token: String? = nil) -> [String] {
  channel.sent.compactMap { (m, a) in
    if let d = a as? [String: Any] {
      let t = d["session"] as! String
      if token != nil && t != token { return nil }
      return "\(t)|\(m)|\(d["data"]!)"
    }
    return token == nil ? "-|\(m)|\(a ?? "nil")" : nil
  }
}
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
  checks += 1
  if !ok { failures += 1; print("HỎNG dòng \(line): \(what)\n   \(events())") }
}
func has(_ token: String, _ part: String) -> Bool { events(token).contains { $0.contains(part) } }
func final(_ i: Int, _ s: String) { tasks[i].delegate?.speechRecognitionTask(tasks[i], didFinishRecognition: SFSpeechRecognitionResult(s, isFinal: true)) }
func partial(_ i: Int, _ s: String) { tasks[i].delegate?.speechRecognitionTask(tasks[i], didHypothesizeTranscription: SFTranscription(s)) }
func finish(_ i: Int, ok: Bool, code: Int = 0) {
  if !ok { tasks[i].error = NSError(domain: "kAFAssistantErrorDomain", code: code) }
  tasks[i].delegate?.speechRecognitionTask(tasks[i], didFinishSuccessfully: ok)
}
func readDone(_ i: Int) { tasks[i].delegate?.speechRecognitionTaskFinishedReadingAudio(tasks[i]) }
func wasCancelled(_ i: Int) { tasks[i].delegate?.speechRecognitionTaskWasCancelled(tasks[i]) }

func scenario(_ name: String, _ run: () -> Void) {
  channel = FlutterMethodChannel(name: "", binaryMessenger: Messenger())
  tasks = []; engines = []; logs = []
  AVAudioSession.shared.active = false
  AVAudioSession.shared.failActivate = false
  plugin = SpeechToTextPlugin(channel, registrar: Registrar())
  let ok = call("initialize"); pump()
  expect(ok() as? Bool == true, "initialize")
  let before = failures
  run()
  print(before == failures ? "đạt   \(name)" : "HỎNG  \(name)")
}
func micOfB() { expect(engines.count == 2 && engines[1].running && engines[1].inputNode.tapped && AVAudioSession.shared.active, "micro của B còn mở") }

scenario("A dừng, không bao giờ trả bản cuối; B chỉ trả bản cuối") {
  _ = listen("A"); pump(); _ = call("stop", ["session": "A"]); pump()
  let b = listen("B"); pump()
  expect(b() as? Bool == true, "B mở được dù A còn nợ kết quả")
  final(1, "ăn sáng 35 nghìn"); pump()
  expect(events("B").filter { $0.contains("ăn sáng 35 nghìn") && $0.contains("\"resultType\":2") }.count == 1, "đúng một bản cuối của B")
}
scenario("B có bản tạm, A trả bản cuối trễ, rồi B trả bản cuối") {
  _ = listen("A"); pump(); partial(0, "câu của A"); _ = call("stop", ["session": "A"]); pump()
  _ = listen("B"); pump(); partial(1, "cà phê"); pump()
  let n = channel.sent.count
  final(0, "câu của A đầy đủ"); finish(0, ok: true); pump()
  expect(channel.sent.count == n, "A không gửi thêm gì")
  final(1, "cà phê 20 nghìn"); pump()
  expect(!events("B").contains { $0.contains("câu của A") } && has("B", "cà phê 20 nghìn"), "B chỉ có nội dung của B")
  micOfB()
}
scenario("dừng A thì vẫn nhận bản cuối của chính A") {
  _ = listen("A"); pump(); _ = call("stop", ["session": "A"]); pump(); readDone(0); final(0, "câu của A"); finish(0, ok: true); pump()
  expect(has("A", "câu của A"), "bản cuối sau khi Dừng")
  expect(!AVAudioSession.shared.active && !engines[0].running, "đã trả micro")
}
scenario("A trả lỗi, báo hủy, báo xong khi B đang nghe") {
  _ = listen("A"); pump(); _ = call("cancel", ["session": "A"]); pump()
  _ = listen("B"); pump()
  let n = channel.sent.count
  readDone(0); wasCancelled(0); finish(0, ok: false, code: 301); finish(0, ok: false, code: 1110); pump()
  expect(channel.sent.count == n, "không sự kiện nào thoát ra")
  micOfB()
  finish(1, ok: false, code: 1700); pump()
  expect(has("B", "error_speech_recognizer_request_not_authorized"), "lỗi thật của B vẫn tới")
}
scenario("hủy A ngay khi đang mở, B mở liền: lệnh chạy đúng thứ tự, không đóng nhầm micro B") {
  let a = listen("A"), x = call("cancel", ["session": "A"]), b = listen("B"); pump()
  expect(a() as? Bool == true && x() as? Bool == true && b() as? Bool == true, "ba lệnh đều xong")
  expect(!engines[0].running && !engines[0].inputNode.tapped, "micro A đã đóng")
  micOfB()
  let late = call("cancel", ["session": "A"]), stop = call("stop", ["session": "A"]); pump()
  expect(late() as? Bool == false && stop() as? Bool == false, "lệnh trễ của A bị bỏ")
  micOfB()
}
scenario("bản cuối hai lần, bấm Dừng hai lần: một kết quả") {
  _ = listen("A"); pump(); _ = call("stop", ["session": "A"]); let again = call("stop", ["session": "A"]); pump()
  final(0, "một"); final(0, "một"); partial(0, "một hai"); pump()
  expect(events("A").filter { $0.contains("textRecognition") }.count == 1, "một kết quả")
  expect(again() as? Bool == false, "lần dừng thứ hai không làm gì")
}
scenario("A đang nghe thì không mở chồng") {
  _ = listen("A"); pump(); let b = listen("B"); pump()
  expect(b() as? Bool == false && tasks.count == 1, "từ chối B")
}
scenario("không mở được micro: báo lỗi của đúng lượt, trả phiên âm thanh, lượt sau mở được") {
  AVAudioSession.shared.failActivate = true
  let a = listen("A"); pump()
  expect(a() as? Bool == false && has("A", "error_listen_failed"), "lỗi mở micro")
  AVAudioSession.shared.failActivate = false
  let b = listen("B"); pump()
  expect(b() as? Bool == true && AVAudioSession.shared.active, "B mở được")
}
scenario("bên gọi cũ không đưa mã phiên: sự kiện dạng chuỗi như bản gốc") {
  _ = listen(nil); pump(); partial(0, "xin chào"); _ = call("stop"); pump(); final(0, "xin chào"); finish(0, ok: true); pump()
  let all = events()
  expect(all.allSatisfy { $0.hasPrefix("-|") } && all.contains("-|notifyStatus|listening") && all.contains("-|notifyStatus|done"), "không gắn mã")
}
scenario("log không có nội dung nhận diện (VO-04)") {
  _ = listen("A"); pump(); partial(0, "DAUHIEU bí mật"); final(0, "DAUHIEU bí mật"); finish(0, ok: false, code: 203); pump()
  expect(logs.contains { $0.contains("Encoded JSON result") }, "dòng mốc có hoạt động")
  expect(!logs.contains { $0.contains("DAUHIEU") }, "không có lời nói trong log")
}
print("\(checks) phép kiểm, \(failures) hỏng")
exit(failures == 0 ? 0 : 1)
