// Widget "Nói để nhập" / "Gõ nhanh": hợp đồng giữa Dart và Swift, và đường mở app. Chỉ so mã nguồn và logic Dart: KHÔNG chứng minh widget iOS
// dựng được hay chạy được trên iPhone.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_launch.dart';

void main() {
  final swift = File('ios/LHTWidget/LHTWidget.swift').readAsStringSync();
  String block(String start, String end) {
    final a = swift.indexOf(start);
    expect(a, greaterThan(0), reason: start);
    return swift.substring(a, swift.indexOf(end, a));
  }

  test('"Thao tác chính" của iOS 17: đúng ID và nhãn của Dart, mặc định theo cấu hình', () {
    final e = block('enum WidgetPrimaryChoice', 'struct SelectWidgetConfigIntent');
    final cases = RegExp(r'case byConfig, ([^\n]+)').firstMatch(e)!.group(1)!.split(',').map((x) => x.trim()).toList();
    expect(cases, WidgetActions.lockIds);
    final labels = {for (final m in RegExp(r'\.(\w+): "([^"]+)"').allMatches(e)) m.group(1)!: m.group(2)!};
    for (final id in cases) {
      expect(labels[id], WidgetActions.byId(id)!.label, reason: id);
    }
    expect(labels['byConfig'], 'Theo cấu hình');
    expect(block('struct SelectWidgetConfigIntent', 'struct LHTIntentProvider'), contains('default: .byConfig'));
  });

  test('thao tác riêng chỉ nằm trong entry của widget đó, không ghi App Group; mọi lối đi qua danh sách bị tắt', () {
    final p = block('struct LHTIntentProvider', '@main');
    expect(p, contains('e.primaryOverride = configuration.primary.action'));
    expect(RegExp(r'UserDefaults|\.set\(').hasMatch(p), isFalse);
    expect(swift, contains('guard let a = entry.primaryOverride, enabled(a) else { return nil }'));
    expect(swift, contains('entry.lockDisabledActions : entry.disabledActions'));
  });

  test('extension không nghe, không xin micro', () {
    expect(RegExp(r'import (Speech|AVFoundation|AVFAudio)|AVAudio|SFSpeech').hasMatch(swift), isFalse);
    final plist = File('ios/LHTWidget/Info.plist').readAsStringSync();
    expect(plist.contains('NSMicrophoneUsageDescription') || plist.contains('NSSpeechRecognitionUsageDescription'), isFalse);
  });

  group('một lần bấm tới hai đường (mở đầu + đang chạy)', () {
    WidgetLaunchHandler handler(List<String> opened, {String? Function()? account, Future<void> Function()? ready}) => WidgetLaunchHandler(
      ready: ready ?? () async {},
      account: account,
      open: (i, t) async {
        opened.add('${i.action.id} ${t.route} ${t.extra!['mode']}');
        return true;
      },
      trace: (_, _, _) {},
    );

    test('chỉ mở một lần; thao tác khác thì mở tiếp', () async {
      final opened = <String>[];
      final h = handler(opened);
      final voice = WidgetActions.uriFor('quickVoice'), text = WidgetActions.uriFor('quickText');
      await Future.wait([h.handle(voice, source: 'initial'), h.handle(voice)]);
      await h.handle(voice);
      await h.handle(text);
      expect(opened, ['quickVoice /tx/quick voiceReady', 'quickText /tx/quick text']);
    });

    test('đổi tài khoản trong lúc chờ mở app: bỏ, không mở vào nháp người khác', () async {
      final opened = <String>[];
      var user = 'a';
      final h = handler(opened, account: () => user, ready: () async => user = 'b');
      expect(await h.handle(WidgetActions.uriFor('quickVoice')), isFalse);
      expect(opened, isEmpty);
    });

    test('URL gần giống nhưng không đúng thì bị từ chối', () {
      for (final s in ['lhtmoney://tx/quick-voice/start', 'https://tx/quick-voice?homeWidget', 'lhtmoney://tx/quick?listen=1&homeWidget']) {
        expect(WidgetActions.parse(Uri.parse(s)), isNull, reason: s);
      }
    });
  });
}
