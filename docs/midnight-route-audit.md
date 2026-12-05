# Midnight route audit

Kiểm định giai đoạn 2 "Midnight Experience": mọi `GoRoute` trong `app/lib/app.dart` với phong cách **Midnight + phạm vi toàn ứng dụng** (`HomeStyle.scopeApp`), kèm một lượt **Classic** để chống hồi quy. Test: `app/test/midnight_route_audit_test.dart` (MR00 đối chiếu danh sách route + 2 ca/route; chạy ~13 s).

## Cách kiểm

- Dựng route qua chính bảng route của app (`router.configuration.routes`, GoRouter mới mỗi ca với `initialLocation` + `initialExtra`), root giống `LhtApp` (theme từ `buildTheme(..., style:)`, Midnight ép tối). Màn 360×800 dp, font BeVietnamPro thật.
- Dữ liệu mẫu cố định (tài khoản, danh mục, 12 giao dịch, định mức, hũ, khoản nợ, tài sản ròng, lịch, ngày yêu, chu kỳ). Đã đăng nhập, đủ quyền (gồm quản trị). API giả: Thị trường trả cấu hình + giá; mọi endpoint khác trả lỗi **mất mạng**, nên route xã hội / quản trị được kiểm ở trạng thái ngoại tuyến.
- Mỗi ca kiểm: (1) không có lỗi Flutter / tràn bố cục; (2) đúng **một** `StyleBackdrop` bao ngoài Scaffold (Midnight), không có ở `/legal/:doc` và Classic; ô xem trước bên trong trang được ghi chú, không tính; (3) Scaffold trong suốt (Midnight) / đặc (Classic, `/legal`); (4) chữ AppBar ≥ 4.5:1, icon ≥ 3:1 (`contrastRatio`) trên bề mặt ghép thật = mẫu màu preset (`presetLook().samples`) + scrim (`toneFor(strict: true)`) + nền AppBar + các lớp màu tổ tiên của chữ; (5) không có lớp đục (ColoredBox / DecoratedBox / Material, alpha ≥ 0.99) tràn mép (≥ 352 dp) và cao ≥ 40% màn trong thân trang.
- Giới hạn của (4): khi nền dưới chữ không nằm trên chuỗi tổ tiên (chỉ báo tab do `TabBar` tự vẽ, viên chỉ báo trượt / dải hero là lớp anh em trong `Stack`, gradient trang trí như avatar) test **bỏ qua và ghi chú** chứ không tính là đạt. Các chỗ đó phải kiểm bằng mắt.

## Kết quả

| Route | Hành vi phạm vi (Midnight · app) | Lớp nền | Vấn đề phát hiện | Sửa | Trạng thái |
|---|---|---|---|---|---|
| `/` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | FadeThroughTransition của AppShell lấp `fillColor` = `surfaceSolid` đục (ColoredBox #0A122A 360×722) che toàn bộ nền sao Midnight ở mọi tab<br>Tương phản AppBar không đo tự động: chữ trên gradient trang trí<br>Chữ cái avatar (UserAvatar) trắng trên màu tự gán #FFC53D chỉ 1.58:1 — có cả ở Classic, không do Midnight. Chưa sửa. | `shell.dart`: `fillColor` trong suốt khi `BackdropSkin.decorated(context)`; Classic / phạm vi khác giữ `surfaceSolid` | PASS |
| `/login` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/register` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/transactions` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nền do lớp anh em trong Stack vẽ | — | PASS |
| `/tx/edit` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/stats` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nhãn tab | — | PASS |
| `/accounts` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/accounts/edit` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/currencies` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/market` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Scaffold `backgroundColor: scheme.surface` cứng → nền đục #0A122A 360×800 che lớp nền | `market.dart`: `backgroundColor` = null khi có nền trang trí; Classic giữ `scheme.surface` | PASS |
| `/market/:id` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/categories` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/budgets` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/jars` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/debts` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/net-worth` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/net-worth/item/:id` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/debts/edit` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/debts/detail` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/recurring` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/jars/detail` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/electricity` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/love` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/cycle` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/reminders` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/reminders/edit` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/schedule` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nền do lớp anh em trong Stack vẽ | — | PASS |
| `/schedule/edit` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/schedule/important` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/schedule/detail` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nền do lớp anh em trong Stack vẽ<br>Chip "Lịch trình" trắng trên màu lịch (#0090FF → ~3.7:1), không phụ thuộc Midnight. Chưa sửa. | — | PASS |
| `/feed` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: chữ trên gradient trang trí<br>Chữ cái avatar trắng trên màu tự gán #FFC53D 1.58:1 (Classic cũng vậy). Chưa sửa. | — | PASS |
| `/profile` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/feed/compose` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/friends` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nhãn tab | — | PASS |
| `/post` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/notifications` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/chat` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/home` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/style` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | 1 ô xem trước StyleBackdrop bên trong trang (đúng thiết kế) | — | PASS |
| `/settings/menu` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/sync` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/import-mm` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/notifications` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/time` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/admin` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nhãn tab | — | PASS |
| `/admin/market` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nền do lớp anh em trong Stack vẽ | — | PASS |
| `/admin/reports` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Tương phản AppBar không đo tự động: nền do lớp anh em trong Stack vẽ | — | PASS |
| `/admin/logs` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/admin/system-logs` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/legal/:doc` | Nền đặc có chủ đích (`decorate: false`), theme tối | 0 (đúng) | Không | — | PASS |
| `/settings/blocked` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/settings/delete-account` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Không | — | PASS |
| `/chat/room` | Khung route: nền sao tĩnh, Scaffold/AppBar trong suốt | 1 | Thân phòng chat phủ gradient đục `surface → surface+5% primary` (360×744) che lớp nền<br>Tương phản AppBar không đo tự động: chữ trên gradient trang trí<br>Chữ cái avatar trắng trên màu tự gán #8D8D86 3.34:1 (Classic cũng vậy). Chưa sửa. | `chat.dart` (UI phòng chat, không đụng mã thông báo): bỏ gradient khi có nền trang trí | PASS |

**Tổng: 54 PASS · 0 FAIL · 0 BLOCKED** (54 route; PASS = đạt cả ca Midnight lẫn Classic sau khi sửa). Không route nào BLOCKED: route cần mạng được dựng ở trạng thái ngoại tuyến bằng API giả.

## Sửa đã làm (chỉ dựa trên bằng chứng từ test)

| Tệp | Thay đổi | Bằng chứng trước khi sửa |
|---|---|---|
| `app/lib/features/shell.dart` | `FadeThroughTransition.fillColor` trong suốt khi có nền trang trí phía sau | `/` Midnight: `ColoredBox #FF0A122A 360×722 (… < AppShell)` |
| `app/lib/features/market.dart` | `Scaffold.backgroundColor` = null khi có nền trang trí | `/market` Midnight: `Scaffold nền #FF0A122A che lớp nền`, `Material #FF0A122A 360×800` |
| `app/lib/features/chat.dart` | Bỏ gradient nền thân phòng chat khi có nền trang trí | `/chat/room` Midnight: `DecoratedBox #FF0A122A 360×744 (… < ChatRoomPage)` |

Classic / phạm vi "chỉ trang chủ" không đổi: nhánh `BackdropSkin.decorated == false` giữ nguyên giá trị cũ.

## Còn tồn đọng (chưa sửa)

- **Chữ cái avatar** (`UserAvatar`, `social.dart`): chữ trắng trên gradient màu tự gán theo tên. Với `#FFC53D` chỉ ~1.58:1, `#8D8D86` ~3.34:1. Có ở mọi phong cách, không do Midnight.
- **Chip trong hero chi tiết lịch** (`/schedule/detail`): chữ trắng trên màu lịch người dùng chọn; màu sáng cho ~3.7:1. Không phụ thuộc Midnight.
- **Tương phản không đo tự động**: nhãn tab có chỉ báo do `TabBar` vẽ (`/stats`, `/friends`, `/admin`), viên chỉ báo trượt trong `Stack` (`/transactions`, `/schedule`, `/admin/market`, `/admin/reports`), gradient trang trí trên AppBar (`/`, `/feed`, `/chat/room`). Cần kiểm bằng mắt.
- `app/lib/features/stats.dart`, `app/lib/data/logic.dart`: `/stats` đạt cả hai ca, không thấy vấn đề Midnight. Không sửa hai tệp này.
- Route xã hội / quản trị mới chỉ được kiểm ở trạng thái ngoại tuyến / rỗng; giao diện khi có dữ liệu máy chủ thật chưa được dựng trong test.
- Lỗi seed trong test (trùng bản ghi tiền tệ VND làm `DropdownButton` ở `/accounts/edit`, `/debts/edit` báo lỗi) do chính test gây ra và đã sửa trong test, không phải lỗi app.
