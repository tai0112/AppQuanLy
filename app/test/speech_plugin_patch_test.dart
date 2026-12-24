// Nội dung nhận diện giọng nói không được ghi vào log hệ thống (VO-04). Kiểm trên MÃ NGUỒN plugin mà app thật sự dựng.
// Không thay được việc xem log của bản Debug / Release trên iPhone: xem docs/quick-entry/HANDOVER.md.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory plugin;
  setUpAll(() {
    final cfg = File('.dart_tool/package_config.json').absolute;
    final all = ((jsonDecode(cfg.readAsStringSync()) as Map)['packages'] as List).cast<Map<String, dynamic>>();
    final root = all.firstWhere((p) => p['name'] == 'speech_to_text')['rootUri'] as String;
    plugin = Directory.fromUri(cfg.uri.resolve(root.endsWith('/') ? root : '$root/'));
  });

  String read(String path) => File.fromUri(plugin.uri.resolve(path)).readAsStringSync();
  const swift = 'darwin/speech_to_text/Sources/speech_to_text/SpeechToTextPlugin.swift';
  const kotlin = 'android/src/main/kotlin/com/csdcorp/speech_to_text/SpeechToTextPlugin.kt';

  /// Trọn các lời gọi [name](…), kể cả khi xuống dòng.
  Iterable<String> calls(String src, String name) sync* {
    for (final m in RegExp('\\b${RegExp.escape(name)}\\(').allMatches(src)) {
      var depth = 0;
      for (var i = m.end - 1; i < src.length; i++) {
        if (src[i] == '(') depth++;
        if (src[i] == ')' && --depth == 0) {
          yield src.substring(m.start, i + 1).replaceAll(RegExp(r'\s+'), ' ');
          break;
        }
      }
    }
  }

  test('app dựng từ bản sao có vá, đúng phiên bản đã đối chiếu', () {
    expect(plugin.absolute.path, startsWith(Directory('third_party/speech_to_text').absolute.path));
    expect(read('pubspec.yaml'), contains('\nversion: 7.5.0\n'));
  });

  test('iOS: mọi os_log chỉ mang chuỗi cố định hoặc giá trị không phải lời nói', () {
    final logs = calls(read(swift), 'os_log').toList();
    expect(logs.length, greaterThan(20), reason: 'đọc được đủ các dòng log');
    // Mỗi dòng có tham số phải nằm trong danh sách đã đọc từng dòng: thêm dòng mới thì phải xem lại.
    final args = {
      for (final l in logs)
        if (l.contains('%')) l.replaceFirst(RegExp(r'^.*type: \.\w+, '), '').replaceFirst(RegExp(r'\)$'), ''),
    };
    expect(args, {
      'call.method',
      'error.localizedDescription',
      'method.rawValue',
      'availability',
      'recognitionResult.isFinal.description',
      'source, error.debugDescription',
    });
    expect(read(swift), isNot(contains(RegExp(r'\b(print|NSLog|debugPrint|dump)\('))));
  });

  test('Android: không dòng log nào mang nội dung nhận diện; log chi tiết đang tắt', () {
    final src = read(kotlin);
    for (final l in [...calls(src, 'debugLog'), ...calls(src, 'Log.d'), ...calls(src, 'Log.e')]) {
      expect(l, isNot(contains(RegExp('userSaid|speechResult|speechWords|jsonResult|speechBundle'))), reason: l);
    }
    expect(File('lib/data/quick_entry/speech_engine_device.dart').readAsStringSync(), isNot(contains('debugLogging')));
  });

  test('Dart: lớp bọc, kênh có mã phiên và lượt nói không ghi log gì', () {
    final mine = [
      read('lib/session_method_channel.dart'),
      for (final f in ['speech_engine_device', 'voice_input']) File('lib/data/quick_entry/$f.dart').readAsStringSync(),
    ];
    for (final src in [...mine, read('lib/speech_to_text.dart')]) {
      final code = src.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');
      expect(code, isNot(contains(RegExp(r'\b(print|debugPrint|log)\('))));
    }
  });

  // Hành vi được chạy thật ở ListenSessionTest.kt (Android), tool/speech_native_check (iOS) và speech_engine_sessions_test.dart;
  // ở đây chỉ chặn việc chép đè bản gốc lên bản vá.
  test('mỗi lượt nghe có listener / delegate riêng mang mã phiên, không dùng chung plugin', () {
    final kt = read(kotlin), sw = read(swift);
    expect(kt, contains('inner class ListenSession(val token: String?'));
    expect(kt, isNot(contains('setRecognitionListener(this')));
    expect(kt, contains('mapOf("session" to token, "data" to data)'));
    expect(sw, contains('class ListenSession: NSObject, SFSpeechRecognitionTaskDelegate'));
    expect(sw, contains('recognitionTask(with: currentRequest, delegate: session)'));
    expect(read('lib/speech_to_text.dart'), contains('SessionMethodChannel.install()'));
  });
}
