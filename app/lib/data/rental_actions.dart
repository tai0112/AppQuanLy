// Nhà cho thuê — thao tác ghi (một nơi duy nhất). Mọi thao tác tiền gồm giao dịch + phân bổ ghi cùng lúc, Id do bên gọi sinh sẵn
// (mở hộp thoại một lần → bấm lại / thử lại vẫn cùng Id → không nhân đôi). Chốt chỉ số / phát hành phiếu KHÔNG tạo giao dịch.
import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../core/format.dart';

import 'api.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';
import 'rental.dart';

class RentalActions {
  RentalActions(this.store);
  final LocalStore store;

  String _iso(DateTime d) => isoDay(d);

  // ───────────── Thiết lập ─────────────

  /// Tạo nhà nhanh: [floorNames] tầng (mỗi tầng một công tơ điện nếu [electricMeters], hoặc chỉ các tầng trong [meterFloors])
  /// + mẫu phí [fees] (người dùng sửa được ngay).
  /// [setupId]: Id phiên thiết lập (sinh một lần cho cả form) → Id nhà / tầng / công tơ / phí tất định: bấm lại / thử lại
  /// không tạo trùng; nhà đã tạo bởi phiên này thì trả lại Id cũ, không ghi gì thêm.
  String createProperty({
    required String name,
    required List<String> floorNames,
    bool electricMeters = true,
    Set<int>? meterFloors,
    List<Map<String, dynamic>> fees = const [],
    String currency = 'VND',
    int? readingDay,
    int? dueDay,
    String? setupId,
  }) {
    String idOf(String part) => setupId == null ? newId() : const Uuid().v5(Namespace.oid.value, 'rental-setup:$setupId:$part');
    final id = idOf('property');
    if (setupId != null && store.exists(E.rentalProperties, id)) return id; // đã tạo ở lần bấm trước
    final order = store.all(E.rentalProperties).length;
    store.put(E.rentalProperties, {'id': id, 'name': name, 'currencyCode': currency, 'sortOrder': order, 'readingDay': ?readingDay, 'dueDay': ?dueDay});
    for (final (i, f) in floorNames.indexed) {
      final fid = idOf('floor:$i');
      store.put(E.rentalFloors, {'id': fid, 'propertyId': id, 'name': f, 'sortOrder': i});
      if (meterFloors?.contains(i) ?? electricMeters) {
        store.put(E.rentalMeters, {
          'id': idOf('meter:$i'),
          'propertyId': id,
          'floorId': fid,
          'meterType': RMeter.electric,
          'name': 'Điện $f',
          'unit': 'kWh',
          'precision': 1,
          'billingSource': true,
          'sortOrder': i,
        });
      }
    }
    final start = _iso(monthStart(DateTime.now()));
    for (final (i, f) in fees.indexed) {
      store.put(E.rentalFeeTemplates, {'id': idOf('fee:$i'), 'propertyId': id, 'startPeriod': start, 'cycleMonths': 1, 'sortOrder': i, ...f});
    }
    return id;
  }

  /// Mẫu phí khởi đầu (theo sổ phổ biến) — chỉ là gợi ý, sửa / xoá được.
  static Map<String, dynamic> electricFee([num price = 4000]) => {
    'name': 'Tiền điện',
    'feeGroup': 1,
    'method': RFee.meter,
    'meterType': RMeter.electric,
    'amount': price,
    'allocation': RFee.perTenant,
  };

  static List<Map<String, dynamic>> starterFees([num electricPrice = 4000]) => [
    electricFee(electricPrice),
    {'name': 'Tiền nước', 'feeGroup': 2, 'method': RFee.fixed, 'amount': 400000, 'allocation': RFee.perTenant},
    {'name': 'Mạng internet', 'feeGroup': 3, 'method': RFee.fixed, 'amount': 231000, 'allocation': RFee.equal},
    {'name': 'Thang máy', 'feeGroup': 4, 'method': RFee.fixed, 'amount': 400000, 'allocation': RFee.perTenant},
    {'name': 'Bảo dưỡng', 'feeGroup': 5, 'method': RFee.fixed, 'amount': 600000, 'allocation': RFee.perTenant},
  ];

  /// Lưu trữ thay vì xoá khi đã được tham chiếu (lịch sử giữ nguyên).
  void archive(String entity, String id, {bool archived = true}) {
    final r = store.get(entity, id);
    if (r != null) store.put(entity, {...r, 'isArchived': archived});
  }

  // ───────────── Xoá nhà ─────────────

  /// Phụ thuộc hiện tại của nhà (đọc lại từ kho, không dùng bản chụp cũ của màn hình).
  PropertyDependencies propertyDeps(String propertyId) => propertyDependencies(RentalData.of(store, propertyId));

  /// Xoá nhà nhập nhầm / chưa sử dụng. Có đăng nhập: gửi tombstone nhà lên máy chủ và CHỜ xác nhận — máy chủ kiểm tra lại
  /// phụ thuộc (dữ liệu mới từ thiết bị khác) và xoá mềm nhà + tầng + công tơ + mẫu phí trong một lần lưu; chỉ khi được chấp nhận
  /// mới xoá trên máy (không bao giờ xoá dở một phần). Mất mạng / máy chủ từ chối → không đổi gì, trả lý do để thử lại.
  /// Gửi lại sau khi đã xoá → máy chủ chấp nhận (idempotent). Chưa đăng nhập (dùng trên máy): xoá ngay trên máy.
  /// KHÔNG xoá kỳ, người thuê (dùng chung), giao dịch thu chi.
  Future<PropertyDeleteResult> deleteProperty(String propertyId, ApiClient? api) async {
    final cur = store.get(E.rentalProperties, propertyId);
    if (cur == null) return PropertyDeleteResult.deleted; // đã xoá (bấm lại)
    final deps = propertyDeps(propertyId);
    if (deps.removal == PropertyRemoval.archiveOnly) return PropertyDeleteResult.inUse;
    if (deps.removal == PropertyRemoval.periodOpen) return PropertyDeleteResult.periodOpen;
    final now = DateTime.now().toUtc().toIso8601String();
    if (api == null || !api.isLoggedIn) {
      _applyPropertyDelete(propertyId, now, confirmed: false);
      return PropertyDeleteResult.deleted;
    }
    final Map<String, dynamic> res;
    try {
      res = await api.post<Map<String, dynamic>>('/sync/push', {
        'changes': [
          {
            'entity': E.rentalProperties,
            'data': {
              for (final e in cur.entries)
                if (!e.key.startsWith('_')) e.key: e.value,
              'deletedAt': now,
            },
          },
        ],
      });
    } on ApiException catch (e) {
      return e.transient ? PropertyDeleteResult.offline : PropertyDeleteResult.failed;
    }
    final accepted = (res['accepted'] as List?)?.map((x) => x.toString()).toSet() ?? const <String>{};
    if (accepted.contains(propertyId)) {
      _applyPropertyDelete(propertyId, now, confirmed: true);
      return PropertyDeleteResult.deleted;
    }
    final reason = ((res['rejected'] as List?) ?? const []).whereType<Map>().where((r) => r['id'] == propertyId).map((r) => r['reason']).firstOrNull;
    // Thiết bị khác vừa ghi dữ liệu cho nhà này → kéo lại để màn hình thấy đúng lý do
    if (reason == 'rental_in_use' || reason == 'rental_period_open') store.setMeta('needFullPull', '1');
    return switch (reason) {
      'rental_in_use' => PropertyDeleteResult.inUse,
      'rental_period_open' => PropertyDeleteResult.periodOpen,
      _ => PropertyDeleteResult.failed,
    };
  }

  /// Ghi xoá trên máy: nhà + cấu hình con. Máy chủ đã tự xoá cấu hình con cùng lần lưu tombstone nhà → không đẩy riêng.
  void _applyPropertyDelete(String propertyId, String now, {required bool confirmed}) {
    for (final entity in const [E.rentalFloors, E.rentalMeters, E.rentalFeeTemplates]) {
      for (final r in store.all(entity).where((r) => r['propertyId'] == propertyId).toList()) {
        store.put(entity, {...r, 'deletedAt': now}, notify: false);
        store.markSynced(entity, r['id'] as String);
      }
    }
    final cur = store.get(E.rentalProperties, propertyId)!;
    store.put(E.rentalProperties, {...cur, 'deletedAt': now}, notify: false);
    if (confirmed) store.markSynced(E.rentalProperties, propertyId);
    store.commit();
  }

  /// Nơi khoản phí đang được dùng: tháng của các phiếu đã phát hành / đã huỷ có dòng của khoản này (lịch sử),
  /// số hoá đơn còn gắn và các khoản phần trăm tính trên nó.
  ({List<DateTime> issuedMonths, int bills, List<String> percentOf}) feeUsage(RFee fee) {
    final months = <DateTime>{};
    for (final s in store.all(E.rentalStatements).map(RStatement.new)) {
      if (s.status == RStatement.draft || !s.lines.any((l) => l.templateId == fee.id)) continue;
      final p = store.get(E.rentalPeriods, s.periodId);
      if (p != null) months.add(monthStart(RPeriod(p).period));
    }
    final bills = store.all(E.rentalBills).where((b) => b['feeTemplateId'] == fee.id).length;
    final percentOf = [
      for (final o in store.all(E.rentalFeeTemplates).map(RFee.new))
        if (o.id != fee.id && o.propertyId == fee.propertyId && o.percentBase.contains(fee.id)) o.name,
    ];
    return (issuedMonths: months.toList()..sort(), bills: bills, percentOf: percentOf);
  }

  /// Xoá hẳn khoản phí chưa từng vào phiếu phát hành / hoá đơn. Đã có lịch sử → [StateError] (dùng "Ngừng áp dụng").
  void deleteFee(RFee fee) {
    final u = feeUsage(fee);
    if (u.issuedMonths.isNotEmpty) throw StateError('Đã có ${u.issuedMonths.length} kỳ phát hành phiếu có khoản này');
    if (u.bills > 0) throw StateError('Đang gắn với ${u.bills} hoá đơn');
    if (u.percentOf.isNotEmpty) throw StateError('Khoản "${u.percentOf.join(', ')}" đang tính phần trăm trên khoản này');
    store.remove(E.rentalFeeTemplates, fee.id);
  }

  /// Đổi tháng bắt đầu áp dụng. Không được muộn hơn kỳ đầu tiên đã phát hành phiếu có khoản này (lịch sử giữ nguyên).
  /// Mốc giá đầu tiên đi theo tháng bắt đầu; mốc giá rơi trước tháng bắt đầu mới được gộp vào mốc đầu.
  void setFeeStart(RFee fee, DateTime newStart) {
    final start = monthStart(newStart);
    final u = feeUsage(fee);
    if (u.issuedMonths.isNotEmpty && start.isAfter(u.issuedMonths.first)) {
      throw StateError('Đã phát hành phiếu kỳ ${monthKey(u.issuedMonths.first)} có khoản này — chỉ được bắt đầu từ kỳ đó trở về trước');
    }
    final key = monthKey(start);
    final hist = fee.rateHistoryRaw;
    final rec = {...fee.m, 'startPeriod': isoDay(start)};
    if (hist.isNotEmpty) {
      // Mốc có hiệu lực tại tháng bắt đầu mới = mốc cuối cùng ≤ tháng đó (hoặc mốc đầu) → đặt lại thành tháng bắt đầu
      final before = hist.where((h) => '${h['from']}'.compareTo(key) <= 0).toList();
      final head = before.isEmpty ? hist.first : before.last;
      rec['rateHistoryJson'] = jsonEncode([
        {...head, 'from': key},
        for (final h in hist)
          if ('${h['from']}'.compareTo(key) > 0) h,
      ]);
      rec['amount'] = head['amount'];
    }
    store.put(E.rentalFeeTemplates, rec);
  }

  /// Dời một mốc đổi giá sang tháng khác (không trùng mốc khác, không trước tháng bắt đầu).
  void moveRate(RFee fee, String fromKey, DateTime month) {
    final key = monthKey(month);
    if (key == fromKey) return;
    final hist = fee.rateHistoryRaw;
    if (key.compareTo(monthKey(fee.start)) < 0) throw StateError('Không được trước tháng bắt đầu ${monthKey(fee.start)}');
    if (hist.any((h) => h['from'] == key)) throw StateError('Đã có mốc giá tháng $key');
    final next = [
      for (final h in hist) h['from'] == fromKey ? {...h, 'from': key} : h,
    ]..sort((a, b) => '${a['from']}'.compareTo('${b['from']}'));
    store.put(E.rentalFeeTemplates, {...fee.m, 'rateHistoryJson': jsonEncode(next)});
  }

  /// Bỏ một mốc đổi giá (kỳ đó trở đi dùng lại giá của mốc trước). Không bỏ được mốc đầu tiên.
  void removeRate(RFee fee, String fromKey) {
    final hist = fee.rateHistoryRaw;
    if (hist.isEmpty || hist.first['from'] == fromKey) throw StateError('Không bỏ được giá ban đầu');
    store.put(E.rentalFeeTemplates, {
      ...fee.m,
      'rateHistoryJson': jsonEncode([
        for (final h in hist)
          if (h['from'] != fromKey) h,
      ]),
    });
  }

  /// Đổi đơn giá từ kỳ [from]: thêm mốc vào lịch sử, không sửa hồi tố kỳ trước / phiếu đã chốt.
  void changeRate(RFee fee, DateTime from, int amountMilli, {Map<String, int>? meterPrices}) {
    final key = monthKey(from);
    final hist = [
      for (final h in fee.rateHistoryRaw)
        if (h['from'] != key) h,
    ];
    if (hist.isEmpty && monthKey(fee.start) != key) hist.add({'from': monthKey(fee.start), 'amount': milliToJson(milliOf(fee.m['amount']))});
    // Không truyền đơn giá theo tầng → giữ nguyên đơn giá riêng đang có hiệu lực tại kỳ đó
    final mp = meterPrices ?? fee.meterPricesFor(from);
    hist.add({
      'from': key,
      'amount': milliToJson(amountMilli),
      if (mp.isNotEmpty) 'meters': {for (final e in mp.entries) e.key: milliToJson(e.value)},
    });
    hist.sort((a, b) => '${a['from']}'.compareTo('${b['from']}'));
    store.put(E.rentalFeeTemplates, {...fee.m, 'rateHistoryJson': jsonEncode(hist)});
  }

  // ───────────── Người thuê nhiều tầng ─────────────

  /// Thay đổi phạm vi thuê dự kiến (để xem trước trước khi lưu).
  static ({List<String> add, List<ROccupancy> close, List<ROccupancy> drop}) planFloors(
    List<ROccupancy> all, {
    required String tenantId,
    required Set<String> floors,
    required DateTime from,
  }) {
    // Phạm vi đang hiệu lực tại / sau ngày [from] của người thuê này
    final mine = all.where((o) => o.tenantId == tenantId && (o.to == null || !o.to!.isBefore(from))).toList();
    final keep = {for (final o in mine.where((o) => floors.contains(o.floorId))) o.floorId};
    return (
      add: [
        for (final f in floors)
          if (!keep.contains(f)) f,
      ],
      // Bỏ tầng: phạm vi bắt đầu trước [from] → đóng tại from − 1 (giữ lịch sử); bắt đầu từ [from] trở đi → huỷ
      close: [
        for (final o in mine)
          if (!floors.contains(o.floorId) && o.from.isBefore(from)) o,
      ],
      drop: [
        for (final o in mine)
          if (!floors.contains(o.floorId) && !o.from.isBefore(from)) o,
      ],
    );
  }

  /// Lưu người thuê + NHIỀU tầng trong một lần: kiểm tra toàn bộ trước khi ghi (một tầng lỗi → không ghi gì).
  /// Id phạm vi tất định theo (người thuê, tầng, ngày bắt đầu) → bấm lại / thử lại không tạo bản trùng.
  /// Giữ mô hình một phạm vi mỗi tầng; số người ghi như nhau trên các tầng (engine lấy lớn nhất, không nhân theo tầng).
  String saveTenantWithFloors({
    required String tenantId,
    required String propertyId,
    required String name,
    String? phone,
    required Set<String> floors,
    required DateTime from,
    DateTime? to,
    int headcount = 1,
  }) {
    if (name.trim().isEmpty) throw ArgumentError('Cần tên người thuê');
    if (to != null && to.isBefore(from)) throw ArgumentError('Ngày kết thúc trước ngày bắt đầu');
    final all = store.all(E.rentalOccupancies).where((o) => o['propertyId'] == propertyId).map(ROccupancy.new).toList();
    final floorNames = {for (final f in store.all(E.rentalFloors)) f['id']: f['name']};
    final tenants = {for (final t in store.all(E.rentalTenants)) t['id']: t['name']};
    final plan = planFloors(all, tenantId: tenantId, floors: floors, from: from);
    final others = all.where((o) => !plan.drop.any((x) => x.id == o.id)).toList();
    for (final f in floors) {
      final c = occupancyConflict(others, tenantId: tenantId, floorId: f, from: from, to: to);
      if (c != null) throw StateError('${floorNames[f] ?? 'Tầng'} đang có ${tenants[c] ?? 'người khác'} thuê trong thời gian này');
    }
    // Ghi (đã kiểm tra hết)
    final cur = store.get(E.rentalTenants, tenantId);
    store.put(E.rentalTenants, {...?cur, 'id': tenantId, 'name': name.trim(), 'phone': (phone ?? '').trim().isEmpty ? null : phone!.trim()}, notify: false);
    final day = isoDay(from);
    for (final o in plan.close) {
      store.put(E.rentalOccupancies, {...o.m, 'effectiveTo': isoDay(from.subtract(const Duration(days: 1)))}, notify: false);
    }
    for (final o in plan.drop) {
      store.remove(E.rentalOccupancies, o.id, notify: false);
    }
    // Tầng giữ nguyên: cập nhật ngày kết thúc / số người
    for (final o in all.where((o) => o.tenantId == tenantId && floors.contains(o.floorId) && (o.to == null || !o.to!.isBefore(from)))) {
      store.put(E.rentalOccupancies, {...o.m, 'effectiveTo': to == null ? null : isoDay(to), 'headcount': headcount}, notify: false);
    }
    for (final f in plan.add) {
      store.put(E.rentalOccupancies, {
        'id': const Uuid().v5(Namespace.oid.value, 'rental-occ:$tenantId:$f:$day'),
        'tenantId': tenantId,
        'propertyId': propertyId,
        'floorId': f,
        'effectiveFrom': day,
        'effectiveTo': to == null ? null : isoDay(to),
        'headcount': headcount,
        'deletedAt': null, // id tất định: từng bị huỷ thì dùng lại
      }, notify: false);
    }
    store.commit(); // báo thay đổi một lần
    return tenantId;
  }

  // ───────────── Kỳ & chỉ số ─────────────

  /// Tạo kỳ (Id tất định theo nhà + tháng): gọi lại không tạo trùng.
  /// Kỳ cùng tháng từng bị xoá: tạo lại với phiên bản > bản đã xoá + lịch sử "tạo lại" (thế hệ mới → phiếu Id mới),
  /// máy chủ nhận như kỳ mới có chủ đích; thiết bị cũ đẩy bản cũ sẽ bị từ chối (không hồi sinh).
  RPeriod ensurePeriod(RProperty p, DateTime month) {
    final id = rentalPeriodId(p.id, month);
    final cur = store.get(E.rentalPeriods, id);
    if (cur != null && cur['deletedAt'] == null) return RPeriod(cur);
    final tomb = store.all(E.rentalPeriods, includeDeleted: true).where((x) => x['id'] == id).firstOrNull;
    final old = tomb == null ? null : RPeriod(tomb);
    final rec = store.put(E.rentalPeriods, {
      'id': id,
      'propertyId': p.id,
      'period': _iso(monthStart(month)),
      'startDate': _iso(monthStart(month)),
      'endDate': _iso(monthEnd(month)),
      'status': RPeriod.open,
      'revision': old == null ? 0 : old.revision + 1,
      'settledAt': null,
      'settlementJson': null,
      'resolution': null,
      'historyJson': old == null ? null : jsonEncode([...old.history, _history(const [], 'recreate')]),
      'deletedAt': null,
    });
    return RPeriod(rec);
  }

  // ───────────── Xoá / huỷ kỳ ─────────────

  /// Xoá kỳ nháp (tạo nhầm): chỉ khi [periodDependencies] cho phép (không phiếu phát hành, không tiền, không nợ chuyển kỳ…).
  /// Ghi tombstone kỳ (phiên bản + 1, lịch sử "delete") để đồng bộ; phiếu nháp + hoá đơn chưa trả chỉ ẩn trên máy —
  /// máy chủ tự xoá theo trong CÙNG lần lưu tombstone kỳ (nguyên tử). Nếu máy chủ từ chối (máy khác vừa phát hành / nhận tiền),
  /// lấy bản máy chủ sẽ khôi phục kỳ và mọi bản ghi con. KHÔNG xoá chỉ số công tơ, nhà, tầng, công tơ.
  int deletePeriod(RPeriod p) {
    final cur = store.get(E.rentalPeriods, p.id);
    if (cur == null) return 0; // đã xoá (bấm lại) → idempotent
    final fresh = RPeriod(cur);
    final deps = periodDependencies(RentalData.of(store, fresh.propertyId), fresh);
    if (deps.removal != PeriodRemoval.deleteDraft) throw StateError('Kỳ có phụ thuộc — không xoá được');
    final now = DateTime.now().toUtc().toIso8601String();
    for (final s in deps.drafts) {
      store.put(E.rentalStatements, {...s.m, 'deletedAt': now}, notify: false);
      store.markSynced(E.rentalStatements, s.id); // máy chủ xoá theo kỳ; không đẩy riêng
    }
    for (final b in deps.bills) {
      store.put(E.rentalBills, {...b.m, 'deletedAt': now}, notify: false);
      store.markSynced(E.rentalBills, b.id);
    }
    store.put(E.rentalPeriods, {
      ...fresh.m,
      'revision': fresh.revision + 1,
      'historyJson': jsonEncode([...fresh.history, _history(const [], 'delete')]),
      'deletedAt': now,
    }, notify: false);
    store.commit();
    return deps.dependentCount;
  }

  /// Huỷ kỳ đã phát hành nhưng chưa thu / chi: huỷ từng phiếu phát hành (lý do + lịch sử, không xoá), bỏ phiếu nháp,
  /// kỳ chuyển trạng thái "đã huỷ" (phiên bản + 1). Hoá đơn nhà cung cấp giữ nguyên (là chứng từ thật).
  void cancelPeriod(RPeriod p, {required String reason}) {
    if (reason.trim().isEmpty) throw ArgumentError('Cần lý do huỷ kỳ');
    final cur = store.get(E.rentalPeriods, p.id);
    if (cur == null) throw StateError('Kỳ không còn');
    final fresh = RPeriod(cur);
    final deps = periodDependencies(RentalData.of(store, fresh.propertyId), fresh);
    if (deps.removal != PeriodRemoval.cancel) throw StateError('Kỳ không ở trạng thái huỷ được');
    for (final s in deps.issued) {
      cancel(s, reason: reason);
    }
    for (final s in deps.drafts) {
      store.remove(E.rentalStatements, s.id, notify: false);
    }
    store.put(E.rentalPeriods, {
      ...fresh.m,
      'status': RPeriod.cancelled,
      'revision': fresh.revision + 1,
      'historyJson': jsonEncode([...fresh.history, _history(const [], 'cancel', reason: reason)]),
    });
  }

  /// Ghi chỉ số (giá trị phần nghìn). [existingId] → sửa bản đọc đã có (luồng hiệu chỉnh).
  String saveReading({required String meterId, required DateTime day, required int milli, int kind = RReading.regular, String? existingId, String? note}) {
    final id = existingId ?? newId();
    store.put(E.rentalReadings, {'id': id, 'meterId': meterId, 'readOn': _iso(day), 'readingKind': kind, 'value': milliToJson(milli), 'note': ?note});
    return id;
  }

  // ───────────── Phiếu ─────────────

  Map<String, dynamic> _history(List<Map<String, dynamic>> h, String action, {String? reason, int? total}) => {
    'at': DateTime.now().toUtc().toIso8601String(),
    'action': action,
    'reason': ?reason,
    'total': ?total,
  };

  /// Lưu nháp (giữ dòng nhập tay / phát sinh). Phiếu đã phát hành không bị ghi đè ở đây.
  void saveDraft(RPeriod period, StatementPreview sp, {String? note}) {
    final id = rentalStatementIdFor(period, sp.tenant.id);
    final cur = store.get(E.rentalStatements, id);
    if (cur != null && RStatement(cur).status == RStatement.issued) return;
    store.put(E.rentalStatements, {
      ...?cur,
      'id': id,
      'periodId': period.id,
      'tenantId': sp.tenant.id,
      'status': RStatement.draft,
      'revision': cur == null ? 0 : RStatement(cur).revision,
      'total': sp.total,
      'linesJson': jsonEncode([for (final l in sp.lines) l.toJson()]),
      'note': note ?? cur?['note'],
    });
  }

  /// Phát hành: khoá snapshot dòng phí. Không tạo giao dịch.
  RStatement issue(RPeriod period, StatementPreview sp, {DateTime? dueDate, String? note}) {
    if (sp.blockers.isNotEmpty) throw StateError(sp.blockers.first);
    final id = rentalStatementIdFor(period, sp.tenant.id);
    final cur = store.get(E.rentalStatements, id);
    final old = cur == null ? null : RStatement(cur);
    if (old?.status == RStatement.issued) throw StateError('Phiếu đã phát hành — dùng "Sửa phiếu" (tạo phiên bản mới)');
    final rec = store.put(E.rentalStatements, {
      ...?cur,
      'id': id,
      'periodId': period.id,
      'tenantId': sp.tenant.id,
      'status': RStatement.issued,
      'revision': (old?.revision ?? 0) + 1,
      'issuedAt': DateTime.now().toUtc().toIso8601String(),
      'dueDate': dueDate == null ? null : _iso(dueDate),
      'total': sp.total,
      'linesJson': jsonEncode([for (final l in sp.lines) l.toJson()]),
      'historyJson': jsonEncode([...?old?.history, _history(const [], 'issue', total: sp.total)]),
      'note': note ?? cur?['note'],
      'sentAt': null,
    });
    return RStatement(rec);
  }

  /// Sửa phiếu đã phát hành: bắt buộc lý do, tăng phiên bản, giữ lịch sử (tổng cũ → mới). Không sửa âm thầm.
  RStatement revise(RStatement s, StatementPreview sp, {required String reason, DateTime? dueDate}) {
    if (reason.trim().isEmpty) throw ArgumentError('Cần lý do sửa phiếu');
    if (sp.blockers.isNotEmpty) throw StateError(sp.blockers.first);
    final rec = store.put(E.rentalStatements, {
      ...s.m,
      'revision': s.revision + 1,
      'total': sp.total,
      'linesJson': jsonEncode([for (final l in sp.lines) l.toJson()]),
      'dueDate': dueDate == null ? s.m['dueDate'] : _iso(dueDate),
      'historyJson': jsonEncode([
        ...s.history,
        {..._history(const [], 'revise', reason: reason, total: sp.total), 'from': s.total, 'rev': s.revision},
      ]),
      // Nội dung đổi → coi như chưa gửi bản mới
      'sentAt': null,
    });
    return RStatement(rec);
  }

  /// Huỷ phiếu: KHÔNG xoá tiền đã nhận (phân bổ giữ nguyên → hiện là thu thừa cho tới khi hoàn / chuyển).
  void cancel(RStatement s, {required String reason}) {
    if (reason.trim().isEmpty) throw ArgumentError('Cần lý do huỷ phiếu');
    store.put(E.rentalStatements, {
      ...s.m,
      'status': RStatement.cancelled,
      'revision': s.revision + 1,
      'historyJson': jsonEncode([...s.history, _history(const [], 'cancel', reason: reason)]),
    });
  }

  /// Xác nhận / bỏ xác nhận đã gửi phiếu — chỉ khi người dùng chọn (sao chép / thu tiền không tự đánh dấu; tiền đã thu không suy
  /// ra phiếu đã gửi). Chỉ đổi sentAt / sentChannel trên bản MỚI NHẤT của phiếu (không ghi đè phiên bản / dòng phí bằng bản chụp cũ);
  /// số tiền, giao dịch, phân bổ không đổi.
  void markSent(RStatement s, {bool sent = true, String? channel}) {
    final cur = store.get(E.rentalStatements, s.id);
    if (cur == null || RStatement(cur).status != RStatement.issued) return;
    if ((cur['sentAt'] != null) == sent) return; // đã đúng trạng thái → không ghi lại (không đổi mốc gửi cũ)
    store.put(E.rentalStatements, {...cur, 'sentAt': sent ? DateTime.now().toUtc().toIso8601String() : null, 'sentChannel': sent ? channel : null});
  }

  // ───────────── Hoá đơn ─────────────

  /// Thêm hoá đơn. [months] > 1: hoá đơn nhiều kỳ chia đều (phần lẻ theo thứ tự) cho [months] kỳ liên tiếp từ kỳ này — mỗi kỳ một phần, không tính trùng.
  List<String> addBill({
    required RProperty property,
    required RPeriod period,
    required int group,
    required int amount,
    bool confirmedNone = false,
    String? supplier,
    String? billNo,
    DateTime? dueDate,
    String? note,
    int months = 1,
    String? existingId,
  }) {
    if (confirmedNone) {
      final id = existingId ?? newId();
      store.put(E.rentalBills, {'id': id, 'periodId': period.id, 'feeGroup': group, 'amount': 0, 'dataStatus': RBill.confirmedNone, 'note': ?note});
      return [id];
    }
    if (amount <= 0) throw ArgumentError('Số tiền phải lớn hơn 0 (hoặc chọn "Không phát sinh")');
    final parts = months <= 1 ? [amount] : splitByWeights(amount, List.filled(months, 1))!;
    final group0 = months > 1 ? newId() : null;
    final ids = <String>[];
    for (final (i, part) in parts.indexed) {
      final p = i == 0 ? period : ensurePeriod(property, DateTime(period.period.year, period.period.month + i));
      final id = i == 0 && existingId != null ? existingId : newId();
      store.put(E.rentalBills, {
        'id': id,
        'periodId': p.id,
        'feeGroup': group,
        'amount': part,
        'dataStatus': RBill.entered,
        'supplier': ?supplier,
        'billNo': ?billNo,
        'dueDate': dueDate == null ? null : _iso(dueDate),
        'splitGroupId': ?group0,
        'note': months > 1 ? 'Phần ${i + 1}/$months của hoá đơn ${fmtVnd(amount)} đ${note == null ? '' : ' · $note'}' : note,
      });
      ids.add(id);
    }
    return ids;
  }

  // ───────────── Thu / chi thật ─────────────

  Category? _category(Finance f, int type, List<String> names) {
    final list = f.categories.where((c) => c.type == type).toList();
    for (final n in names) {
      final c = list.where((c) => c.name.toLowerCase() == n.toLowerCase()).firstOrNull;
      if (c != null) return c;
    }
    return null;
  }

  /// Danh mục mặc định: "Thu tiền dịch vụ nhà" / "Chi dịch vụ nhà cho thuê" (tự tạo một lần nếu chưa có).
  String categoryFor(Finance f, int txType) {
    final income = txType == TxType.income;
    final name = income ? 'Thu tiền dịch vụ nhà' : 'Chi dịch vụ nhà cho thuê';
    final found = _category(f, income ? 2 : 1, [name]);
    if (found != null) return found.id;
    final id = const Uuid().v5(Namespace.oid.value, 'rental-category:$txType');
    if (store.get(E.categories, id) == null) {
      store.put(E.categories, {
        'id': id,
        'name': name,
        'type': income ? 2 : 1,
        'icon': income ? 'home_work' : 'receipt_long',
        'color': income ? '#30A46C' : '#E5484D',
      });
    }
    return id;
  }

  /// Ghi nhận thu / chi thật cho phiếu / hoá đơn: tạo giao dịch MỚI (hoặc liên kết giao dịch có sẵn [linkTxId]) + phân bổ.
  /// [txId] / [allocationId] do hộp thoại sinh một lần → thử lại không nhân đôi. Tiền tệ tài khoản phải trùng tiền tệ nhà (không quy đổi 1:1).
  void recordPayment({
    required Finance f,
    required RProperty property,
    required RPeriod period,
    required int targetType,
    required String targetId,
    required int amount,
    required DateTime at,
    required String allocationId,
    String? txId,
    String? accountId,
    String? linkTxId,
    String? note,
  }) {
    if (amount <= 0) throw ArgumentError('Số tiền phải lớn hơn 0');
    final income = targetType == RAllocation.toStatement;
    String useTx;
    if (linkTxId != null) {
      final t = store.get(E.transactions, linkTxId);
      if (t == null) throw StateError('Giao dịch không còn');
      if ((t['type'] as num?)?.toInt() != (income ? TxType.income : TxType.expense)) throw StateError(income ? 'Cần giao dịch thu' : 'Cần giao dịch chi');
      if (t['currencyCode'] != property.currency) throw StateError('Giao dịch khác tiền tệ của nhà (${property.currency}) — không quy đổi 1:1');
      final used = store
          .all(E.rentalAllocations)
          .where((a) => a['transactionId'] == linkTxId && a['id'] != allocationId)
          .fold<int>(0, (s, a) => s + ((a['amount'] as num?)?.round() ?? 0));
      final txAmount = (t['amount'] as num).round();
      if (used + amount > txAmount) throw StateError('Vượt số tiền chưa phân bổ của giao dịch (còn ${fmtVnd(txAmount - used)} đ)');
      useTx = linkTxId;
    } else {
      final acc = f.account(accountId) ?? f.defaultAccount();
      if (acc == null) throw StateError('Chưa có tài khoản');
      if (acc.currencyCode != property.currency)
        throw StateError('Tài khoản ${acc.name} dùng ${acc.currencyCode}, nhà dùng ${property.currency} — chọn tài khoản cùng tiền tệ');
      final cat = categoryFor(f, income ? TxType.income : TxType.expense);
      useTx = txId ?? newId();
      store.put(E.transactions, {
        'id': useTx,
        'type': income ? TxType.income : TxType.expense,
        'amount': amount,
        'currencyCode': acc.currencyCode,
        'accountId': acc.id,
        'accountName': acc.name,
        'categoryId': cat,
        'categoryName': f.category(cat)?.name ?? (income ? 'Thu tiền dịch vụ nhà' : 'Chi dịch vụ nhà cho thuê'),
        'occurredAt': toIso8601WithOffset(at),
        'note': note ?? '',
      });
    }
    store.put(E.rentalAllocations, {
      'id': allocationId,
      'transactionId': useTx,
      'targetType': targetType,
      'targetId': targetId,
      'periodId': period.id,
      'amount': amount,
    });
  }

  /// Gỡ phân bổ (giao dịch thật giữ nguyên — chỉ tháo liên kết).
  void unlink(RAllocation a) => store.remove(E.rentalAllocations, a.id);

  // ───────────── Quyết toán ─────────────

  /// Chốt quyết toán: snapshot số liệu + cách xử lý chênh lệch. Không tạo thu nhập / chi phí (chủ nhà bù, chuyển kỳ chỉ là theo dõi).
  void settle(RPeriod p, SettlementFigures f, {required int resolution, String? note, Map<String, int> supplements = const {}}) {
    if (!f.canSettle) throw StateError('Chưa đủ điều kiện quyết toán (thiếu hoá đơn / còn phiếu nháp)');
    store.put(E.rentalPeriods, {
      ...p.m,
      'status': RPeriod.settled,
      'revision': p.revision + 1,
      'settledAt': DateTime.now().toUtc().toIso8601String(),
      'resolution': resolution,
      'settlementJson': jsonEncode({...f.toJson(), 'resolution': resolution, if (supplements.isNotEmpty) 'supplements': supplements, 'note': ?note}),
      'historyJson': jsonEncode([...p.history, _history(const [], 'settle', total: f.obligationDiff)]),
    });
  }

  /// Mở lại kỳ (đã quyết toán hoặc đã huỷ): cần lý do, tăng phiên bản; lũy kế tự tính lại vì chỉ cộng kỳ đã quyết toán.
  /// Kỳ đã huỷ mở lại sang thế hệ mới → phiếu lập lại có Id mới, phiếu đã huỷ giữ nguyên làm lịch sử.
  void reopen(RPeriod p, {required String reason}) {
    if (reason.trim().isEmpty) throw ArgumentError('Cần lý do mở lại kỳ');
    store.put(E.rentalPeriods, {
      ...p.m,
      'status': RPeriod.open,
      'revision': p.revision + 1,
      'settledAt': null,
      'settlementJson': null,
      'resolution': null,
      'historyJson': jsonEncode([...p.history, _history(const [], 'reopen', reason: reason)]),
    });
  }

  /// Xung đột đồng bộ: bỏ bản máy, lấy lại bản máy chủ ở lần đồng bộ tới.
  void takeServerVersion(String entity, String id) {
    store.discardLocal(entity, id);
    store.setMeta('needFullPull', '1');
  }

  /// Giữ bản máy: xoá cờ lỗi và đẩy lại với phiên bản tăng (người dùng đã xem xung đột).
  void keepLocalVersion(String entity, Map<String, dynamic> rec) {
    final copy = {...rec}..remove('_syncError');
    if (copy.containsKey('revision')) copy['revision'] = ((copy['revision'] as num?)?.toInt() ?? 0) + 1;
    store.put(entity, copy);
  }

  // ───────────── Chuyển từ Tiền điện cũ ─────────────

  /// Chuyển một công tơ ở màn Tiền điện sang nhà cho thuê: tạo công tơ mới (decimal) với chỉ số đầu = chỉ số mới nhất cũ
  /// (số nguyên → decimal chính xác). Không tự gán người thuê; tuỳ chọn ngừng theo dõi công tơ cũ để không tạo giao dịch kép.
  String importLegacyMeter({
    required Meter legacy,
    required String propertyId,
    required String? floorId,
    required int lastIndex,
    required DateTime lastDate,
    bool archiveOld = true,
  }) {
    final existing = store.all(E.rentalMeters).where((m) => m['legacyMeterId'] == legacy.id && m['deletedAt'] == null).firstOrNull;
    if (existing != null) return existing['id'] as String; // chạy lại không nhân bản
    final id = newId();
    store.put(E.rentalMeters, {
      'id': id,
      'propertyId': propertyId,
      'floorId': floorId,
      'meterType': RMeter.electric,
      'name': legacy.name,
      'unit': 'kWh',
      'precision': 1,
      'billingSource': true,
      'legacyMeterId': legacy.id,
      'sortOrder': store.all(E.rentalMeters).length,
    });
    saveReading(meterId: id, day: lastDate, milli: lastIndex * 1000, note: 'Chuyển từ Tiền điện');
    if (archiveOld) store.put(E.meters, {...legacy.m, 'isArchived': true});
    return id;
  }
}

/// Kết quả xoá nhà.
enum PropertyDeleteResult {
  deleted,

  /// Còn kỳ đang mở → xử lý kỳ trước.
  periodOpen,

  /// Có lịch sử → lưu trữ thay vì xoá.
  inUse,

  /// Không kết nối được máy chủ (mất mạng, timeout, 5xx) — chưa xoá gì, thử lại sau.
  offline,

  /// Máy chủ từ chối vì lý do khác — chưa xoá gì.
  failed,
}
