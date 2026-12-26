import 'dart:convert';

import '../local_store.dart';
import '../session.dart';
import 'quick_entry_repo.dart';

/// Khung của màn Nhập nhanh.
enum QuickSheetMode {
  auto('Tự động', 'Tổng quan mở toàn màn hình; nút +, Giao dịch, form và widget mở bảng gọn'),
  compact('Bảng gọn', 'Bảng trượt ở nửa dưới, kéo lên để mở toàn màn hình'),
  full('Toàn màn hình', 'Luôn mở toàn màn hình');

  const QuickSheetMode(this.label, this.hint);
  final String label, hint;
}

/// Tuỳ chỉnh Nhập nhanh và giọng nói của MỘT chủ (tài khoản hoặc khách). Bất biến: màn cài đặt sửa trên bản nháp, bấm Lưu mới ghi.
///
/// Micro ở Tổng quan, Giao dịch và form mặc định hiện; nút + mặc định như cũ. Hiện nút không có nghĩa là nghe: luôn cần một lần chạm.
/// Hai công tắc widget mặc định bật vì widget chỉ có nút nói khi người dùng tự đặt nút đó.
class QuickPrefs {
  const QuickPrefs({
    this.voice = true,
    this.voiceButton = true,
    this.voiceHome = true,
    this.voiceTx = true,
    this.voiceForm = true,
    this.voiceWidgetHome = true,
    this.voiceWidgetLock = true,
    this.fabQuick = false,
    this.fabHold = false,
    this.fabSwipe = false,
    this.holdToTalk = false,
    this.haptics = true,
    this.autoKeyboard = true,
    this.swipeRemove = true,
    this.groupSegments = true,
    this.sheet = QuickSheetMode.auto,
    this.autoStop = true,
    this.silenceMs = 1500,
    this.preview = true,
    this.loop = false,
    this.commands = true,
  });

  /// Công tắc tổng của giọng nói: tắt thì mọi lối nói đều tắt, kể cả widget chưa kịp làm mới.
  final bool voice;

  /// Nút micro: trong Nhập nhanh, ở Tổng quan, ở danh sách và lịch giao dịch, trong form tạo giao dịch.
  final bool voiceButton, voiceHome, voiceTx, voiceForm;

  /// Nút "Nói để nhập" trên widget màn hình chính / màn hình khoá.
  final bool voiceWidgetHome, voiceWidgetLock;

  /// Nút +: chạm mở Nhập nhanh (thay cho form), giữ để nói, vuốt lên mở danh sách cách nhập.
  final bool fabQuick, fabHold, fabSwipe;

  /// Nút micro nhận thêm thao tác giữ để nói (chạm để nói luôn dùng được).
  final bool holdToTalk;
  final bool haptics, autoKeyboard;

  /// Vuốt trái để bỏ dòng (nút × luôn có), nhóm dòng theo lượt nói.
  final bool swipeRemove, groupSegments;
  final QuickSheetMode sheet;

  /// Tự dừng khi ngừng nói đủ [silenceMs]. Tắt: chỉ còn nút Dừng và cơ chế kết thúc của máy.
  final bool autoStop;
  final int silenceMs;
  static const silences = {1000: 'Nhanh · 1 giây', 1500: 'Vừa · 1,5 giây', 2500: 'Chậm · 2,5 giây'};
  Duration? get silence => autoStop ? Duration(milliseconds: silenceMs) : null;

  /// Hiện khoản tạm tính ngay lúc nói / nghe nhiều câu liền trong Nhập nhanh / hiểu lệnh sửa nháp bằng lời.
  final bool preview, loop, commands;

  /// Các công tắc lưu chung một khoá; ba công tắc của đợt 1B giữ khoá cũ.
  Map<String, bool> get _flags => {
    'voiceTx': voiceTx,
    'voiceForm': voiceForm,
    'voiceWidgetHome': voiceWidgetHome,
    'voiceWidgetLock': voiceWidgetLock,
    'fabQuick': fabQuick,
    'fabHold': fabHold,
    'fabSwipe': fabSwipe,
    'holdToTalk': holdToTalk,
    'haptics': haptics,
    'autoKeyboard': autoKeyboard,
    'swipeRemove': swipeRemove,
    'groupSegments': groupSegments,
    'autoStop': autoStop,
    'preview': preview,
    'loop': loop,
    'commands': commands,
  };

  /// Hai nút micro mà bản cũ mặc định ẩn. Luôn ghi rõ giá trị để phân biệt "đã tắt" với "chưa chọn".
  static const _explicit = {'voiceTx', 'voiceForm'};

  static QuickPrefs load(QuickEntryRepo r) {
    final m = r.prefsJson(), old = r.oldPrefs;
    const d = QuickPrefs();
    bool on(String k) => m[k] is bool ? m[k] as bool : d._flags[k]! && !(old && _explicit.contains(k));
    return QuickPrefs(
      voice: r.voice,
      voiceButton: r.voiceButton,
      voiceHome: r.voiceHome,
      voiceTx: on('voiceTx'),
      voiceForm: on('voiceForm'),
      voiceWidgetHome: on('voiceWidgetHome'),
      voiceWidgetLock: on('voiceWidgetLock'),
      fabQuick: on('fabQuick'),
      fabHold: on('fabHold'),
      fabSwipe: on('fabSwipe'),
      holdToTalk: on('holdToTalk'),
      haptics: on('haptics'),
      autoKeyboard: on('autoKeyboard'),
      swipeRemove: on('swipeRemove'),
      groupSegments: on('groupSegments'),
      sheet: QuickSheetMode.values.asNameMap()[m['sheet']] ?? d.sheet,
      autoStop: on('autoStop'),
      silenceMs: silences.containsKey(m['silenceMs']) ? m['silenceMs'] as int : d.silenceMs,
      preview: on('preview'),
      loop: on('loop'),
      commands: on('commands'),
    );
  }

  static QuickPrefs of(LocalStore s, String? userId) => load(QuickEntryRepo(s, QuickEntryRepo.ownerOf(userId)));

  void save(QuickEntryRepo r) {
    const d = QuickPrefs();
    final m = <String, dynamic>{
      'v': 2,
      for (final e in _flags.entries)
        if (_explicit.contains(e.key) || e.value != d._flags[e.key]) e.key: e.value,
      if (sheet != d.sheet) 'sheet': sheet.name,
      if (silenceMs != d.silenceMs) 'silenceMs': silenceMs,
    };
    r
      ..voice = voice
      ..voiceButton = voiceButton
      ..voiceHome = voiceHome;
    r.store.setMeta(r.prefsKey, jsonEncode(m));
  }

  /// Đổi nhanh "Nói liên tục" ngay trong Nhập nhanh, không chốt hộ các lựa chọn khác.
  static void setLoop(QuickEntryRepo r, bool on) {
    final m = r.prefsJson();
    r.store.setMeta(r.prefsKey, jsonEncode({if (m.isEmpty) 'v': 2, ...m, 'loop': on}));
  }

  /// Hiện micro ở cả ba nơi nhập giao dịch (người dùng bấm Bật ở lời gợi ý).
  QuickPrefs get withMics => copyWith(voiceHome: true, voiceTx: true, voiceForm: true);

  /// "Ưu tiên nhập nhanh": đổi cả chạm và giữ của nút + trong một lần.
  QuickPrefs preferQuick(bool on) => copyWith(fabQuick: on, fabHold: on);
  bool get prefersQuick => fabQuick && fabHold;

  QuickPrefs copyWith({
    bool? voice,
    bool? voiceButton,
    bool? voiceHome,
    bool? voiceTx,
    bool? voiceForm,
    bool? voiceWidgetHome,
    bool? voiceWidgetLock,
    bool? fabQuick,
    bool? fabHold,
    bool? fabSwipe,
    bool? holdToTalk,
    bool? haptics,
    bool? autoKeyboard,
    bool? swipeRemove,
    bool? groupSegments,
    QuickSheetMode? sheet,
    bool? autoStop,
    int? silenceMs,
    bool? preview,
    bool? loop,
    bool? commands,
  }) => QuickPrefs(
    voice: voice ?? this.voice,
    voiceButton: voiceButton ?? this.voiceButton,
    voiceHome: voiceHome ?? this.voiceHome,
    voiceTx: voiceTx ?? this.voiceTx,
    voiceForm: voiceForm ?? this.voiceForm,
    voiceWidgetHome: voiceWidgetHome ?? this.voiceWidgetHome,
    voiceWidgetLock: voiceWidgetLock ?? this.voiceWidgetLock,
    fabQuick: fabQuick ?? this.fabQuick,
    fabHold: fabHold ?? this.fabHold,
    fabSwipe: fabSwipe ?? this.fabSwipe,
    holdToTalk: holdToTalk ?? this.holdToTalk,
    haptics: haptics ?? this.haptics,
    autoKeyboard: autoKeyboard ?? this.autoKeyboard,
    swipeRemove: swipeRemove ?? this.swipeRemove,
    groupSegments: groupSegments ?? this.groupSegments,
    sheet: sheet ?? this.sheet,
    autoStop: autoStop ?? this.autoStop,
    silenceMs: silenceMs ?? this.silenceMs,
    preview: preview ?? this.preview,
    loop: loop ?? this.loop,
    commands: commands ?? this.commands,
  );

  Object get _sig => (voice, voiceButton, voiceHome, _flags.values.join(), sheet, silenceMs);
  @override
  bool operator ==(Object other) => other is QuickPrefs && other._sig == _sig;
  @override
  int get hashCode => _sig.hashCode;
}

/// Cách mở màn Nhập nhanh.
enum QuickEntryMode {
  /// Mở thường: bàn phím chỉ tự bật khi nháp trống.
  normal,

  /// "Gõ nhanh": con trỏ vào ô gõ, bàn phím bật.
  text,

  /// "Nói để nhập" từ widget: mở thẳng bảng nói với nút micro lớn, CHƯA nghe. Widget chỉ gửi được một URL, mà URL thì ứng dụng khác
  /// cũng gọi được, nên phải có một chạm trong app mới bật micro.
  voiceReady,

  /// Người dùng vừa bấm micro TRONG app: nghe ngay một lượt.
  listen,

  /// Như [text], kèm lời báo giọng nói đang tắt (widget cũ còn nút nói).
  voiceOff,
}

/// Quyền dùng nút Nhập nhanh trên widget. Một nguồn cho cả dữ liệu gửi ra widget lẫn lúc mở app (widget có thể chưa kịp làm mới).
class QuickWidgetGate {
  const QuickWidgetGate._(this.text, this.voiceHome, this.voiceLock);
  final bool text, voiceHome, voiceLock;

  factory QuickWidgetGate.of(LocalStore s, Session session) {
    final on = QuickEntryRepo.enabled(s) && session.can(Perm.giaoDich);
    final p = QuickPrefs.of(s, session.userId);
    return QuickWidgetGate._(on, on && p.voice && p.voiceWidgetHome, on && p.voice && p.voiceWidgetLock);
  }

  /// Thao tác phải bỏ khỏi widget màn hình chính / màn hình khoá.
  Set<String> get homeOff => {if (!text) 'quickText', if (!voiceHome) 'quickVoice'};
  Set<String> get lockOff => {if (!text) 'quickText', if (!voiceLock) 'quickVoice'};

  /// Cách mở cho thao tác [id] (null = không phải thao tác Nhập nhanh). URL không cho biết widget nằm ở đâu, nên chỉ chặn nói khi cả hai
  /// nơi đều tắt.
  QuickEntryMode? modeFor(String id) => switch (id) {
    'quickText' => QuickEntryMode.text,
    'quickVoice' => voiceHome || voiceLock ? QuickEntryMode.voiceReady : QuickEntryMode.voiceOff,
    _ => null,
  };
}
