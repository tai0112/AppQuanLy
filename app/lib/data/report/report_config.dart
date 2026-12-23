// Cấu hình báo cáo theo chủ sở hữu (tài khoản / khách): bố cục khối, bộ lọc đã lưu, phân loại chi phí, quỹ dự phòng,
// cảnh báo đã bỏ qua. Lưu trên máy (meta), có phiên bản, GIỮ khoá lạ khi bản cũ đọc cấu hình của bản mới. Không tải lên.
import 'dart:convert';

import '../local_store.dart';
import 'report_engine.dart';

/// Một khối báo cáo có id ổn định. [tab]: 0 Tổng quan, 1 Danh mục, 2 Dòng tiền, 3 Tài khoản.
class ReportBlock {
  const ReportBlock(this.id, this.tab, this.title, {this.byDefault = true});
  final String id;
  final int tab;
  final String title;
  final bool byDefault;
}

/// Đăng ký khối duy nhất — mọi khối báo cáo đều có ở đây (không có khối "ẩn khỏi cấu hình").
class ReportBlocks {
  static const all = <ReportBlock>[
    ReportBlock('kpi', 0, 'Chỉ số chính'),
    ReportBlock('trend', 0, 'Xu hướng thu chi'),
    ReportBlock('mix', 0, 'Cơ cấu chi'),
    ReportBlock('insights', 0, 'Nhận xét nhanh'),
    ReportBlock('health', 0, 'Sức khỏe tài chính'),
    ReportBlock('wrapped', 0, 'Tổng kết kỳ'),
    ReportBlock('spendmap', 0, 'Lối tắt bản đồ chi tiêu', byDefault: false),
    ReportBlock('categories', 1, 'Cơ cấu danh mục'),
    ReportBlock('changes', 1, 'So sánh danh mục'),
    ReportBlock('drivers', 1, 'Nguyên nhân tăng giảm'),
    ReportBlock('habits', 1, 'Thói quen chi tiêu'),
    ReportBlock('anomalies', 1, 'Chi tiêu bất thường'),
    ReportBlock('locations', 1, 'Địa điểm'),
    ReportBlock('cashflow', 2, 'Dòng tiền theo thời gian'),
    ReportBlock('heatmap', 2, 'Lịch chi tiêu'),
    ReportBlock('sankey', 2, 'Phân bổ thu nhập'),
    ReportBlock('forecast', 2, 'Dự báo số dư'),
    ReportBlock('fixed', 2, 'Chi phí cố định & định kỳ'),
    ReportBlock('accounts', 3, 'Theo tài khoản'),
    ReportBlock('emergency', 3, 'Quỹ dự phòng'),
    ReportBlock('goals', 3, 'Mục tiêu tiết kiệm'),
    ReportBlock('debts', 3, 'Công nợ'),
    ReportBlock('networth', 3, 'Tài sản ròng'),
  ];
  static ReportBlock? byId(String id) => all.where((b) => b.id == id).firstOrNull;

  /// Mẫu bố cục.
  static const presets = <String, Set<String>>{
    'Cơ bản': {'kpi', 'trend', 'mix', 'insights', 'categories', 'changes', 'cashflow', 'heatmap', 'accounts'},
    'Phân tích sâu': {
      'kpi',
      'trend',
      'mix',
      'insights',
      'categories',
      'changes',
      'drivers',
      'habits',
      'anomalies',
      'locations',
      'cashflow',
      'heatmap',
      'sankey',
      'accounts',
    },
    'Kế hoạch tương lai': {'kpi', 'health', 'insights', 'categories', 'cashflow', 'forecast', 'fixed', 'accounts', 'emergency', 'goals', 'debts', 'networth'},
  };
}

/// Phân loại chi phí do NGƯỜI DÙNG xác nhận (không suy từ tên danh mục). Hai chiều độc lập.
class CostClass {
  const CostClass({this.fixed, this.essential});

  /// true cố định, false linh hoạt, null chưa phân loại.
  final bool? fixed;

  /// true thiết yếu, false không thiết yếu, null chưa phân loại.
  final bool? essential;
  Map<String, dynamic> toJson() => {'fixed': ?fixed, 'essential': ?essential};
}

class ReportConfig {
  ReportConfig(this.raw);
  static const version = 1;

  /// JSON gốc (giữ khoá lạ).
  final Map<String, dynamic> raw;

  List<String> get order {
    final saved = raw['order'] is List ? (raw['order'] as List).whereType<String>().toList() : <String>[];
    // Id lạ (bản mới hơn thêm) vẫn giữ trong JSON nhưng không hiển thị; khối mới của bản này thêm vào cuối
    return [...saved.where((id) => ReportBlocks.byId(id) != null), ...ReportBlocks.all.map((b) => b.id).where((id) => !saved.contains(id))];
  }

  /// Khối thêm sau khi người dùng có thể đã lưu bố cục, mặc định ẩn: bố cục đã lưu chưa từng thấy khối này (không có trong
  /// 'order') thì vẫn ẩn — không tự chen khối mới vào màn hình của người đã tuỳ chỉnh.
  static const _lateBlocks = {'spendmap'};

  /// Id khối người dùng đã CHỦ ĐỘNG bật / tắt (ô chọn hoặc mẫu bố cục) — ghi từ bản này trở đi.
  ///
  /// Khối "Địa điểm" chuyển sang mặc định hiện (12/2026). Bố cục lưu trước đó chép cả danh sách ẩn mặc định cũ vào 'hidden'
  /// nên KHÔNG phân biệt được "chưa từng chọn" với "đã chủ động tắt" → giữ nguyên danh sách đã lưu (không ghi đè lựa chọn
  /// có thể là chủ động). Bố cục không có 'hidden' (chưa lưu, chỉ sắp xếp, hoặc bấm "Mặc định") dùng mặc định mới → hiện.
  /// Từ bản này, lựa chọn chủ động nằm ở [chosen] để lần đổi mặc định sau phân biệt được.
  Set<String> get chosen => _set(raw['chosen']);

  Set<String> get hidden {
    if (raw['hidden'] is List) {
      final seen = raw['order'] is List ? (raw['order'] as List).whereType<String>().toSet() : const <String>{};
      return {
        ...(raw['hidden'] as List).whereType<String>(),
        for (final id in _lateBlocks)
          if (!seen.contains(id) && ReportBlocks.byId(id)?.byDefault == false) id,
      };
    }
    return {
      for (final b in ReportBlocks.all)
        if (!b.byDefault) b.id,
    };
  }

  bool visible(String id) => !hidden.contains(id);
  List<ReportBlock> blocksOf(int tab) => [
    for (final id in order)
      if (ReportBlocks.byId(id) case final b? when b.tab == tab && visible(id)) b,
  ];

  Map<String, CostClass> get costClasses {
    final m = raw['costClass'];
    if (m is! Map) return const {};
    return {
      for (final e in m.entries)
        if (e.key is String && e.value is Map)
          e.key as String: CostClass(
            fixed: (e.value as Map)['fixed'] is bool ? (e.value as Map)['fixed'] as bool : null,
            essential: (e.value as Map)['essential'] is bool ? (e.value as Map)['essential'] as bool : null,
          ),
    };
  }

  Set<String> get emergencyAccounts => _set(raw['emergency'] is Map ? (raw['emergency'] as Map)['accountIds'] : null);
  Set<String> get emergencyJars => _set(raw['emergency'] is Map ? (raw['emergency'] as Map)['jarIds'] : null);

  /// Mục tiêu số tháng dự phòng do người dùng chọn — mặc định 6 chỉ là tham số minh hoạ, không phải lời khuyên.
  int get emergencyTargetMonths {
    final v = raw['emergency'] is Map ? (raw['emergency'] as Map)['targetMonths'] : null;
    return v is int && v >= 1 && v <= 36 ? v : 6;
  }

  Set<String> get dismissed => _set(raw['dismissed']);

  /// Ngưỡng "khoản nhỏ" theo tiền chính (mặc định 50.000 — đề xuất).
  double get smallThreshold => raw['smallThreshold'] is num && (raw['smallThreshold'] as num) > 0 ? (raw['smallThreshold'] as num).toDouble() : 50000;

  /// Bộ lọc đã lưu: tên + bộ lọc (kỳ tương đối hoặc ngày cố định).
  List<({String name, Map json})> get savedFilters => [
    for (final s in (raw['savedFilters'] is List ? raw['savedFilters'] as List : const []))
      if (s is Map && s['name'] is String && s['filter'] is Map) (name: s['name'] as String, json: s['filter'] as Map),
  ];

  static Set<String> _set(Object? v) => v is List ? v.whereType<String>().toSet() : <String>{};

  ReportConfig _with(Map<String, dynamic> patch) => ReportConfig({...raw, ...patch, 'v': version});

  /// Lưu ẩn / hiện kèm thứ tự đầy đủ hiện tại → khối mới đã được người dùng nhìn thấy trong bảng tuỳ chỉnh (xem [_lateBlocks]).
  ReportConfig withLayout({List<String>? order, Set<String>? hidden, Set<String>? chosen}) => _with({
    'order': ?(order ?? (hidden != null ? this.order : null)),
    if (hidden != null) 'hidden': hidden.toList(),
    if (chosen != null) 'chosen': chosen.toList(),
  });

  /// Người dùng bật / tắt MỘT khối trong "Tuỳ chỉnh báo cáo" → ghi kèm dấu "đã chủ động chọn" ([chosen]).
  ReportConfig withVisible(String id, bool visible) => withLayout(hidden: visible ? ({...hidden}..remove(id)) : {...hidden, id}, chosen: {...chosen, id});

  /// Đặt lại bố cục — KHÔNG đụng bộ lọc, phân loại, dữ liệu.
  ReportConfig resetLayout() => ReportConfig(
    {...raw}
      ..remove('order')
      ..remove('hidden')
      ..remove('chosen'),
  );

  /// Mẫu bố cục là lựa chọn chủ động cho MỌI khối.
  ReportConfig withPreset(Set<String> visible) => withLayout(
    hidden: {
      for (final b in ReportBlocks.all)
        if (!visible.contains(b.id)) b.id,
    },
    chosen: {for (final b in ReportBlocks.all) b.id},
  );
  ReportConfig withCostClass(String categoryId, CostClass c) => _with({
    'costClass': {...(raw['costClass'] is Map ? (raw['costClass'] as Map) : const {}), categoryId: c.toJson()},
  });
  ReportConfig withEmergency({Set<String>? accountIds, Set<String>? jarIds, int? targetMonths}) => _with({
    'emergency': {
      'accountIds': (accountIds ?? emergencyAccounts).toList(),
      'jarIds': (jarIds ?? emergencyJars).toList(),
      'targetMonths': targetMonths ?? emergencyTargetMonths,
    },
  });
  ReportConfig dismiss(String key) => _with({
    'dismissed': [...dismissed, key].take(500).toList(),
  });
  ReportConfig withSavedFilter(String name, ReportFilter q, {bool relative = true}) {
    final j = q.toJson();
    if (relative && q.kind != PeriodKind.custom) j.remove('from');
    final list = [
      for (final s in savedFilters)
        if (s.name != name) {'name': s.name, 'filter': s.json},
      {'name': name, 'filter': j},
    ];
    return _with({'savedFilters': list.take(20).toList()});
  }

  ReportConfig removeSavedFilter(String name) => _with({
    'savedFilters': [
      for (final s in savedFilters)
        if (s.name != name) {'name': s.name, 'filter': s.json},
    ],
  });
}

/// Đọc / ghi cấu hình báo cáo theo chủ sở hữu. Khách = 'guest'. Hỏng → bỏ, dùng mặc định.
class ReportConfigRepo {
  ReportConfigRepo(this.store, this.owner);
  final LocalStore store;
  final String owner;
  String get _key => 'report.config.${owner.isEmpty ? 'guest' : owner}';

  ReportConfig load() {
    final s = store.meta(_key);
    if (s == null) return ReportConfig({'v': ReportConfig.version});
    try {
      final m = jsonDecode(s);
      if (m is Map) return ReportConfig(m.cast<String, dynamic>());
    } catch (_) {}
    store.setMeta(_key, null);
    return ReportConfig({'v': ReportConfig.version});
  }

  void save(ReportConfig c) => store.setMeta(_key, jsonEncode(c.raw));
}

/// Bộ lọc đã lưu có thể trỏ tới tài khoản / danh mục đã xoá → bỏ id không còn, báo số đã bỏ.
({ReportFilter filter, int dropped}) validateFilter(ReportFilter q, {required Set<String> accountIds, required Set<String> categoryIds}) {
  final acc = q.accountIds.where(accountIds.contains).toSet();
  final cat = q.categoryIds.where((c) => c == CategoryRow.noneKey || categoryIds.contains(c)).toSet();
  return (filter: q.copyWith(accountIds: acc, categoryIds: cat), dropped: q.accountIds.length - acc.length + q.categoryIds.length - cat.length);
}
