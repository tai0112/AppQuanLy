// Bộ phân tích "Nhập nhanh" (đợt 1A): Dart thuần, đồng hồ giả, ví và danh mục giả.
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_parser.dart';

/// Thứ Năm 24/12/2026, 20:15.
final now = DateTime(2026, 12, 24, 20, 15);

const accounts = [
  QuickAccount('cash', 'Tiền mặt', 'VND', isCash: true),
  QuickAccount('bidv', 'BIDV', 'VND'),
  QuickAccount('momo', 'Ví MoMo', 'VND'),
  QuickAccount('usd', 'Ví đô', 'USD'),
];

const categories = [
  QuickCategory('an', 'Ăn uống', 1),
  QuickCategory('ansang', 'Ăn sáng', 1, parentId: 'an'),
  QuickCategory('antrua', 'Ăn trưa', 1, parentId: 'an'),
  QuickCategory('caphe', 'Cà phê', 1, parentId: 'an'),
  QuickCategory('dilai', 'Đi lại', 1),
  QuickCategory('xang', 'Xăng xe', 1, parentId: 'dilai'),
  QuickCategory('dien', 'Điện', 1),
  QuickCategory('nuoc', 'Nước', 1),
  QuickCategory('hoc', 'Học tập', 1),
  QuickCategory('muasam', 'Mua sắm', 1),
  QuickCategory('khac', 'Khác', 1),
  QuickCategory('luong', 'Lương', 2),
  QuickCategory('thuong', 'Thưởng', 2),
  QuickCategory('bando', 'Bán đồ', 2),
];

QuickParse parse(String text, {List<QuickAccount> acc = accounts, DateTime? at, Map<String, String> rules = const {}, String? defaultAccount = 'cash'}) {
  var n = 0;
  return parseQuickEntry(
    text,
    QuickContext(now: at ?? now, accounts: acc, categories: categories, defaultAccountId: defaultAccount, rules: rules),
    newId: () => 'l${++n}',
  );
}

DraftLine one(String text, {DateTime? at}) {
  final r = parse(text, at: at);
  expect(r.lines, hasLength(1), reason: '$text → ${r.lines.map((l) => l.note).toList()}');
  return r.lines.single;
}

void main() {
  group('Ca nghiệm thu mục 3', () {
    test('ba khoản cùng câu, BIDV cuối câu phải xác nhận phạm vi', () {
      final r = parse('Sáng nay ăn phở 45k, cà phê 30k, đổ xăng 100k bằng BIDV');
      expect(r.lines.map((l) => l.amount), [45000, 30000, 100000]);
      expect(r.lines.fold<double>(0, (s, l) => s + l.amount!), 175000);
      expect(r.lines.every((l) => l.type == 1 && l.currency == 'VND'), isTrue);
      expect(r.lines.map((l) => l.note), ['Ăn phở', 'Cà phê', 'Đổ xăng']);
      expect(r.lines.map((l) => l.categoryId), ['an', 'caphe', 'xang']);
      expect(r.lines.map((l) => l.accountId), [null, null, 'bidv']);
      expect(r.lines.map((l) => l.needs.containsKey(DraftNeed.account)), [true, true, false]);
      final h = r.hints.single;
      expect(h.accountIds, ['bidv']);
      expect(h.lineIds, ['l1', 'l2', 'l3']);
      // "Sáng nay" là khoảng thời gian: có giờ đề xuất nhưng đánh dấu ước chừng.
      for (final l in r.lines) {
        expect(DateTime(l.at.year, l.at.month, l.at.day), DateTime(2026, 12, 24));
        expect(l.at.hour, lessThan(12));
        expect(l.timeApprox, isTrue);
      }
    });

    test('hôm qua nhận lương, mua sách', () {
      final r = parse('Hôm qua nhận lương 12tr, mua sách 1,5 triệu');
      expect(r.lines.map((l) => l.type), [2, 1]);
      expect(r.lines.map((l) => l.amount), [12000000, 1500000]);
      expect(r.lines.map((l) => l.categoryId), ['luong', 'hoc']);
      expect(r.lines.map((l) => l.at.day), [23, 23]);
      expect(r.lines.every((l) => l.needs.isEmpty), isTrue);
    });

    test('số lượng và giờ không phải tiền', () {
      final l = one('2 ly cà phê 60k lúc 8h30');
      expect(l.amount, 60000);
      expect(l.note, '2 ly cà phê');
      expect((l.at.hour, l.at.minute, l.timeApprox), (8, 30, false));
      expect(l.needs, isEmpty);
    });

    test('chuyển nội bộ đủ hai ví', () {
      final l = one('Chuyển 500k từ BIDV sang ví tiền mặt');
      expect((l.type, l.amount, l.accountId, l.toAccountId, l.categoryId), (3, 500000, 'bidv', 'cash', null));
      expect(l.needs, isEmpty);
    });

    test('"Ăn trưa 50" hỏi lại đơn vị', () {
      final l = one('Ăn trưa 50');
      expect(l.amount, isNull);
      expect(l.needs, contains(DraftNeed.amount));
      expect(l.amountChoices, contains(50000));
      expect(l.note, 'Ăn trưa');
    });

    test('dòng thiếu tiền được giữ, không thành số 0', () {
      final r = parse('Tiền điện 350k, tiền nước');
      expect(r.lines.map((l) => l.amount), [350000, null]);
      expect(r.lines.map((l) => l.categoryId), ['dien', 'nuoc']);
      expect(r.lines.last.needs, contains(DraftNeed.amount));
    });
  });

  group('Số tiền', () {
    const table = <String, double>{
      'phở 45k': 45000,
      'phở 45 K': 45000,
      'phở 45 nghìn': 45000,
      'phở 45 ngàn': 45000,
      'pho 45 nghin': 45000,
      'phở 45.000đ': 45000,
      'phở 45,000 đ': 45000,
      'phở 45.000': 45000,
      'phở 45000': 45000,
      'phở 45000 đồng': 45000,
      'phở 45.500 vnd': 45500,
      'giày 1tr2': 1200000,
      'giày 1tr250': 1250000,
      'giày 1tr05': 1050000,
      'giày 1tr250k': 1250000,
      'giày 1 triệu 2': 1200000,
      'giày 1 triệu 250 nghìn': 1250000,
      'giày 1,5 triệu': 1500000,
      'giày 1.5tr': 1500000,
      'giay 1 trieu ruoi': 1500000,
      'giày 1 triệu rưỡi': 1500000,
      'giày 12,5k': 12500,
      'nhà 1 tỷ 2': 1200000000,
      'nhà 1 tỷ 200 triệu': 1200000000,
      'giày 2 trăm nghìn': 200000,
      'giày 10000000': 10000000,
      '45k phở': 45000,
    };
    table.forEach((text, v) => test(text, () => expect(one(text).amount, v)));

    test('ngoại tệ', () {
      for (final s in ['sách 20 usd', r'sách $20', r'sách 20$', 'sách 20 đô']) {
        final l = one(s);
        expect((l.amount, l.currency), (20, 'USD'), reason: s);
      }
      expect(one('sách 12,5 usd').amount, 12.5);
      // Ví mặc định là VND → không tự gán ví khác tiền tệ.
      expect(one('sách 20 usd').needs, contains(DraftNeed.account));
      expect(one('20 đổ xăng').currency, 'VND');
    });

    test('mơ hồ → không đoán, đưa lựa chọn', () {
      const cases = <String, List<double>>{
        'giày 1,250 triệu': [1250000, 1250000000],
        'mua áo 500k giảm còn 400k': [500000, 400000],
        '2 ly cà phê mỗi ly 30k': [30000, 60000],
        'vé 50k x 3': [50000, 150000],
        'ăn vặt 30-40k': [30000, 40000],
        'trả bạn 1 triệu 2 hôm qua': [1200000],
      };
      cases.forEach((text, choices) {
        final l = one(text);
        if (choices.length == 1) {
          expect(l.amount ?? l.amountChoices.last, choices.single, reason: text);
        } else {
          expect(l.amount, isNull, reason: text);
          expect(l.amountChoices, containsAll(choices), reason: text);
          expect(l.needs, contains(DraftNeed.amount), reason: text);
        }
      });
      expect(one('áo 1 triệu 2 cái').amount, 1000000);
    });

    test('mã giao dịch, số tài khoản, ngày, phần trăm không thành tiền', () {
      expect(one('ăn trưa 50k mã GD 123456').amount, 50000);
      expect(one('ăn trưa 50k FT23123456789').amount, 50000);
      expect(one('ăn trưa 50k stk 19031234567015').amount, 50000);
      expect(one('ăn trưa 50k ngày 20/12').amount, 50000);
      expect(one('ăn trưa 50k thuế 10%').amount, 50000);
      expect(one('giao hàng mã đơn 250000').amount, isNull);
      expect(one('gọi 0912345678').amount, isNull);
      expect(one('2 kg cam').amount, isNull);
      expect(one('cam 2kg 60k').amount, 60000);
      expect(one('ngân hàng 100 ngân hàng').amount, isNull);
    });
  });

  group('Tách dòng', () {
    test('không dấu phẩy, "và", xuống dòng, tiền đứng trước', () {
      expect(parse('phở 45k cà phê 30k đổ xăng 100k').lines.map((l) => l.note), ['Phở', 'Cà phê', 'Đổ xăng']);
      expect(parse('phở 45k và cà phê 30k').lines.map((l) => l.amount), [45000, 30000]);
      expect(parse('phở 45k\ncà phê 30k.').lines.map((l) => l.amount), [45000, 30000]);
      expect(parse('45k phở, 30k cà phê').lines.map((l) => l.note), ['Phở', 'Cà phê']);
      expect(parse('45k phở 30k cà phê').lines.map((l) => (l.note, l.amount)), [('Phở', 45000.0), ('Cà phê', 30000.0)]);
    });
    test('"phở và trà đá 60k" là một khoản', () => expect(one('phở và trà đá 60k').note, 'Phở và trà đá'));
    test('không dấu cho kết quả như có dấu', () {
      final r = parse('Sang nay an pho 45k, ca phe 30k, do xang 100k bang bidv');
      expect(r.lines.map((l) => l.amount), [45000, 30000, 100000]);
      expect(r.lines.map((l) => l.categoryId), ['an', 'caphe', 'xang']);
      expect(r.hints.single.accountIds, ['bidv']);
    });
    test('chữ tổ hợp (NFD) như chữ dựng sẵn', () {
      final l = one('Đổ xa\u0306ng 100k ba\u0306\u0300ng BIDV');
      expect((l.note, l.categoryId, l.accountId), ('Đổ xăng', 'xang', 'bidv'));
    });
    test('giới hạn 1.000 ký tự, 20 dòng: báo rõ, không cắt', () {
      final long = parse('a' * 1001);
      expect(long.error, contains('1.000'));
      expect(long.lines, isEmpty);
      final many = parse(List.filled(21, 'phở 45k').join(', '));
      expect(many.error, contains('20'));
      expect(many.lines, isEmpty);
      expect(parse(List.filled(20, 'phở 45k').join(', ')).lines, hasLength(20));
    });
    test('rỗng', () => expect(parse('  \n ').lines, isEmpty));
  });

  group('Loại giao dịch', () {
    test('chuyển cho người khác không phải chuyển giữa hai ví', () {
      final l = one('Chuyển cho Nam 500k');
      expect(l.type, 1);
      expect(l.needs, contains(DraftNeed.type));
      final m = one('chuyển 500k cho Nam qua BIDV');
      expect((m.type, m.accountId, m.toAccountId), (1, 'bidv', null));
      expect(m.needs, contains(DraftNeed.type));
    });
    test('thiếu một ví → hỏi, không tự chọn', () {
      final l = one('chuyển 500k sang momo');
      expect((l.type, l.accountId, l.toAccountId), (3, null, 'momo'));
      expect(l.needs, contains(DraftNeed.account));
      final r = one('rút 500k từ BIDV');
      expect((r.type, r.accountId, r.toAccountId), (3, 'bidv', null));
      expect(r.toAccountChoices, ['cash']);
      expect(one('chuyển 500k từ BIDV sang BIDV').needs, contains(DraftNeed.toAccount));
      expect(one('nạp điện thoại 100k').type, 1);
    });
    test('thu / chi theo động từ', () {
      expect(one('nhận thưởng tết 5tr').type, 2);
      expect(one('bán xe đạp 800k').type, 2);
      expect(one('mẹ cho 500k').needs, contains(DraftNeed.type));
      expect(one('tiền điện thoại 200k').categoryId, isNull);
      expect(one('hôm nay chi 200k').note, '');
      expect(one('trả lương giúp việc 5tr').type, 1);
      expect(one('mua nhẫn 5tr').type, 1);
      expect(one('nhẫn cưới 5tr').type, 1);
      expect(one('đi chơi với bạn 500k').type, 1);
    });
    test('vay, hoàn tiền, chia hoá đơn cần xác nhận', () {
      for (final s in ['cho Nam vay 2tr', 'trả nợ 1tr', 'được hoàn tiền 200k', 'chia tiền ăn 300k']) {
        expect(one(s).needs, contains(DraftNeed.type), reason: s);
      }
      expect(one('mua váy 300k').needs, isNot(contains(DraftNeed.type)));
    });
  });

  group('Tài khoản', () {
    test('không nhắc ví → ví mặc định, không hỏi', () {
      final l = one('phở 45k');
      expect((l.accountId, l.needs.isEmpty), ('cash', true));
    });
    test('hai ví trùng tên → phải chọn', () {
      final r = parse('phở 45k bằng BIDV', acc: const [QuickAccount('a', 'BIDV', 'VND'), QuickAccount('b', 'BIDV', 'VND')], defaultAccount: 'a');
      expect(r.lines.single.accountId, isNull);
      expect(r.lines.single.accountChoices, ['a', 'b']);
      final s = parse('phở 45k bằng BIDV', acc: const [QuickAccount('a', 'BIDV lương', 'VND'), QuickAccount('b', 'BIDV chung', 'VND')]);
      expect(s.lines.single.accountChoices, ['a', 'b']);
    });
    test('ngân hàng chưa có ví → không tự tạo, không lấy ví mặc định', () {
      final l = one('phở 45k bằng Techcombank');
      expect(l.accountId, isNull);
      expect(l.needs[DraftNeed.account], contains('Techcombank'));
    });
    test('tên ví tự đặt không nuốt chữ thường của câu', () {
      expect(parse('cà phê 30k đổ xăng 100k').lines.last.note, 'Đổ xăng');
      expect(parse('ca phe 30k do xang 100k').lines.last.note, 'Do xang');
      const own = [QuickAccount('l', 'Lương', 'VND'), QuickAccount('m', 'Mẹ giữ', 'VND')];
      expect(parse('nhận lương 12tr', acc: own, defaultAccount: 'm').lines.single.accountId, 'm');
      expect(parse('phở 45k bằng ví mẹ giữ', acc: own, defaultAccount: 'l').lines.single.accountId, 'm');
    });
    test('mỗi khoản một ví', () {
      final r = parse('phở 45k bằng momo, xăng 100k bằng BIDV');
      expect(r.lines.map((l) => l.accountId), ['momo', 'bidv']);
      expect(r.hints, isEmpty);
    });
    test('ví ở đầu câu hoặc tách riêng sau dấu phẩy cũng hỏi phạm vi', () {
      for (final s in ['BIDV: phở 45k, cà phê 30k', 'phở 45k, cà phê 30k, bằng BIDV']) {
        final r = parse(s);
        expect(r.lines, hasLength(2), reason: s);
        expect(r.hints.single.accountIds, ['bidv'], reason: s);
        expect(r.hints.single.lineIds, hasLength(2), reason: s);
      }
    });
  });

  group('Ngày giờ', () {
    final table = <String, DateTime>{
      'phở 45k hôm nay': DateTime(2026, 12, 24),
      'hôm qua phở 45k': DateTime(2026, 12, 23),
      'tối qua phở 45k': DateTime(2026, 12, 23),
      'hôm kia phở 45k': DateTime(2026, 12, 22),
      '3 ngày trước phở 45k': DateTime(2026, 12, 21),
      'thứ 2 phở 45k': DateTime(2026, 12, 21),
      'chủ nhật phở 45k': DateTime(2026, 12, 20),
      'thứ 2 tuần trước phở 45k': DateTime(2026, 12, 14),
      'phở 45k 20/12': DateTime(2026, 12, 20),
      'phở 45k ngày 20 tháng 11': DateTime(2026, 11, 20),
      'phở 45k 05/01/2026': DateTime(2026, 1, 5),
    };
    table.forEach(
      (s, d) => test(s, () {
        final l = one(s);
        expect(DateTime(l.at.year, l.at.month, l.at.day), d);
        expect(l.amount, 45000);
        expect(l.note, 'Phở');
      }),
    );
    test('giờ kèm buổi', () {
      expect(one('phở 45k lúc 7h sáng').at.hour, 7);
      expect(one('phở 45k 3h chiều').at.hour, 15);
      expect(one('phở 45k 19:30').at, DateTime(2026, 12, 24, 19, 30));
      expect(one('gửi xe 2h 10k').timeApprox, isFalse);
      expect(one('gửi xe 2h 10k').at, now);
    });
    test('ngày chung áp cho các khoản sau; đầu câu đổi ngày thì theo ngày mới', () {
      expect(parse('hôm qua phở 45k, cà phê 30k').lines.map((l) => l.at.day), [23, 23]);
      expect(parse('hôm qua phở 45k, hôm nay cà phê 30k').lines.map((l) => l.at.day), [23, 24]);
    });
    test('ngày ở cuối câu nhiều khoản → hỏi phạm vi', () {
      final r = parse('phở 45k, cà phê 30k hôm qua');
      expect(r.lines.last.at.day, 23);
      expect(r.lines.first.needs, contains(DraftNeed.date));
      expect(r.hints.single.day, DateTime(2026, 12, 23));
    });
    test('mốc mơ hồ hoặc tương lai cần xác nhận; buổi chưa tới không vượt hiện tại', () {
      expect(one('tuần trước phở 45k').needs, contains(DraftNeed.date));
      expect(one('ngày mai phở 45k').needs, contains(DraftNeed.date));
      expect(one('31/12 phở 45k').needs, contains(DraftNeed.date));
      final early = DateTime(2026, 12, 24, 9);
      expect(one('tối nay phở 45k', at: early).at.isAfter(early), isFalse);
    });
  });

  test('quy tắc người dùng đã nhớ thắng từ khoá có sẵn', () {
    expect(parse('ăn bún chả 50k', rules: {'bun cha': 'antrua'}).lines.single.categoryId, 'antrua');
    expect(parse('món lạ 50k').lines.single.needs, contains(DraftNeed.category));
  });

  group('Phân tích lại giữ phần người dùng đã sửa', () {
    test('sửa danh mục, thêm chữ ở cuối → giữ ID và danh mục đã sửa', () {
      final a = parse('phở 45k, cà phê 30k').lines;
      a[0]
        ..categoryId = 'khac'
        ..edited.add(DraftField.category);
      final b = mergeParsed(a, parse('phở 45k, cà phê 30k, xăng 100k').lines.map((l) => l..id = 'n${l.id}').toList());
      expect(b.map((l) => l.id), ['l1', 'l2', 'nl3']);
      expect(b[0].categoryId, 'khac');
      expect(b[1].categoryId, 'caphe');
    });
    test('đổi số tiền trong câu: ô tiền đã sửa tay thì giữ, chưa sửa thì theo câu', () {
      final a = parse('phở 45k, cà phê 30k').lines;
      a[0]
        ..amount = 50000
        ..edited.add(DraftField.amount);
      final b = mergeParsed(a, parse('phở 55k, cà phê 35k').lines);
      expect(b.map((l) => l.amount), [50000, 35000]);
    });
    test('dòng đã lưu không bị ghi đè, không nhân đôi', () {
      final a = parse('phở 45k, cà phê 30k').lines;
      a[0].status = DraftStatus.saved;
      final b = mergeParsed(a, parse('phở 45k, cà phê 30k').lines);
      expect(b, hasLength(2));
      expect(b.first.status, DraftStatus.saved);
      expect(mergeParsed(a, parse('cà phê 30k').lines).where((l) => l.status == DraftStatus.saved), hasLength(1));
    });
    test('dòng chưa sửa mà câu không còn → bỏ; dòng đã sửa → giữ', () {
      final a = parse('phở 45k, cà phê 30k').lines;
      expect(mergeParsed(a, parse('phở 45k').lines), hasLength(1));
      a[1]
        ..note = 'Cà phê với Lan'
        ..edited.add(DraftField.note);
      expect(mergeParsed(a, parse('phở 45k').lines).map((l) => l.note), ['Phở', 'Cà phê với Lan']);
    });
  });

  test('bản nháp ghi ra JSON rồi đọc lại y nguyên', () {
    final r = parse('Sáng nay ăn phở 45k, cà phê 30k, đổ xăng 100k bằng BIDV');
    final d = EntryDraft(batchId: 'b', source: EntrySource.text, text: 'x', lines: r.lines, hints: r.hints, createdAt: now);
    final back = EntryDraft.fromJson(d.toJson());
    expect(back.toJson(), d.toJson());
    expect(back.lines.first.needs.keys, [DraftNeed.account]);
  });
}
