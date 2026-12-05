// Cài đặt trải nghiệm: giảm chuyển động (cài đặt app hoặc hệ điều hành) và rung phản hồi — lưu theo máy, mặc định giữ như cũ.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/motion.dart';
import 'package:lht_money/core/ui.dart';
import 'package:lht_money/data/local_store.dart';

void main() {
  late LocalStore store;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_motion');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    Motion.load(store);
  });
  tearDown(() {
    Motion.reducedSetting.value = false;
    Motion.system = false;
    Haptic.enabled = true;
  });

  test('mặc định: đầy đủ hiệu ứng, có rung', () {
    expect(Motion.reduced, isFalse);
    expect(Haptic.enabled, isTrue);
  });

  test('lưu theo máy và nạp lại khi mở app', () {
    Motion.setReduced(store, true);
    Motion.setHaptics(store, false);
    Motion.reducedSetting.value = false;
    Haptic.enabled = true;
    Motion.load(store);
    expect(Motion.reduced, isTrue);
    expect(Haptic.enabled, isFalse);
  });

  test('hệ điều hành bật giảm chuyển động → luôn giảm', () {
    Motion.system = true;
    expect(Motion.reduced, isTrue);
  });

  testWidgets('tắt rung: không gọi rung của hệ thống', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method.startsWith('HapticFeedback')) calls.add(c.method);
      return null;
    });
    await Haptic.selectionClick();
    expect(calls, hasLength(1));
    Haptic.enabled = false;
    await Haptic.selectionClick();
    await Haptic.mediumImpact();
    expect(calls, hasLength(1));
  });

  testWidgets('giảm chuyển động: hiệu ứng xuất hiện hiện ngay trạng thái cuối; số đổi ngay', (t) async {
    Motion.reducedSetting.value = true;
    await t.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            const Text('A').fx().fadeIn(duration: 600.ms),
            CountText(values: const [100], text: (v) => v[0].toStringAsFixed(0)),
          ],
        ),
      ),
    );
    await t.pump();
    final a = t.widget<Animate>(find.byType(Animate));
    expect(a.autoPlay, isFalse);
    expect(a.value, 1);
    await t.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            const Text('A').fx().fadeIn(duration: 600.ms),
            CountText(values: const [500], text: (v) => v[0].toStringAsFixed(0)),
          ],
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 16));
    expect(find.text('500'), findsOneWidget, reason: 'không đếm dần khi giảm chuyển động');
  });
}
