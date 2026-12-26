import 'dart:convert';

import '../local_store.dart';
import 'entry_draft.dart';
import 'quick_parser.dart';

/// Lưu trên máy cho Nhập nhanh, tách riêng theo tài khoản ([owner] = id người dùng hoặc "guest"). Đăng xuất thì kho meta bị xoá sạch.
/// Không ghi nhật ký nội dung; bản hỏng → coi như không có.
class QuickEntryRepo {
  const QuickEntryRepo(this.store, this.owner);
  final LocalStore store;
  final String owner;

  static String ownerOf(String? userId) => userId ?? 'guest';

  /// Công tắc chức năng (theo máy). Tắt: ẩn lối vào; giao dịch đã ghi và bản nháp vẫn giữ nguyên.
  static bool enabled(LocalStore s) => s.meta('quickEntry') != 'off';
  static void setEnabled(LocalStore s, bool v) => s.setMeta('quickEntry', v ? null : 'off');

  // Giọng nói (1B): theo tài khoản, khách tách riêng. Mặc định: bật, có nút trong màn Nhập nhanh và trên thẻ ở Tổng quan.
  String get _voiceKey => 'quickEntry.voice.$owner';
  String get _voiceButtonKey => 'quickEntry.voiceButton.$owner';
  String get _voiceHomeKey => 'quickEntry.voiceHome.$owner';
  String get _voiceIntroKey => 'quickEntry.voiceIntro.$owner';

  bool get voice => store.meta(_voiceKey) != 'off';
  set voice(bool v) => store.setMeta(_voiceKey, v ? null : 'off');

  /// Nút micro trong màn Nhập nhanh.
  bool get voiceButton => store.meta(_voiceButtonKey) != 'off';
  set voiceButton(bool v) => store.setMeta(_voiceButtonKey, v ? null : 'off');

  /// Nút micro trên thẻ Nhập nhanh ở Tổng quan. Chưa chọn thì hiện, trừ khi bản cũ đã lưu cài đặt lúc nút còn mặc định ẩn
  /// ([oldPrefs]): không biết người dùng có ý tắt hay không nên giữ như họ đang thấy.
  bool get voiceHome => switch (store.meta(_voiceHomeKey)) {
    'on' => true,
    'off' => false,
    _ => !oldPrefs,
  };
  set voiceHome(bool v) => store.setMeta(_voiceHomeKey, v ? 'on' : 'off');

  /// Cài đặt Quick Entry 2.0 đã lưu trên máy (trống = chưa lưu lần nào, hoặc bản hỏng).
  Map<String, dynamic> prefsJson() {
    try {
      return (jsonDecode(store.meta(prefsKey) ?? '{}') as Map).cast<String, dynamic>();
    } catch (_) {
      return const {};
    }
  }

  /// Cài đặt do bản trước Voice 3.0 ghi: chỉ ghi giá trị khác mặc định, nên "không có khoá" lẫn giữa chưa chọn và đã tắt.
  bool get oldPrefs => switch (prefsJson()) {
    final m => m.isNotEmpty && m['v'] == null,
  };

  String get _micHintKey => 'quickEntry.micHint.$owner';

  /// Gợi ý "Hiện micro khi nhập giao dịch": chỉ khi không rõ người dùng đã tắt micro trong form hay chưa, và chỉ hỏi một lần.
  bool get micHint => oldPrefs && prefsJson()['voiceForm'] == null && store.meta(_micHintKey) == null;
  void markMicHintSeen() => store.setMeta(_micHintKey, 'seen');

  /// Đã xem giải thích về micro và dịch vụ nhận diện của hệ điều hành.
  bool get voiceIntroSeen => store.meta(_voiceIntroKey) == 'seen';
  void markVoiceIntroSeen() => store.setMeta(_voiceIntroKey, 'seen');

  /// Các tuỳ chỉnh của Quick Entry 2.0 (xem QuickPrefs).
  String get prefsKey => 'quickEntry.prefs.$owner';

  String get _draftKey => 'quickEntry.draft.$owner';
  String get _lastKey => 'quickEntry.last.$owner';
  String get _rulesKey => 'quickEntry.rules.$owner';
  String get _partsKey => 'quickEntry.parts.$owner';

  EntryDraft? _read(String key) {
    final raw = store.meta(key);
    if (raw == null) return null;
    try {
      return EntryDraft.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  EntryDraft? draft() => _read(_draftKey);
  void saveDraft(EntryDraft d) => store.setMeta(_draftKey, d.isEmpty ? null : jsonEncode(d.toJson()));

  /// Như [saveDraft] nhưng chờ ghi đĩa thật — gọi trước khi ghi khoản đầu tiên. false = chưa lưu được nháp.
  Future<bool> saveDraftDurable(EntryDraft d) => store.setMetaDurable(_draftKey, d.isEmpty ? null : jsonEncode(d.toJson()));
  void clearDraft() => store.setMeta(_draftKey, null);

  /// Số khoản còn dở của bản nháp (để nhắc ở Tổng quan).
  int pendingCount() => draft()?.pending.length ?? 0;

  /// Các dòng đã ghi của lượt gần nhất — để đối soát sau đồng bộ (và đưa lại vào nháp khoản bị máy chủ từ chối).
  EntryDraft? last() => _read(_lastKey);
  void saveLast(EntryDraft? d) => store.setMeta(_lastKey, d == null || d.lines.isEmpty ? null : jsonEncode(d.toJson()));

  /// Như [saveLast] nhưng chờ ghi đĩa thật — chỉ dọn nháp sau khi biên nhận đã nằm trên đĩa.
  Future<bool> saveLastDurable(EntryDraft d) => store.setMetaDurable(_lastKey, d.lines.isEmpty ? null : jsonEncode(d.toJson()));

  /// Ghi dấu xoá tối thiểu (chỉ ID) cho các khoản của lượt gần nhất mà người dùng đã xoá: kho có bỏ bản ghi xoá mềm (máy chủ
  /// từ chối, dọn dữ liệu) thì vẫn không đề nghị tạo lại khoản đó.
  void markDeleted(Iterable<String> ids) {
    final last = this.last();
    if (last == null) return;
    final add = {
      for (final id in ids)
        if (!last.deletedIds.contains(id) && last.lines.any((l) => l.id == id)) id,
    };
    if (add.isEmpty) return;
    last.deletedIds.addAll(add);
    saveLast(last);
  }

  /// Nối vào [LocalStore.onDeletedDropped]: giao dịch đã xoá sắp bị bỏ khỏi máy → dấu xoá vào biên nhận của tài khoản đang dùng.
  static void Function(String entity, String id) deletionHook(LocalStore s, String? Function() userId) => (entity, id) {
    if (entity == E.transactions) QuickEntryRepo(s, ownerOf(userId())).markDeleted([id]);
  };

  Map<String, String> rules() {
    try {
      return (jsonDecode(store.meta(_rulesKey) ?? '{}') as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  static const maxRules = 200;

  /// Nhớ "cụm từ → danh mục" — chỉ gọi khi người dùng chủ động bật.
  void remember(String note, String categoryId) {
    final key = ruleKey(note);
    if (key.isEmpty) return;
    final all = rules()
      ..remove(key)
      ..[key] = categoryId;
    while (all.length > maxRules) {
      all.remove(all.keys.first);
    }
    store.setMeta(_rulesKey, jsonEncode(all));
  }

  void forget(String key) {
    final all = rules()..remove(key);
    store.setMeta(_rulesKey, all.isEmpty ? null : jsonEncode(all));
  }

  void forgetAll() => store.setMeta(_rulesKey, null);

  /// Giờ đề xuất cho từng buổi (phút từ 0h).
  Map<DayPart, int> partMinutes() {
    final out = {for (final p in DayPart.values) p: p.defaultMinutes};
    try {
      final m = jsonDecode(store.meta(_partsKey) ?? '{}') as Map;
      for (final p in DayPart.values) {
        if (m[p.name] case final int v when v >= 0 && v < 1440) out[p] = v;
      }
    } catch (_) {}
    return out;
  }

  void setPartMinutes(DayPart p, int minutes) => store.setMeta(
    _partsKey,
    jsonEncode({
      for (final e in ({...partMinutes(), p: minutes}).entries) e.key.name: e.value,
    }),
  );
}
