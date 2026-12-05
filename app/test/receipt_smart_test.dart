// Smart Receipt Recognition 2.0 — fixture tổng hợp (đã che danh tính: số tài khoản, mã, tên đều giả).
// Mã ca (B.., D.., M.., PASTE..) theo bảng nghiệm thu trong plan. Văn bản là bản chép mô phỏng, không phải output ML Kit thật.
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/receipt_reader.dart';

void main() {
  final now = DateTime(2026, 12, 5, 9);
  ReceiptInfo read(String s) => ReceiptReader.read(s, now: now);

  const bidv = '''
08:11
Thông báo
Quan trọng   Biến động   Tin khác
Hôm nay - 03/12/2026
08:11:15
BIDV xin thông báo tới Quý khách
Thời gian giao dịch: 08:11 03/12/2026
Tài khoản thanh toán: 0000002945
Số tiền GD: -90,000 VND
Số dư cuối: 108,073,570 VND
Nội dung giao dịch: TESTREFERENCE,Thanh
 toan cho giao dich TEST123456
Mã giao dịch: TEST-ABC123
02/12/2026
17:54:08
BIDV xin thông báo tới Quý khách
Thời gian giao dịch: 17:54 02/12/2026
Tài khoản thanh toán: 0000002945''';

  String card(String time, String date, String amountLine, {String balance = '50,000,000 VND', String note = 'TEST NOTE'}) =>
      '''
BIDV xin thông báo tới Quý khách
Thời gian giao dịch: $time $date
Tài khoản thanh toán: 0000001111
$amountLine
Số dư cuối: $balance
Nội dung giao dịch: $note''';

  group('Ngân hàng — thông báo biến động', () {
    test('B01 ảnh BIDV 2 thẻ: một giao dịch đủ, một bị cắt', () {
      final r = read(bidv);
      expect(r.amount, 90000);
      expect(r.direction, MoneyDirection.outflow);
      expect(r.date, DateTime(2026, 12, 3, 8, 11));
      expect(r.hasTime, isTrue);
      expect(r.candidates, isNot(contains(108073570)), reason: 'số dư không bao giờ là gợi ý số tiền');
      expect(r.documents, isEmpty, reason: 'chỉ một giao dịch đủ dữ liệu → không cần chọn');
      expect(r.incomplete, 1);
      expect(r.note, 'TESTREFERENCE,Thanh toan cho giao dich TEST123456');
      expect(r.reference, 'TEST-ABC123');
      expect(r.kind, ReceiptKind.bankTransfer);
    });

    test('B02 chỉ có số dư cuối → không có số tiền', () {
      final r = read('BIDV xin thông báo tới Quý khách\nThời gian giao dịch: 08:11 03/12/2026\nSố dư cuối: 108,073,570 VND');
      expect(r.amount, isNull);
      expect(r.candidates, isEmpty);
    });

    test('B02b nhãn số dư một dòng, giá trị dòng dưới → vẫn bị loại', () {
      final r = read('BIDV\nSố tiền GD: -90,000 VND\nSố dư cuối:\n108,073,570 VND');
      expect(r.amount, 90000);
      expect(r.candidates, [90000]);
    });

    test('B03 nhãn "Số tiền GD" xuống dòng', () {
      final r = read('BIDV xin thông báo tới Quý khách\nThời gian giao dịch: 08:11 03/12/2026\nSố tiền GD:\n-90,000 VND\nSố dư cuối: 1,000,000 VND');
      expect(r.amount, 90000);
      expect(r.direction, MoneyDirection.outflow);
    });

    test('B05 hai thẻ đầy đủ khác ngày → hai giao dịch, không ghép chéo', () {
      final r = read(
        '${card('08:11', '03/12/2026', 'Số tiền GD: -90,000 VND', note: 'AN SANG')}\n${card('17:54', '02/12/2026', 'Số tiền GD: +1,500,000 VND', note: 'LUONG')}',
      );
      expect(r.documents, hasLength(2));
      final a = r.documents[0], b = r.documents[1];
      expect((a.amount, a.direction, a.date, a.note), (90000, MoneyDirection.outflow, DateTime(2026, 12, 3, 8, 11), 'AN SANG'));
      expect((b.amount, b.direction, b.date, b.note), (1500000, MoneyDirection.inflow, DateTime(2026, 12, 2, 17, 54), 'LUONG'));
      expect(r.amount, 90000, reason: 'kết quả chính = giao dịch đầu');
    });

    test('B06 hai thẻ cùng ngày khác giờ', () {
      final r = read('${card('08:11', '03/12/2026', 'Số tiền GD: -90,000 VND')}\n${card('12:30', '03/12/2026', 'Số tiền GD: -45,000 VND')}');
      expect([for (final d in r.documents) d.date], [DateTime(2026, 12, 3, 8, 11), DateTime(2026, 12, 3, 12, 30)]);
      expect([for (final d in r.documents) d.amount], [90000, 45000]);
    });

    test('B07 thẻ đầu bị cắt, thẻ sau đầy đủ → thẻ đầu không mượn số tiền', () {
      final r = read(
        'BIDV xin thông báo tới Quý khách\nThời gian giao dịch: 08:11 03/12/2026\nTài khoản thanh toán: 0000001111\n${card('17:54', '02/12/2026', 'Số tiền GD: -45,000 VND')}',
      );
      expect(r.amount, 45000);
      expect(r.date, DateTime(2026, 12, 2, 17, 54));
      expect(r.incomplete, 1);
    });

    test('B08 thẻ tiền vào và tiền ra cùng ảnh → chiều đúng từng thẻ', () {
      final r = read('${card('08:00', '03/12/2026', 'Số tiền GD: +200,000 VND')}\n${card('09:00', '03/12/2026', 'Số tiền GD: -50,000 VND')}');
      expect([for (final d in r.documents) d.direction], [MoneyDirection.inflow, MoneyDirection.outflow]);
    });

    test('B09 số tiền và số dư cùng một dòng → chỉ lấy đoạn số tiền', () {
      final r = read('BIDV\nSố tiền GD: -90,000 VND Số dư cuối: 108,073,570 VND');
      expect(r.amount, 90000);
      expect(r.candidates, [90000]);
    });

    test('B10 mã giao dịch nhiều chữ số và dấu phân cách → không thành số tiền / ngày', () {
      final r = read('Chuyển khoản thành công\nSố tiền: 250,000 VND\nMã giao dịch: 12.345.678\nSố tham chiếu: 03/12/26-778899');
      expect(r.amount, 250000);
      expect(r.candidates, [250000]);
      expect(r.date, isNull);
    });

    test('B11 số tài khoản 10–16 chữ số, thẻ che → không thành số tiền', () {
      final r = read('Chuyển khoản thành công\nTài khoản nguồn: 1234 5678 9012 3456\nThẻ: 9704 **** **** 1234\nSố tiền: 75,000 VND\nSTK nhận: 0123456789012');
      expect(r.amount, 75000);
      expect(r.candidates, [75000]);
    });

    test('B13 VCB ghi nợ / ghi có theo nhãn', () {
      expect(read('Vietcombank\nGhi nợ: 120,000 VND\nSố dư: 5,000,000 VND').direction, MoneyDirection.outflow);
      expect(read('Vietcombank\nGhi có: 120,000 VND\nSố dư: 5,000,000 VND').direction, MoneyDirection.inflow);
    });

    test('B14 lịch sử giao dịch MB: từng dòng là một giao dịch', () {
      final r = read('''
MB Bank
Lịch sử giao dịch
03/12/2026
Thanh toan QR CIRCLE K
-45,000 VND
Chuyen tien tu NGUYEN VAN A
+200,000 VND
02/12/2026
GRAB
-60,000 VND''');
      expect(r.documents, hasLength(3));
      expect([for (final d in r.documents) d.amount], [45000, 200000, 60000]);
      expect([for (final d in r.documents) d.direction], [MoneyDirection.outflow, MoneyDirection.inflow, MoneyDirection.outflow]);
      expect(r.documents[1].date, DateTime(2026, 12, 3), reason: 'ngày tiêu đề nhóm dùng cho các dòng bên dưới');
      expect(r.documents[2].date, DateTime(2026, 12, 2));
      expect(r.documents[0].note, contains('CIRCLE K'));
    });

    test('B15 TCB nhận tiền có dấu cộng → tiền vào', () {
      expect(read('Techcombank\nSố tiền: +3,500,000 VND\nSố dư: 9,000,000 VND').direction, MoneyDirection.inflow);
    });

    test('B16 SMS viết tắt TK/GD/SD → không lấy SD làm tiền', () {
      final r = read('BIDV: TK 0000002945 GD: -90,000VND 03/12/26 08:11 SD: 108,073,570VND ND: TEST123');
      expect(r.amount, 90000);
      expect(r.direction, MoneyDirection.outflow);
      expect(r.candidates, isNot(contains(108073570)));
      expect(r.date, DateTime(2026, 12, 3, 8, 11));
    });

    test('B16b SMS kiểu VCB "SD TK … +2,000,000VND luc …"', () {
      final r = read('SD TK 0071001234567 +2,000,000VND luc 03-12-2026 10:20:30. SD 12,345,678VND. Ref MBVCB.123456');
      expect(r.amount, 2000000);
      expect(r.direction, MoneyDirection.inflow);
      expect(r.candidates, isNot(contains(12345678)));
      expect(r.date, DateTime(2026, 12, 3, 10, 20, 30));
    });

    test('B17 dấu trừ Unicode → tiền ra', () {
      final r = read('BIDV\nSố tiền GD: \u221290,000 VND');
      expect(r.amount, 90000);
      expect(r.direction, MoneyDirection.outflow);
    });

    test('B18 dấu cộng trong nội dung nhưng số tiền âm → dấu số tiền thắng', () {
      final r = read('BIDV\nSố tiền GD: -90,000 VND\nNội dung: tang qua +1 cho ban');
      expect(r.direction, MoneyDirection.outflow);
    });

    test('B19 dấu và nhãn ghi nợ/ghi có mâu thuẫn → chưa rõ', () {
      final r = read('Vietcombank\nGhi có: -120,000 VND');
      expect(r.direction, MoneyDirection.unknown);
      expect(r.warnings, contains(ReceiptWarning.directionConflict));
    });

    test('B21 biên lai có phí và tổng → không cộng phí', () {
      final r = read('Chuyển tiền thành công\nSố tiền: 500,000 VND\nPhí giao dịch: 3,300 VND\nTổng tiền: 503,300 VND');
      expect(r.candidates, isNot(contains(1006600)));
      expect([500000, 503300], contains(r.amount));
    });

    test('B22 giao dịch thất bại / đang xử lý → cảnh báo, không tự điền', () {
      final f = read('Chuyển tiền không thành công\nSố tiền: 500,000 VND');
      expect(f.warnings, contains(ReceiptWarning.failed));
      expect(f.autoFill, isFalse);
      final p = read('Giao dịch đang xử lý\nSố tiền: 500,000 VND');
      expect(p.warnings, contains(ReceiptWarning.pending));
      expect(p.autoFill, isFalse);
    });

    test('B23 hoàn tiền → cảnh báo hoàn tiền', () {
      final r = read('Shopee\nHoàn tiền thành công\nSố tiền: +150,000 VND');
      expect(r.warnings, contains(ReceiptWarning.refund));
    });

    test('B24 QR yêu cầu thanh toán → không nhận là đã chi', () {
      final r = read('VietQR\nQuét mã để thanh toán\nSố tiền: 150,000 VND');
      expect(r.warnings, contains(ReceiptWarning.unpaid));
      expect(r.autoFill, isFalse);
      expect(r.direction, MoneyDirection.unknown);
    });

    test('B25 nội dung chuyển khoản có chữ MoMo / Grab → vẫn là ngân hàng', () {
      final r = read('BIDV xin thông báo tới Quý khách\nSố tiền GD: -90,000 VND\nNội dung giao dịch: nap momo grab');
      expect(r.kind, ReceiptKind.bankTransfer);
    });

    test('B26 nội dung xuống nhiều dòng → dừng trước nhãn kế tiếp', () {
      final r = read('BIDV\nSố tiền GD: -90,000 VND\nNội dung giao dịch: dong hoc phi\nthang 12 cho be\nMã giao dịch: X1');
      expect(r.note, 'dong hoc phi thang 12 cho be');
    });

    test('B32 ngân hàng không có trong danh sách → đọc chung an toàn', () {
      final r = read('XYZ Digital Bank\nChuyển khoản thành công\nSố tiền: 320,000 VND\nSố dư khả dụng: 4,000,000 VND');
      expect(r.amount, 320000);
      expect(r.candidates, isNot(contains(4000000)));
    });

    test('B12 biên lai cũ trong test hiện hữu không đổi kết quả', () {
      final r = read('21:56\nBIDV\nGiao dịch thành công\n295,000 VND\n27/11/2026 21:56:15\nĐến: LE THI LOAN');
      expect(r.amount, 295000);
      expect(r.date, DateTime(2026, 11, 27, 21, 56, 15));
    });
  });

  group('Ngày giờ', () {
    test('D01 tiêu đề nhóm khác ngày giao dịch → ưu tiên nhãn giao dịch', () {
      final r = read('Hôm nay - 04/12/2026\nThời gian giao dịch: 23:50 03/12/2026\nSố tiền GD: -10,000 VND');
      expect(r.date, DateTime(2026, 12, 3, 23, 50));
    });

    test('D02 giờ thông báo 08:11:15, giao dịch 08:11 → không lấy giây', () {
      expect(read(bidv).date!.second, 0);
    });

    test('D03 giờ thanh trạng thái 08:11, giao dịch 17:54', () {
      final r = read('08:11\nBIDV\n02/12/2026\nSố tiền: -45,000 VND\nThời gian giao dịch: 17:54 02/12/2026');
      expect(r.date, DateTime(2026, 12, 2, 17, 54));
    });

    test('D03b ngày đứng riêng, giờ ở dòng đầu ảnh (thanh trạng thái) → không ghép', () {
      final r = read('08:11\n02/12/2026\nTổng cộng: 45.000 đ');
      expect(r.date, DateTime(2026, 12, 2));
      expect(r.hasTime, isFalse);
    });

    test('D04 03/12/2026 là ngày 3 tháng 12', () {
      expect(read('Ngày: 03/12/2026\nTổng cộng: 10.000 đ').date, DateTime(2026, 12, 3));
    });

    test('D05 03/04 không có năm → không đoán', () {
      expect(read('03/04 08:11\nTổng cộng: 10.000 đ').date, isNull);
    });

    test('D06 31/02/2026 → loại', () {
      expect(read('Ngày: 31/02/2026\nTổng cộng: 10.000 đ').date, isNull);
    });

    test('D07 29/02 năm nhuận / không nhuận', () {
      expect(read('Ngày: 29/02/2024\nTổng cộng: 10.000 đ').date, DateTime(2024, 2, 29));
      expect(read('Ngày: 29/02/2026\nTổng cộng: 10.000 đ').date, isNull);
    });

    test('D08 giờ 00:00 thật → có giờ', () {
      final r = read('Thời gian giao dịch: 00:00 03/12/2026\nSố tiền GD: -10,000 VND');
      expect(r.date, DateTime(2026, 12, 3));
      expect(r.hasTime, isTrue);
    });

    test('D09 chỉ có ngày → không giả giờ', () {
      final r = read('Ngày bán: 03/12/2026\nTổng cộng: 10.000 đ');
      expect(r.hasTime, isFalse);
    });

    test('D10 ngày ISO', () {
      expect(read('Date: 2026-12-03\nTotal: 10.000 đ').date, DateTime(2026, 12, 3));
    });

    test('D11 ngày … tháng … năm …', () {
      expect(read('Ngày 3 tháng 12 năm 2026\nTổng cộng: 10.000 đ').date, DateTime(2026, 12, 3));
    });

    test('D12 năm hai chữ số → 20xx', () {
      expect(read('Ngày: 03/12/26\nTổng cộng: 10.000 đ').date, DateTime(2026, 12, 3));
    });

    test('D13 hạn thanh toán khác ngày giao dịch → không lấy hạn', () {
      final r = read('EVN\nHạn thanh toán: 10/12/2026\nNgày thanh toán: 01/12/2026\nTổng số tiền thanh toán: 500.000');
      expect(r.date, DateTime(2026, 12, 1));
      final only = read('EVN\nHạn thanh toán: 10/12/2026\nTổng số tiền thanh toán: 500.000');
      expect(only.date, isNull);
    });

    test('D14 ngày in khác ngày bán → lấy ngày bán', () {
      expect(read('Ngày in: 04/12/2026\nNgày bán: 01/12/2026\nTổng cộng: 10.000 đ').date, DateTime(2026, 12, 1));
    });

    test('D15 kỳ hoá đơn 11/2026 → không thành ngày', () {
      expect(read('Kỳ hóa đơn: 11/2026\nTổng số tiền thanh toán: 500.000').date, isNull);
    });

    test('D16 "Hôm nay" không có ngày số → không dùng ngày lúc quét', () {
      expect(read('Hôm nay 08:11\nSố tiền: -10,000 VND').date, isNull);
    });

    test('D19 ngày tương lai xa → không điền', () {
      expect(read('Ngày: 20/12/2026\nTổng cộng: 10.000 đ').date, isNull);
    });

    test('D20 ngày nằm trong mã tham chiếu → loại', () {
      expect(read('Mã giao dịch: FT03122026XYZ 03/12/2026\nSố tiền: 10,000 VND').date, isNull);
    });
  });

  group('Số tiền', () {
    test('M01 90.000 / 90,000 / 90 000 / 90, 000', () {
      for (final s in ['90.000', '90,000', '90 000', '90, 000']) {
        expect(read('Tổng cộng: $s đ').amount, 90000, reason: s);
      }
    });

    test('M02 chữ O thay số 0', () {
      expect(read('Tổng cộng: 90,OOO đ').amount, 90000);
      expect(read('Tổng cộng: 90.ooo đ').amount, 90000);
    });

    test('M03 VND tách dòng / dính số', () {
      expect(read('BIDV\nGiao dịch thành công\n90,000\nVND').amount, 90000);
      expect(read('Tổng cộng: 90.000VND').amount, 90000);
    });

    test('M04 90k', () => expect(read('Tổng cộng: 90k').amount, 90000));

    test('M05 500 VND có nhãn số tiền → hợp lệ', () {
      expect(read('Chuyển khoản thành công\nSố tiền: 500 VND').amount, 500);
    });

    test('M06 600.000.000 VND → không bị chặn bởi trần cũ', () {
      expect(read('Chuyển khoản thành công\nSố tiền: 600,000,000 VND').amount, 600000000);
    });

    test('M07 12.34 USD → giữ phần thập phân, ghi rõ ngoại tệ', () {
      final r = read('Total: 12.34 USD');
      expect(r.amount, 12.34);
      expect(r.currency, 'USD');
    });

    test('M08 1,234.56 USD / 1.234,56 EUR', () {
      expect(read('Total: 1,234.56 USD').amount, 1234.56);
      final e = read('Total: 1.234,56 EUR');
      expect(e.amount, 1234.56);
      expect(e.currency, 'EUR');
    });

    test('M09 ngoại tệ mơ hồ "1.234 USD" → không đoán dấu thập phân', () {
      expect(read('Total: 1.234 USD').amount, isNull);
      expect(ReceiptReader.parseForeign('1.234', 'USD'), isNull);
      expect(ReceiptReader.parseForeign('1.234', 'JPY'), 1234);
    });

    test('M10/M11 tiền khách đưa lớn hơn tổng, tiền thừa → lấy tổng', () {
      final r = read('Tổng thanh toán: 82.500\nTiền khách đưa: 100.000\nTiền thừa: 17.500');
      expect(r.amount, 82500);
    });

    test('M12 giảm giá / voucher → tổng sau giảm', () {
      expect(read('Tiền hàng: 150.000\nVoucher: -30.000\nTổng thanh toán: 120.000').amount, 120000);
    });

    test('M13 tạm tính, VAT, tổng cộng → tổng cộng', () {
      expect(read('Tạm tính: 100.000\nVAT 10%: 10.000\nTổng cộng: 110.000').amount, 110000);
    });

    test('M14 số lượng, đơn giá, điểm tích luỹ → không thành tổng', () {
      expect(read('SL: 2\nĐơn giá: 25.000\nĐiểm tích luỹ: 5.000\nTổng cộng: 50.000').amount, 50000);
    });

    test('M15 số tiền bằng chữ khớp số → xác nhận', () {
      final r = read('Cộng tiền hàng: 60.000\nGiảm: 5.000\nTổng: 55.000\nBằng chữ: Năm mươi lăm nghìn đồng');
      expect(r.amount, 55000);
      expect(r.warnings, isNot(contains(ReceiptWarning.wordsMismatch)));
    });

    test('M16 số tiền bằng chữ mâu thuẫn số → cần xác nhận', () {
      final r = read('Tổng cộng: 55.000\nBằng chữ: Sáu mươi nghìn đồng');
      expect(r.warnings, contains(ReceiptWarning.wordsMismatch));
      expect(r.autoFill, isFalse);
    });

    test('M17 chỉ có mã, số điện thoại, năm → không có số tiền', () {
      final r = read('Hotline: 1900 1234\nĐT: 0987654321\nNăm 2026\nMã đơn: 12345678');
      expect(r.amount, isNull);
    });

    test('M18 nhiều số điểm ngang nhau → không tự chọn số lớn nhất', () {
      final r = read('Ca phe sua 25.000\nBanh ngot 35.000');
      expect(r.amount, isNull);
      expect(r.warnings, contains(ReceiptWarning.ambiguousAmount));
      expect(r.candidates, containsAll([25000, 35000]));
    });

    test('M19 mã dài liền chữ → không lọt số tiền', () {
      expect(read('Mã: AB123456789CD\nTổng cộng: 40.000 đ').candidates, [40000]);
    });

    test('M21 xăng: thành tiền', () {
      expect(read('PETROLIMEX\nXăng RON 95\nSố lít: 3,26\nĐơn giá: 21.470\nThành tiền: 70.000 đ').amount, 70000);
    });

    test('M24 TMĐT thanh toán khi nhận hàng → không coi đã chi', () {
      final r = read('Shopee\nĐơn hàng #123\nThanh toán khi nhận hàng\nTổng thanh toán: 250.000 đ');
      expect(r.warnings, contains(ReceiptWarning.unpaid));
      expect(r.autoFill, isFalse);
    });

    test('M25 nạp / rút ví → không tự gán thu hay chi', () {
      final r = read('MoMo\nNạp tiền vào ví thành công\nSố tiền: 500.000đ');
      expect(r.warnings, contains(ReceiptWarning.walletMove));
      expect(r.direction, MoneyDirection.unknown);
    });
  });

  group('Chiều tiền (ảnh dán / chụp / thư viện dùng chung bộ đọc)', () {
    test('PASTE01 BIDV -90,000 → tiền ra', () {
      final r = read('BIDV\nThời gian giao dịch: 08:11 03/12/2026\nSố tiền GD: -90,000 VND');
      expect((r.amount, r.direction, r.date), (90000, MoneyDirection.outflow, DateTime(2026, 12, 3, 8, 11)));
    });

    test('PASTE02 BIDV +90,000 (dù không nhận ra loại chứng từ) → tiền vào', () {
      final r = read('BIDV\nThời gian giao dịch: 08:11 03/12/2026\nSố tiền GD: +90,000 VND\nSố dư cuối: 108,073,570 VND');
      expect(r.direction, MoneyDirection.inflow);
      expect(r.amount, 90000);
    });

    test('PASTE08 không dấu, không nhãn đủ mạnh → chưa rõ (không suy ra chi)', () {
      final r = read('Giao dịch\nSố tiền: 90,000 VND');
      expect(r.direction, MoneyDirection.unknown);
    });

    test('PASTE09 dấu âm và nhãn ghi có mâu thuẫn → chưa rõ', () {
      expect(read('Ghi có: -90,000 VND').direction, MoneyDirection.unknown);
    });

    test('PASTE10 hai thẻ thu / chi → chiều từng thẻ', () {
      final r = read('${card('08:00', '03/12/2026', 'Số tiền GD: -20,000 VND')}\n${card('09:00', '03/12/2026', 'Số tiền GD: +30,000 VND')}');
      expect([for (final d in r.documents) (d.amount, d.direction)], [(20000, MoneyDirection.outflow), (30000, MoneyDirection.inflow)]);
    });

    test('PASTE11 hoàn tiền / nạp ví → có cảnh báo để không tự quy thu', () {
      expect(read('Hoàn tiền\nSố tiền: +50,000 VND').warnings, contains(ReceiptWarning.refund));
    });

    test('hoá đơn mua hàng đã trả → tiền ra', () {
      expect(read('WinMart\nHÓA ĐƠN BÁN HÀNG\nTổng thanh toán: 82.500').direction, MoneyDirection.outflow);
    });

    test('văn bản như nhau → kết quả như nhau (không phụ thuộc nguồn ảnh)', () {
      final a = read(bidv), b = read(bidv);
      expect((a.amount, a.direction, a.date, a.note), (b.amount, b.direction, b.date, b.note));
    });
  });

  test('văn bản rỗng / chỉ khoảng trắng', () {
    expect(read('').amount, isNull);
    expect(read('   \n  ').amount, isNull);
  });
}
