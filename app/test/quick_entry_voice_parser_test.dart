// Nhập nhanh bằng giọng nói (1B) — bảng số tiền mục 3 của kế hoạch, viết TRƯỚC bộ đọc số nói. Chỉ kiểm bản chữ giả lập: độ chính xác
// nhận diện của điện thoại không kiểm được ở đây.
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_parser.dart';
import 'package:lht_money/data/quick_entry/spoken_amount.dart';

/// Thứ Năm 24/12/2026, 20:15.
final now = DateTime(2026, 12, 24, 20, 15);

const accounts = [QuickAccount('cash', 'Tiền mặt', 'VND', isCash: true), QuickAccount('bidv', 'BIDV', 'VND'), QuickAccount('usd', 'Ví đô', 'USD')];

const categories = [
  QuickCategory('an', 'Ăn uống', 1),
  QuickCategory('caphe', 'Cà phê', 1),
  QuickCategory('xang', 'Xăng xe', 1),
  QuickCategory('khac', 'Khác', 1),
  QuickCategory('luong', 'Lương', 2),
];

QuickContext ctx() => QuickContext(now: now, accounts: accounts, categories: categories, defaultAccountId: 'cash');

QuickParse say(String text) {
  var n = 0;
  return parseSpokenEntry(text, ctx(), newId: () => 'v${++n}');
}

QuickParse typed(String text) {
  var n = 0;
  return parseQuickEntry(text, ctx(), newId: () => 'l${++n}');
}

DraftLine one(String text) {
  final r = say(text);
  expect(r.lines, hasLength(1), reason: '$text → ${r.lines.map((l) => (l.note, l.amount)).toList()}');
  return r.lines.single;
}

List<double?> amounts(String text) => [for (final l in say(text).lines) l.amount];

/// Dòng phải hỏi lại số tiền: chưa có số, có lý do, và (nếu có) đủ các lựa chọn [choices].
void asks(DraftLine l, [List<double> choices = const []]) {
  expect(l.amount, isNull, reason: '${l.note}: không được tự đoán');
  expect(l.needs, contains(DraftNeed.amount));
  expect(l.amountChoices, containsAll(choices));
}

/// Đọc [n] (< 1 tỷ, chẵn nghìn) thành chữ như người Việt nói, để kiểm tra khứ hồi.
String words(int n, {bool south = false}) {
  const d = ['không', 'một', 'hai', 'ba', 'bốn', 'năm', 'sáu', 'bảy', 'tám', 'chín'];
  String below(int v, bool lead) {
    final h = v ~/ 100, t = v ~/ 10 % 10, u = v % 10;
    return [
      if (h > 0 || !lead) '${d[h]} trăm',
      if (t == 1) 'mười' else if (t > 1) '${d[t]} mươi' else if (u > 0 && (h > 0 || !lead)) south ? 'lẻ' : 'linh',
      if (u > 0)
        t > 1 && u == 1
            ? 'mốt'
            : t > 0 && u == 5
            ? 'lăm'
            : d[u],
    ].join(' ');
  }

  final m = n ~/ 1000000, k = n ~/ 1000 % 1000;
  return [if (m > 0) '${below(m, true)} triệu', if (k > 0) '${below(k, m == 0)} ${south ? 'ngàn' : 'nghìn'}'].join(' ');
}

void main() {
  group('Bảng mục 3 của kế hoạch', () {
    test('câu nghiệm thu: đúng 3 khoản chi, tổng 185.000', () {
      const s = 'Sáng ăn phở ba mươi lăm nghìn, trưa ăn cơm năm mươi nghìn, chiều đổ xăng một trăm nghìn';
      for (final text in [s, '$s.', s.replaceAll(',', ''), s.toLowerCase()]) {
        final r = say(text);
        expect(r.lines.map((l) => (l.note, l.amount, l.type)), [('Ăn phở', 35000.0, 1), ('Ăn cơm', 50000.0, 1), ('Đổ xăng', 100000.0, 1)], reason: text);
        expect(r.lines.every((l) => l.source == EntrySource.voice), isTrue);
        expect(r.lines.every((l) => l.timeApprox && l.needs.isEmpty), isTrue, reason: 'sáng / trưa / chiều chỉ là giờ đề xuất');
      }
    });
    test('cà phê hai mươi lăm nghìn / hai mươi lăm ngàn / 25 nghìn', () {
      for (final s in ['cà phê hai mươi lăm nghìn', 'cà phê hai mươi lăm ngàn', 'cà phê 25 nghìn', 'cà phê hai lăm nghìn']) {
        final l = one(s);
        expect((l.note, l.amount, l.type), ('Cà phê', 25000, 1), reason: s);
      }
    });
    test('gửi xe năm nghìn, ăn trưa bốn mươi lăm nghìn → hai khoản, tổng 50.000', () {
      final r = say('gửi xe năm nghìn, ăn trưa bốn mươi lăm nghìn');
      expect(r.lines.map((l) => (l.note, l.amount)), [('Gửi xe', 5000.0), ('Ăn trưa', 45000.0)]);
    });
    test('một trăm linh năm nghìn / một trăm lẻ năm ngàn', () {
      expect(one('ăn tối một trăm linh năm nghìn').amount, 105000);
      expect(one('ăn tối một trăm lẻ năm ngàn').amount, 105000);
    });
    test('thu lương mười hai triệu rưỡi → thu 12.500.000', () {
      final l = one('thu lương mười hai triệu rưỡi');
      expect((l.type, l.amount), (2, 12500000));
    });
    test('mua đồ một triệu hai trăm năm mươi nghìn → chi 1.250.000', () {
      final l = one('mua đồ một triệu hai trăm năm mươi nghìn');
      expect((l.type, l.amount), (1, 1250000));
    });
    test('ăn sáng 35.000 đồng, đổ xăng 100k → giữ cách hiểu số cũ', () {
      expect(amounts('ăn sáng 35.000 đồng, đổ xăng 100k'), [35000, 100000]);
    });
    test('hôm qua lúc 7 giờ 30 ăn phở ba mươi lăm nghìn → một khoản, giờ không thành tiền', () {
      for (final s in [
        'hôm qua lúc 7 giờ 30 ăn phở ba mươi lăm nghìn',
        'hôm qua lúc bảy giờ ba mươi ăn phở ba mươi lăm nghìn',
        'hôm qua lúc bảy giờ rưỡi ăn phở 35 nghìn',
      ]) {
        final l = one(s);
        expect((l.amount, l.at, l.timeApprox), (35000, DateTime(2026, 12, 23, 7, 30), false), reason: s);
        expect(l.note, 'Ăn phở', reason: s);
      }
    });
    test('mua 2 chai nước tổng ba mươi nghìn → 30.000, không nhân đôi', () {
      for (final s in ['mua 2 chai nước tổng ba mươi nghìn', 'mua hai chai nước tổng ba mươi nghìn', 'mua hai chai nước ba mươi nghìn']) {
        expect(one(s).amount, 30000, reason: s);
      }
    });
    test('nhiều cách hiểu → hiện câu gốc, chờ xác nhận', () {
      final pho = one('ăn phở ba lăm');
      asks(pho, [35000]);
      expect(pho.needs[DraftNeed.amount], contains('ba lăm'));
      expect(pho.note, 'Ăn phở');
      final cf = one('cà phê hai lăm');
      asks(cf, [25000]);
      expect(cf.needs[DraftNeed.amount], contains('hai lăm'));
      final tr = one('mua áo một triệu hai');
      asks(tr, [1200000]);
      expect(tr.needs[DraftNeed.amount], contains('một triệu hai'));
      // Máy trả chữ số cho cùng câu nói: vẫn phải hỏi (gõ tay thì như cũ).
      asks(one('mua áo 1 triệu 2'), [1200000]);
      expect(typed('mua áo 1 triệu 2').lines.single.amount, 1200000);
    });
    test('chuyển 500 nghìn từ BIDV sang tiền mặt → chuyển nội bộ, không phải chi', () {
      for (final s in ['chuyển 500 nghìn từ BIDV sang tiền mặt', 'chuyển năm trăm nghìn từ BIDV sang tiền mặt']) {
        final l = one(s);
        expect((l.type, l.amount, l.accountId, l.toAccountId), (3, 500000, 'bidv', 'cash'), reason: s);
        expect(l.needs, isEmpty);
      }
      final unsure = one('chuyển năm trăm nghìn');
      expect(unsure.needs, contains(DraftNeed.type), reason: 'chưa rõ ví nhận: phải chọn loại, không tự tính là chi');
    });
    test('ăn 35 nghìn rồi trả 50 nghìn được thối 15 nghìn → cần kiểm tra, không cộng ba khoản', () {
      for (final s in [
        'ăn 35 nghìn rồi trả 50 nghìn được thối 15 nghìn',
        'ăn ba mươi lăm nghìn rồi trả năm mươi nghìn được thối mười lăm nghìn',
        'ăn phở ba mươi lăm nghìn, trả năm mươi nghìn, thối lại mười lăm nghìn',
      ]) {
        asks(one(s), [35000, 50000, 15000]);
      }
      asks(one('trả 50 được thối 15'), [50000, 15000]);
      asks(one('mua rau trả năm mươi được thối mười lăm'), [50000, 15000]);
      // Khoản khác trong cùng câu vẫn tách riêng.
      final r = say('sáng ăn phở ba mươi nghìn, trưa ăn cơm bốn mươi nghìn trả năm mươi nghìn thối mười nghìn');
      expect(r.lines, hasLength(2));
      expect(r.lines.first.amount, 30000);
      asks(r.lines.last, [40000, 50000, 10000]);
    });
    test('số tài khoản, số điện thoại, không có tiền, tiền tệ khác ví → không tự thành khoản lưu được', () {
      for (final s in [
        'số tài khoản một hai ba bốn năm sáu bảy tám chín',
        'số tài khoản 19031234567015',
        'gọi cho mẹ không chín một hai ba bốn năm sáu bảy tám',
        'gọi 0912345678',
        'hôm nay trời đẹp',
        'ăn với ba',
      ]) {
        for (final l in say(s).lines) {
          asks(l);
        }
      }
      final usd = one('mua sách hai mươi đô');
      expect((usd.amount, usd.currency), (20, 'USD'));
      expect(usd.needs, contains(DraftNeed.account), reason: 'ví mặc định là VND: không tự quy đổi');
      for (final s in ['mua quà năm mươi nghìn won', 'mua quà 50 nghìn yên', 'mua quà năm mươi euro', 'mua quà 50.000 won']) {
        asks(one(s));
      }
    });
  });

  group('Đọc số', () {
    const table = <String, double>{
      'mười nghìn': 10000,
      'mười lăm nghìn': 15000,
      'hai mươi nghìn đồng': 20000,
      'hai mươi mốt nghìn': 21000,
      'hai tư nghìn': 24000,
      'chín mươi chín nghìn': 99000,
      'hai chục nghìn': 20000,
      'hai trăm nghìn': 200000,
      'ba trăm rưỡi nghìn': 350000,
      'chín trăm chín mươi chín nghìn': 999000,
      'năm trăm đồng': 500,
      'hai nghìn năm trăm': 2500,
      'hai nghìn năm trăm đồng': 2500,
      'một triệu': 1000000,
      'ba triệu rưỡi': 3500000,
      'một triệu không trăm năm mươi nghìn': 1050000,
      'một triệu lẻ năm nghìn': 1005000,
      'hai triệu ba trăm bốn mươi lăm nghìn sáu trăm': 2345600,
      'một phẩy năm triệu': 1500000,
      'một tỷ hai trăm triệu': 1200000000,
      '1 triệu hai trăm nghìn': 1200000,
      '1 triệu 200 nghìn': 1200000,
      '2 triệu rưỡi': 2500000,
      '1,5 triệu': 1500000,
      '35.000': 35000,
    };
    table.forEach((s, v) {
      test(s, () => expect(one('mua đồ $s').amount, v));
    });

    test('khứ hồi: mọi số chẵn nghìn tới 1 triệu, và mẫu tới 1 tỷ, đọc ra đúng một giá trị chắc chắn', () {
      void check(int n) {
        for (final south in [false, true]) {
          final text = 'mua đồ ${words(n, south: south)}';
          final r = readSpokenMoney(text);
          expect(r.moneys.map((m) => (m.certain, m.values.join(','))), [(true, '${n.toDouble()}')], reason: text);
        }
      }

      for (var n = 1000; n < 1000000; n += 1000) {
        check(n);
      }
      for (var n = 1000000; n < 1000000000; n += 7919000) {
        check(n);
      }
    });

    test('không dấu', () {
      expect(amounts('sang an pho ba muoi lam nghin, trua an com nam muoi nghin, chieu do xang mot tram nghin'), [35000, 50000, 100000]);
      expect(one('thu luong muoi hai trieu ruoi').amount, 12500000);
      asks(one('an pho ba lam'), [35000]);
    });
    test('NFD như chữ dựng sẵn', () => expect(one('ăn phở ba mươi lăm nghi\u0300n').amount, 35000));

    test('mơ hồ khác', () {
      const cases = <String, List<double>>{
        'mua áo một triệu hai trăm': [1200000],
        'mua áo 1 triệu 200': [1200000],
        'mua áo một triệu hai mươi lăm': [1250000, 1025000],
        'mua xe một tỷ hai': [1200000000],
        'ăn phở ba mươi lăm': [35000],
        'ăn phở 35': [35000],
        'ăn lẩu ba trăm': [300000],
        'ăn vặt ba mươi đến bốn mươi nghìn': [30000, 40000],
        'ăn vặt ba bốn mươi nghìn': [30000, 40000],
        'mua đồ triệu rưỡi': [1500000],
        'mua đồ trăm nghìn': [100000],
        'mua đồ mấy trăm nghìn': [],
        'mua đồ vài chục nghìn': [],
        'mỗi ly ba mươi nghìn': [30000],
        'hai ly cà phê mỗi ly ba mươi nghìn': [30000, 60000],
        'ăn vặt năm mươi nghìn đến sáu mươi nghìn': [50000, 60000],
        'tiền điện tháng mười hai triệu': [12000000, 2000000],
        'cà phê ba mươi năm nghìn': [35000],
        'taxi trăm rưỡi': [150000],
      };
      cases.forEach((s, c) => asks(one(s), c));
    });

    test('vượt giới hạn số → hỏi lại, không cắt', () => asks(one('mua đất chín trăm nghìn tỷ')));

    test('"năm" là năm lịch, "tư" là thứ, tên riêng, số lượng: không thành tiền', () {
      expect(one('năm nay đóng học hai triệu').amount, 2000000);
      expect(one('thứ tư ăn phở ba mươi nghìn').at, DateTime(2026, 12, 23, 20, 15));
      expect(one('thứ năm tuần trước ăn phở ba mươi nghìn').amount, 30000);
      expect(one('thứ tư năm mươi nghìn ăn phở').amount, 50000);
      expect(one('trả anh Ba năm mươi nghìn tiền rau').amount, 50000);
      expect(one('biếu ba năm trăm nghìn').amount, 500000);
      expect(one('trả chị Linh ba mươi nghìn tiền rau').note, contains('Linh'));
      expect(one('ăn ở Hai Bà Trưng năm mươi nghìn').note, 'Ăn ở Hai Bà Trưng');
      expect(one('mua ba mươi quả trứng tổng chín mươi nghìn').amount, 90000);
      expect(one('đổ hai mươi lít xăng năm trăm nghìn').amount, 500000);
      expect(one('uống chè bưởi hai mươi nghìn').note, 'Uống chè bưởi');
    });
    test('ngày nói bằng chữ', () {
      expect(one('ngày hai mươi tháng mười hai ăn phở ba mươi nghìn').at.day, 20);
      final l = one('ngày mười lăm ăn phở ba mươi nghìn');
      expect((l.at.day, l.amount), (15, 30000));
      for (final s in ['ngày 20 tháng 12 năm 2026', 'ngày hai mươi tháng mười hai năm hai nghìn không trăm hai mươi sáu', 'hôm hai mươi tháng mười hai']) {
        final x = one('$s ăn phở ba mươi nghìn');
        expect((x.amount, x.note, x.at.day, x.at.month), (30000, 'Ăn phở', 20, 12), reason: s);
      }
      expect(one('tiền nhà tháng năm ba triệu').amount, 3000000);
    });
    test('giờ rồi tới tiền: "bảy giờ ba mươi nghìn" là 30.000, không phải 7:30', () {
      expect(one('gửi xe lúc bảy giờ ba mươi nghìn').amount, 30000);
      expect(one('gửi xe lúc 7 giờ 30 nghìn').amount, 30000);
    });
  });

  group('Câu không có dấu ngắt', () {
    test('mốc thời gian mở đầu khoản sau', () {
      final r = say('hôm qua ăn phở ba mươi lăm nghìn hôm nay ăn cơm năm mươi nghìn');
      expect(r.lines.map((l) => (l.note, l.amount, l.at.day)), [('Ăn phở', 35000.0, 23), ('Ăn cơm', 50000.0, 24)]);
    });
    test('khoản cuối thiếu đơn vị không bị nuốt', () {
      final r = say('ăn phở ba mươi lăm nghìn cà phê hai lăm');
      expect(r.lines, hasLength(2));
      expect(r.lines.first.amount, 35000);
      asks(r.lines.last, [25000]);
      final d = say('ăn phở 35 cà phê 25');
      expect(d.lines, hasLength(2));
      asks(d.lines.first, [35000]);
      asks(d.lines.last, [25000]);
    });
    test('đọc cả chữ "phẩy"', () => expect(amounts('ăn sáng ba mươi nghìn phẩy ăn trưa năm mươi nghìn'), [30000, 50000]));
    test('ví nhắc một lần vẫn hỏi phạm vi', () {
      final r = say('sáng ăn phở ba mươi lăm nghìn, trưa ăn cơm năm mươi nghìn bằng BIDV');
      expect(r.hints.single.accountIds, ['bidv']);
      expect(r.lines.first.needs, contains(DraftNeed.account));
    });
  });

  test('giới hạn 1.000 ký tự và 20 khoản như nhập gõ', () {
    expect(say('a' * 1001).error, contains('1.000'));
    expect(say(List.filled(21, 'phở ba mươi nghìn').join(', ')).error, contains('20'));
  });

  test('nhập gõ không đổi: chữ số nói bằng chữ vẫn không thành tiền', () {
    for (final s in ['ăn phở ba mươi lăm nghìn', 'cà phê hai lăm', 'mua áo một triệu hai']) {
      final l = typed(s).lines.single;
      expect((l.amount, l.amountChoices.isEmpty, l.source), (null, true, EntrySource.text), reason: s);
      expect(l.needs[DraftNeed.amount], 'Chưa có số tiền');
    }
    expect(typed('ăn 35 nghìn rồi trả 50 nghìn được thối 15 nghìn').lines, hasLength(3), reason: 'hành vi 1A giữ nguyên');
  });
}
