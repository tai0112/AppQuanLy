// Nhà cho thuê — bộ tính (RS-T004…T065): số liệu nghiệm thu từ sổ thực tế trong plan.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/rental.dart';

const prop = 'p1';
final nov = DateTime(2026, 11);

Map<String, dynamic> floor(String id, int order) => {'id': id, 'propertyId': prop, 'name': 'Tầng $order', 'sortOrder': order};
Map<String, dynamic> meter(String id, String floorId, {int type = 1, bool billing = true, String? parent, num? rollover}) => {
  'id': id,
  'propertyId': prop,
  'floorId': floorId,
  'meterType': type,
  'name': 'Công tơ $id',
  'unit': type == 1 ? 'kWh' : 'm³',
  'precision': 1,
  'billingSource': billing,
  'parentMeterId': ?parent,
  'rolloverLimit': ?rollover,
};
var _rid = 0;
Map<String, dynamic> reading(String meterId, String day, num value, {int kind = 1}) => {
  'id': 'r${_rid++}',
  'meterId': meterId,
  'readOn': day,
  'readingKind': kind,
  'value': value,
};
Map<String, dynamic> tenant(String id, String name) => {'id': id, 'name': name};
var _oid = 0;
Map<String, dynamic> occ(String tenantId, String floorId, {String from = '2026-01-01', String? to, int headcount = 1}) => {
  'id': 'o${_oid++}',
  'tenantId': tenantId,
  'propertyId': prop,
  'floorId': floorId,
  'effectiveFrom': from,
  'effectiveTo': ?to,
  'headcount': headcount,
};
Map<String, dynamic> fee(
  String id,
  String name,
  int group,
  int method,
  num amount, {
  int allocation = 1,
  int cycle = 1,
  String start = '2026-01-01',
  int? meterType,
  List<String>? base,
  Map<String, num>? ratios,
  List<Map<String, Object>>? history,
}) => {
  'id': id,
  'propertyId': prop,
  'name': name,
  'feeGroup': group,
  'method': method,
  'amount': amount,
  'allocation': allocation,
  'cycleMonths': cycle,
  'startPeriod': start,
  'meterType': ?meterType,
  if (base != null) 'percentBaseJson': jsonEncode(base),
  if (ratios != null) 'ratiosJson': jsonEncode(ratios),
  if (history != null) 'rateHistoryJson': jsonEncode(history),
};

/// Nhà 3 tầng theo sổ: tầng 1 5342,7 → 6150,5; tầng 2 1234,5 → 1351,5; tầng 3 1021,2 → 1085,9.
List<Map<String, dynamic>> sampleReadings() => [
  reading('m1', '2026-10-31', 5342.7),
  reading('m1', '2026-11-30', 6150.5),
  reading('m2', '2026-10-31', 1234.5),
  reading('m2', '2026-11-30', 1351.5),
  reading('m3', '2026-10-31', 1021.2),
  reading('m3', '2026-11-30', 1085.9),
];

List<Map<String, dynamic>> sampleFees() => [
  fee('fe', 'Tiền điện', 1, RFee.meter, 4000, meterType: 1),
  fee('fw', 'Tiền nước', 2, RFee.fixed, 400000),
  fee('fn', 'Mạng', 3, RFee.fixed, 231000, allocation: RFee.equal),
  fee('fl', 'Thang máy', 4, RFee.fixed, 400000),
  fee('fb', 'Bảo dưỡng', 5, RFee.fixed, 600000),
];

RentalData data({
  List<Map<String, dynamic>>? floors,
  List<Map<String, dynamic>>? meters,
  List<Map<String, dynamic>>? readings,
  List<Map<String, dynamic>> tenants = const [],
  List<Map<String, dynamic>> occupancies = const [],
  List<Map<String, dynamic>>? fees,
  List<Map<String, dynamic>> periods = const [],
  List<Map<String, dynamic>> statements = const [],
  List<Map<String, dynamic>> bills = const [],
  List<Map<String, dynamic>> allocations = const [],
  Map<String, Map<String, dynamic>> transactions = const {},
}) => RentalData(
  property: RProperty({'id': prop, 'name': 'Nhà Cầu Giấy'}),
  floors: (floors ?? [floor('f1', 1), floor('f2', 2), floor('f3', 3)]).map(RFloor.new).toList(),
  meters: (meters ?? [meter('m1', 'f1'), meter('m2', 'f2'), meter('m3', 'f3')]).map(RMeter.new).toList(),
  readings: (readings ?? sampleReadings()).map(RReading.new).toList(),
  tenants: {for (final t in tenants) t['id'] as String: RTenant(t)},
  occupancies: occupancies.map(ROccupancy.new).toList(),
  fees: (fees ?? sampleFees()).map(RFee.new).toList(),
  periods: periods.map(RPeriod.new).toList(),
  statements: statements.map(RStatement.new).toList(),
  bills: bills.map(RBill.new).toList(),
  allocations: allocations.map(RAllocation.new).toList(),
  transactions: transactions,
);

int electricOf(StatementPreview s) => s.lines.firstWhere((l) => l.templateId == 'fe').amount;
int kwhOf(StatementPreview s) =>
    (s.lines.firstWhere((l) => l.templateId == 'fe').detail['meters'] as List).fold(0, (a, m) => a + milliOf((m as Map)['consumption']));

void main() {
  group('Số thập phân', () {
    test('RS-T015 6150.5 và 6150,5 cùng giá trị; RS-T018 trống khác 0; RS-T017 bằng nhau = 0', () {
      expect(parseDec('6150.5').milli, 6150500);
      expect(parseDec('6150,5').milli, 6150500);
      expect(parseDec(' 6150,50 ').milli, 6150500);
      expect(parseDec('').isEmpty, isTrue);
      expect(parseDec('').milli, isNull);
      expect(parseDec('0').milli, 0);
      final u = meterUsage(
        RMeter(meter('m1', 'f1')),
        [RReading(reading('m1', '2026-10-31', 10)), RReading(reading('m1', '2026-11-30', 10))],
        nov,
        DateTime(2026, 11, 30),
      );
      expect(u.error, isNull);
      expect(u.consumptionMilli, 0);
    });

    test('RS-T016 chặn chuỗi mơ hồ / âm / quá số lẻ / tràn', () {
      for (final bad in ['6.150,5', '1.234.5', '1,234,5', '-1', 'abc', '1e5', '12,', '1,2345', '9999999999999999']) {
        expect(parseDec(bad).ok, isFalse, reason: bad);
        expect(parseDec(bad).error, isNotNull, reason: bad);
      }
    });

    test('RS-T026 khứ hồi JSON (double chở dữ liệu) không mất số', () {
      for (final v in [5342.7, 6150.5, 1085.9, 0.001, 123456789.123]) {
        expect(milliOf(jsonDecode(jsonEncode(milliToJson(milliOf(v))))), milliOf(v));
      }
      expect(milliToJson(6150500), 6150.5);
      expect(fmtMilli(6150500), '6150,5');
      expect(fmtMilli(807800), '807,8');
    });

    test('RS-T027 làm tròn half-up và chia phần lẻ luôn khớp tổng', () {
      expect(moneyOf(1500, 1000 * 1000), 1500); // 1,5 kWh × 1.000 đ
      expect(moneyOf(1, 500 * 1000), 1); // 0,001 × 500 = 0,5 → 1 (half-up)
      expect(moneyOf(1, 499 * 1000), 0);
      expect(splitByWeights(231000, [1, 1]), [115500, 115500]);
      expect(splitByWeights(100, [1, 1, 1]), [34, 33, 33]);
      expect(splitByWeights(100, [1, 1, 1])!.reduce((a, b) => a + b), 100);
      expect(splitByWeights(10, [0, 0]), isNull, reason: 'RS-T035 không chia cho 0');
    });

    test('RS-T043 số tiền bằng chữ', () {
      expect(vndInWords(5589000), 'Năm triệu năm trăm tám mươi chín nghìn đồng');
      expect(vndInWords(3958000), 'Ba triệu chín trăm năm mươi tám nghìn đồng');
      expect(vndInWords(231000), 'Hai trăm ba mươi mốt nghìn đồng');
      expect(vndInWords(1005), 'Một nghìn không trăm lẻ năm đồng');
      expect(vndInWords(15), 'Mười lăm đồng');
      expect(vndInWords(24), 'Hai mươi tư đồng');
      expect(vndInWords(0), 'Không đồng');
      expect(vndInWords(1000000000), 'Một tỷ đồng');
    });
  });

  group('Phiếu theo sổ thực tế', () {
    StatementPreview only(RentalData d) => previewPeriod(d, nov).statements.single;

    test('RS-T004 thuê tầng 1: 807,8 kWh, 3.231.200 đ', () {
      final d = data(tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1')]);
      final s = only(d);
      expect(kwhOf(s), 807800);
      expect(electricOf(s), 3231200);
    });

    test('RS-T005 tầng 2+3: 181,7 kWh, 726.800 đ; RS-T006 tầng 1+3: 872,5 kWh, 3.490.000 đ', () {
      var s = only(data(tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f2'), occ('t1', 'f3')]));
      expect(kwhOf(s), 181700);
      expect(electricOf(s), 726800);
      s = only(data(tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1'), occ('t1', 'f3')]));
      expect(kwhOf(s), 872500);
      expect(electricOf(s), 3490000);
    });

    test('RS-T007/T028/T042 nguyên căn: 989,5 kWh, 3.958.000 đ, tổng 5.589.000 đ, một phiếu gom 3 tầng', () {
      final s = only(data(tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1'), occ('t1', 'f2'), occ('t1', 'f3')]));
      expect(kwhOf(s), 989500);
      expect(electricOf(s), 3958000);
      expect((s.lines.first.detail['meters'] as List).length, 3);
      expect(s.total, 5589000);
      expect(s.blockers, isEmpty);
    });

    test('RS-T008/T030/T032 hai người thuê riêng: không trùng tầng, mạng chia 231.000, phí mỗi người tính một lần', () {
      final p = previewPeriod(data(tenants: [tenant('t1', 'A'), tenant('t2', 'B')], occupancies: [occ('t1', 'f1'), occ('t2', 'f2'), occ('t2', 'f3')]), nov);
      final a = p.statements.firstWhere((s) => s.tenant.id == 't1'), b = p.statements.firstWhere((s) => s.tenant.id == 't2');
      expect(electricOf(a), 3231200);
      expect(electricOf(b), 726800);
      int net(StatementPreview s) => s.lines.firstWhere((l) => l.templateId == 'fn').amount;
      expect(net(a) + net(b), 231000);
      expect(a.lines.firstWhere((l) => l.templateId == 'fw').amount, 400000);
      expect(b.lines.firstWhere((l) => l.templateId == 'fw').amount, 400000, reason: 'mỗi người thuê một lần dù thuê 2 tầng');
    });

    test('RS-T031 phí mỗi tầng nhân đúng số tầng; RS-T034 chia theo số người / tiêu thụ', () {
      final fees = [
        fee('fe', 'Tiền điện', 1, RFee.meter, 4000, meterType: 1),
        fee('ff', 'Vệ sinh', 6, RFee.quantity, 50000, allocation: RFee.perFloor),
        fee('fh', 'Nước', 2, RFee.fixed, 300000, allocation: RFee.byHeadcount),
        fee('fc', 'Điện chung', 9, RFee.fixed, 100000, allocation: RFee.byConsumption, meterType: 1),
      ];
      final p = previewPeriod(
        data(
          fees: fees,
          tenants: [tenant('t1', 'A'), tenant('t2', 'B')],
          occupancies: [occ('t1', 'f1', headcount: 1), occ('t2', 'f2', headcount: 2), occ('t2', 'f3', headcount: 2)],
        ),
        nov,
      );
      int line(String t, String f) => p.statements.firstWhere((s) => s.tenant.id == t).lines.firstWhere((l) => l.templateId == f).amount;
      expect(line('t1', 'ff'), 50000);
      expect(line('t2', 'ff'), 100000);
      expect(line('t1', 'fh'), 100000);
      expect(line('t2', 'fh'), 200000);
      // 807,8 : 181,7 → 81.636 / 18.364 (tổng 100.000)
      expect(line('t1', 'fc') + line('t2', 'fc'), 100000);
      expect(line('t1', 'fc'), 81637);
    });

    test('RS-T033 tỷ lệ vượt 100% bị chặn; dưới 100% chủ nhà chịu phần còn lại', () {
      var p = previewPeriod(
        data(
          fees: [
            fee('fr', 'Bảo vệ', 9, RFee.fixed, 100000, allocation: RFee.byRatio, ratios: {'t1': 70, 't2': 40}),
          ],
          tenants: [tenant('t1', 'A'), tenant('t2', 'B')],
          occupancies: [occ('t1', 'f1'), occ('t2', 'f2')],
        ),
        nov,
      );
      expect(p.blockers.join(), contains('vượt 100%'));
      p = previewPeriod(
        data(
          fees: [
            fee('fr', 'Bảo vệ', 9, RFee.fixed, 100000, allocation: RFee.byRatio, ratios: {'t1': 50, 't2': 30}),
          ],
          tenants: [tenant('t1', 'A'), tenant('t2', 'B')],
          occupancies: [occ('t1', 'f1'), occ('t2', 'f2')],
        ),
        nov,
      );
      expect(p.statements.map((s) => s.total).toList(), [50000, 30000]);
      expect(p.warnings.join(), contains('chủ nhà chịu 20%'));
    });

    test('RS-T035 không chia cho 0: theo số người khi mọi người 0 → không tính, cảnh báo', () {
      final p = previewPeriod(
        data(
          fees: [fee('fh', 'Nước', 2, RFee.fixed, 300000, allocation: RFee.byHeadcount)],
          tenants: [tenant('t1', 'A')],
          occupancies: [occ('t1', 'f1', headcount: 0)],
        ),
        nov,
      );
      expect(p.statements.single.total, 0);
      expect(p.statements.single.blockers, isNotEmpty);
    });

    test('RS-T036 phí chu kỳ 3 tháng chỉ vào đúng kỳ', () {
      final fees = [fee('fq', 'Bảo dưỡng quý', 5, RFee.fixed, 600000, cycle: 3, start: '2026-11-01')];
      final d = data(fees: fees, tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1')]);
      expect(previewPeriod(d, nov).statements.single.total, 600000);
      expect(previewPeriod(d, DateTime(2026, 12)).statements.single.total, 0);
      expect(previewPeriod(d, DateTime(2027, 2)).statements.single.total, 600000);
      expect(previewPeriod(d, DateTime(2026, 10)).statements.single.total, 0);
    });

    test('RS-T037 phần trăm chỉ tính trên khoản không phải phần trăm', () {
      final fees = [
        ...sampleFees(),
        fee('fp', 'Phí quản lý', 9, RFee.percent, 10, base: ['fw', 'fl']),
      ];
      final s = only(data(fees: fees, tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1')]));
      expect(s.lines.firstWhere((l) => l.templateId == 'fp').amount, 80000);
    });

    test('RS-T023 đổi đơn giá giữa các kỳ giữ lịch sử', () {
      final fees = [
        fee(
          'fe',
          'Tiền điện',
          1,
          RFee.meter,
          4000,
          meterType: 1,
          history: [
            {'from': '2026-01', 'amount': 3500},
            {'from': '2026-12', 'amount': 4200},
          ],
        ),
      ];
      final d = data(fees: fees, tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1')]);
      expect(electricOf(previewPeriod(d, nov).statements.single), moneyOf(807800, 3500000));
      expect(RFee(fees.first).amountMilliFor(DateTime(2027, 1)), 4200000);
    });

    test('RS-T010 tầng trống / chủ nhà dùng không tạo phiếu', () {
      final p = previewPeriod(data(tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1')]), nov);
      expect(p.statements.length, 1);
      expect(previewPeriod(data(), nov).statements, isEmpty);
    });

    test('RS-T041 thiếu chỉ số mới → chặn phát hành', () {
      final r = sampleReadings()..removeWhere((x) => x['meterId'] == 'm1' && x['readOn'] == '2026-11-30');
      final s = only(data(readings: r, tenants: [tenant('t1', 'A')], occupancies: [occ('t1', 'f1')]));
      expect(s.blockers.join(), contains('Chưa nhập chỉ số mới'));
    });
  });

  group('Công tơ', () {
    final m = RMeter(meter('m1', 'f1', rollover: 9999.9));
    final end = DateTime(2026, 11, 30);
    test('RS-T019 chỉ số giảm → yêu cầu xử lý, không lấy trị tuyệt đối', () {
      final u = meterUsage(m, [RReading(reading('m1', '2026-10-31', 500)), RReading(reading('m1', '2026-11-30', 100))], nov, end);
      expect(u.error, contains('Chỉ số giảm'));
      expect(u.consumptionMilli, 0);
    });

    test('RS-T020 thay công tơ: cộng hai đoạn', () {
      final u = meterUsage(
        m,
        [
          RReading(reading('m1', '2026-10-31', 500)),
          RReading(reading('m1', '2026-11-15', 620, kind: RReading.oldMeterFinal)),
          RReading(reading('m1', '2026-11-15', 0, kind: RReading.newMeterStart)),
          RReading(reading('m1', '2026-11-30', 30.5)),
        ],
        nov,
        end,
      );
      expect(u.error, isNull);
      expect(u.segments.length, 2);
      expect(u.consumptionMilli, 150500);
    });

    test('RS-T021 quay vòng theo giới hạn đã cấu hình', () {
      final u = meterUsage(
        m,
        [RReading(reading('m1', '2026-10-31', 9990)), RReading(reading('m1', '2026-11-30', 5.1, kind: RReading.afterRollover))],
        nov,
        end,
      );
      expect(u.consumptionMilli, 15000); // 9999,9 − 9990 + 5,1
      final noLimit = meterUsage(
        RMeter(meter('m1', 'f1')),
        [RReading(reading('m1', '2026-10-31', 9990)), RReading(reading('m1', '2026-11-30', 5, kind: RReading.afterRollover))],
        nov,
        end,
      );
      expect(noLimit.error, isNotNull);
    });

    test('RS-T022 kỳ bỏ trống: lấy mốc thực, cảnh báo, không giả lập', () {
      final u = meterUsage(m, [RReading(reading('m1', '2026-08-31', 100)), RReading(reading('m1', '2026-11-30', 400))], nov, end);
      expect(u.consumptionMilli, 300000);
      expect(u.warning, contains('31/08/2026'));
    });

    test('RS-T024 công tơ tổng và con cùng tính thu → chặn', () {
      final d = data(
        meters: [
          meter('main', 'f1'),
          meter('m1', 'f1', parent: 'main'),
        ],
        readings: [reading('main', '2026-10-31', 0), reading('main', '2026-11-30', 10), reading('m1', '2026-10-31', 0), reading('m1', '2026-11-30', 10)],
        tenants: [tenant('t1', 'A')],
        occupancies: [occ('t1', 'f1')],
      );
      expect(previewPeriod(d, nov).blockers.join(), contains('Công tơ tổng'));
      // Tổng chỉ để đối chiếu → không cộng
      final d2 = data(
        meters: [
          meter('main', 'f1', billing: false),
          meter('m1', 'f1', parent: 'main'),
        ],
        readings: [reading('main', '2026-10-31', 0), reading('main', '2026-11-30', 10), reading('m1', '2026-10-31', 0), reading('m1', '2026-11-30', 10)],
        tenants: [tenant('t1', 'A')],
        occupancies: [occ('t1', 'f1')],
      );
      expect(electricOf(previewPeriod(d2, nov).statements.single), 40000);
    });

    test('RS-T003 một tầng hai công tơ: tổng đúng', () {
      final d = data(
        meters: [meter('m1', 'f1'), meter('m1b', 'f1')],
        readings: [...sampleReadings(), reading('m1b', '2026-10-31', 10), reading('m1b', '2026-11-30', 20)],
        tenants: [tenant('t1', 'A')],
        occupancies: [occ('t1', 'f1')],
      );
      expect(kwhOf(previewPeriod(d, nov).statements.single), 817800);
    });

    test('RS-T012 bàn giao giữa tháng chia đúng đoạn đo; RS-T013 thiếu chỉ số bàn giao không giả số', () {
      final occs = [occ('t1', 'f1', to: '2026-11-15'), occ('t2', 'f1', from: '2026-11-16')];
      final withHandover = [...sampleReadings(), reading('m1', '2026-11-15', 5700.0, kind: RReading.handover)];
      final p = previewPeriod(data(readings: withHandover, tenants: [tenant('t1', 'A'), tenant('t2', 'B')], occupancies: occs), nov);
      int kwh(String t) => kwhOf(p.statements.firstWhere((s) => s.tenant.id == t));
      expect(kwh('t1'), 357300); // 5342,7 → 5700
      expect(kwh('t2'), 450500); // 5700 → 6150,5
      final p2 = previewPeriod(data(tenants: [tenant('t1', 'A'), tenant('t2', 'B')], occupancies: occs), nov);
      expect(p2.blockers.join(), contains('thiếu chỉ số bàn giao'));
    });

    test('RS-T009 chồng lấn phạm vi thuê bị phát hiện', () {
      final existing = [ROccupancy(occ('t1', 'f1', from: '2026-01-01'))];
      expect(occupancyConflict(existing, tenantId: 't2', floorId: 'f1', from: DateTime(2026, 11, 1)), 't1');
      expect(occupancyConflict(existing, tenantId: 't2', floorId: 'f2', from: DateTime(2026, 11, 1)), isNull);
      final ended = [ROccupancy(occ('t1', 'f1', from: '2026-01-01', to: '2026-10-31'))];
      expect(occupancyConflict(ended, tenantId: 't2', floorId: 'f1', from: DateTime(2026, 11, 1)), isNull);
    });
  });

  group('Quyết toán', () {
    const lines = [
      {'key': 'fe', 'name': 'Điện', 'group': 1, 'amount': 3958000},
      {'key': 'fw', 'name': 'Nước', 'group': 2, 'amount': 400000},
      {'key': 'fn', 'name': 'Mạng', 'group': 3, 'amount': 231000},
      {'key': 'fl', 'name': 'Thang máy', 'group': 4, 'amount': 400000},
      {'key': 'fb', 'name': 'Bảo dưỡng', 'group': 5, 'amount': 600000},
    ];
    final period = {'id': 'pr', 'propertyId': prop, 'period': '2026-11-01', 'startDate': '2026-11-01', 'endDate': '2026-11-30', 'status': 1, 'revision': 0};
    Map<String, dynamic> stmt({int status = 2}) => {
      'id': 's1',
      'periodId': 'pr',
      'tenantId': 't1',
      'status': status,
      'revision': 1,
      'total': 5589000,
      'linesJson': jsonEncode(lines),
    };
    List<Map<String, dynamic>> bills5() => [
      {'id': 'b1', 'periodId': 'pr', 'feeGroup': 1, 'amount': 3520000, 'dataStatus': 1},
      {'id': 'b2', 'periodId': 'pr', 'feeGroup': 2, 'amount': 465000, 'dataStatus': 1},
      {'id': 'b3', 'periodId': 'pr', 'feeGroup': 3, 'amount': 231000, 'dataStatus': 1},
      {'id': 'b4', 'periodId': 'pr', 'feeGroup': 4, 'amount': 400000, 'dataStatus': 1},
      {'id': 'b5', 'periodId': 'pr', 'feeGroup': 5, 'amount': 550000, 'dataStatus': 1},
    ];
    Map<String, dynamic> alloc(String id, String tx, int type, String target, int amount) => {
      'id': id,
      'transactionId': tx,
      'targetType': type,
      'targetId': target,
      'periodId': 'pr',
      'amount': amount,
    };

    RentalData d({
      List<Map<String, dynamic>>? bills,
      List<Map<String, dynamic>> allocs = const [],
      Map<String, Map<String, dynamic>> txs = const {},
      int stmtStatus = 2,
    }) => data(
      tenants: [tenant('t1', 'A')],
      occupancies: [occ('t1', 'f1'), occ('t1', 'f2'), occ('t1', 'f3')],
      periods: [period],
      statements: [stmt(status: stmtStatus)],
      bills: bills ?? bills5(),
      allocations: allocs,
      transactions: txs,
    );

    test('RS-T051 thu đủ, trả đủ 5.166.000 → dư 423.000; đối soát từng phí', () {
      final x = d(
        allocs: [alloc('a1', 'tin', 1, 's1', 5589000), for (final (i, b) in bills5().indexed) alloc('ab$i', 'tout', 2, b['id'] as String, b['amount'] as int)],
        txs: {
          'tin': {'id': 'tin'},
          'tout': {'id': 'tout'},
        },
      );
      final f = settlementOf(x, x.periods.single);
      expect(f.a, 5589000);
      expect(f.b, 5166000);
      expect(f.obligationDiff, 423000);
      expect(f.cashHeld, 423000);
      expect(f.flowsComplete, isTrue);
      final rec = groupReconciliation(x, x.periods.single);
      expect([for (final g in rec) g.$2 - g.$3], [438000, -65000, 0, 0, 50000]);
    });

    test('RS-T052/T053 thu 4 triệu, trả đủ: tiền giữ −1.166.000, còn phải thu 1.589.000, chênh lệch nghĩa vụ vẫn +423.000', () {
      final x = d(
        allocs: [alloc('a1', 'tin', 1, 's1', 4000000), for (final (i, b) in bills5().indexed) alloc('ab$i', 'tout', 2, b['id'] as String, b['amount'] as int)],
        txs: {
          'tin': {'id': 'tin'},
          'tout': {'id': 'tout'},
        },
      );
      final f = settlementOf(x, x.periods.single);
      expect(f.cashHeld, -1166000);
      expect(f.dueRemaining, 1589000);
      expect(f.obligationDiff, 423000);
      expect(f.flowsComplete, isFalse);
    });

    test('RS-T054 thu đủ, chưa trả điện: tiền giữ ≠ dư (dòng tiền chưa hoàn tất)', () {
      final x = d(
        allocs: [alloc('a1', 'tin', 1, 's1', 5589000)],
        txs: {
          'tin': {'id': 'tin'},
        },
      );
      final f = settlementOf(x, x.periods.single);
      expect(f.cashHeld, 5589000);
      expect(f.billUnpaid, 5166000);
      expect(f.obligationDiff, 423000);
      expect(f.flowsComplete, isFalse);
    });

    test('RS-T049/T058 thiếu hoá đơn: chênh lệch chưa xác định, không cho quyết toán; xác nhận "không phát sinh" khác 0', () {
      final missing = bills5()..removeAt(1);
      var f = settlementOf(d(bills: missing), d(bills: missing).periods.single);
      expect(f.obligationDiff, isNull);
      expect(f.provisionalDiff, 5589000 - (5166000 - 465000));
      expect(f.missingGroups, [2]);
      expect(f.canSettle, isFalse);
      final confirmed = [
        ...missing,
        {'id': 'b2', 'periodId': 'pr', 'feeGroup': 2, 'amount': 0, 'dataStatus': 2},
      ];
      f = settlementOf(d(bills: confirmed), d(bills: confirmed).periods.single);
      expect(f.billsComplete, isTrue);
      expect(f.obligationDiff, 5589000 - 4701000);
    });

    test('RS-T048 một phí nhiều hoá đơn cộng đúng; RS-T055 chi vượt thu → âm', () {
      final many = [
        ...bills5(),
        {'id': 'b6', 'periodId': 'pr', 'feeGroup': 1, 'amount': 1000000, 'dataStatus': 1},
      ];
      final f = settlementOf(d(bills: many), d(bills: many).periods.single);
      expect(f.b, 6166000);
      expect(f.obligationDiff, -577000);
    });

    test('RS-T056/T057 thu thừa và trả trước theo dõi riêng', () {
      final x = d(
        allocs: [alloc('a1', 'tin', 1, 's1', 6000000), alloc('a2', 'tout', 2, 'b1', 4000000)],
        txs: {
          'tin': {'id': 'tin'},
          'tout': {'id': 'tout'},
        },
      );
      final f = settlementOf(x, x.periods.single);
      expect(f.overpaid, 411000);
      expect(f.prepaid, 0);
      expect(f.billUnpaid, 5166000 - 4000000);
      final rec = groupReconciliation(x, x.periods.single).first;
      expect(rec.$4, 4000000); // trả hoá đơn điện 4tr > 3,52tr: trả thừa nằm trong nhóm điện
    });

    test('RS-T066 phiếu nháp không tính phải thu; RS-T074 giao dịch liên kết bị xoá → không tính tiền, báo mồ côi', () {
      var f = settlementOf(d(stmtStatus: 1), d(stmtStatus: 1).periods.single);
      expect(f.a, 0);
      expect(f.draftCount, 1);
      expect(f.canSettle, isFalse);
      final x = d(allocs: [alloc('a1', 'gone', 1, 's1', 5589000)]);
      f = settlementOf(x, x.periods.single);
      expect(f.r, 0);
      expect(f.orphanCount, 1);
    });

    test('RS-T077 tiền thuê tách khỏi quyết toán dịch vụ', () {
      final withRent = [
        ...lines,
        {'key': 'rent', 'name': 'Tiền nhà', 'group': 7, 'amount': 8000000},
      ];
      final x = data(
        tenants: [tenant('t1', 'A')],
        periods: [period],
        statements: [
          {'id': 's1', 'periodId': 'pr', 'tenantId': 't1', 'status': 2, 'revision': 1, 'total': 13589000, 'linesJson': jsonEncode(withRent)},
        ],
        bills: bills5(),
        allocations: [alloc('a1', 'tin', 1, 's1', 13589000)],
        transactions: {
          'tin': {'id': 'tin'},
        },
      );
      final f = settlementOf(x, x.periods.single);
      expect(f.a, 5589000);
      expect(f.rentDue, 8000000);
      expect(f.rentReceived, 8000000);
      expect(f.obligationDiff, 423000);
    });

    test('RS-T065/T100 lũy kế chỉ cộng kỳ đã quyết toán, mỗi kỳ một lần', () {
      final x = data(
        periods: [
          {
            ...period,
            'id': 'p10',
            'period': '2026-10-01',
            'status': 2,
            'settlementJson': jsonEncode({'diff': 100000}),
          },
          {
            ...period,
            'id': 'p11',
            'period': '2026-11-01',
            'status': 2,
            'settlementJson': jsonEncode({'diff': 423000}),
          },
          {...period, 'id': 'p12', 'period': '2026-12-01', 'status': 1},
        ],
      );
      final c = cumulativeDiff(x);
      expect(c.total, 523000);
      expect(c.settledCount, 2);
      expect(c.unsettled.single.id, 'p12');
    });

    test('RS-T044 nội dung chia sẻ không lộ hoá đơn / chênh lệch; có số tiền bằng chữ', () {
      final x = d();
      final text = statementShareText(x, x.statements.single);
      expect(text, contains('5.589.000'));
      expect(text, contains('Năm triệu năm trăm tám mươi chín nghìn đồng'));
      expect(text.contains('3.520.000'), isFalse);
      expect(text.contains('423'), isFalse);
      expect(text.toLowerCase().contains('chênh lệch'), isFalse);
    });

    test('RS-T101 gợi ý mức thu: cần ≥ 3 kỳ, nêu số mẫu', () {
      final periods = [
        for (var m = 6; m <= 10; m++) {...period, 'id': 'p$m', 'period': '2026-${m.toString().padLeft(2, '0')}-01'},
      ];
      final bills = [
        for (var m = 6; m <= 10; m++) {'id': 'w$m', 'periodId': 'p$m', 'feeGroup': 2, 'amount': 400000 + m * 10000, 'dataStatus': 1},
      ];
      final s = suggestRate(data(periods: periods, bills: bills), 2)!;
      expect(s.samples, 5);
      expect(s.amount, 480000);
      expect(suggestRate(data(periods: periods.take(2).toList(), bills: bills.take(2).toList()), 2), isNull);
    });

    test('RS-T040 Id kỳ / phiếu tất định', () {
      expect(rentalPeriodId('p1', DateTime(2026, 11, 5)), rentalPeriodId('p1', DateTime(2026, 11)));
      expect(rentalPeriodId('p1', DateTime(2026, 11)), isNot(rentalPeriodId('p1', DateTime(2026, 12))));
      expect(rentalStatementId('x', 't1'), rentalStatementId('x', 't1'));
    });
  });
}
