// Dựng dữ liệu thử cho E2E trên CSDL THỬ (không bao giờ chạy với CSDL thật).
// Cần: API đang chạy (E2E_API, vd http://127.0.0.1:5099/api/v1) trỏ tới CSDL thử E2E_DB; SQL Server thử trong container E2E_SQL_CONTAINER;
// MSSQL_SA_PASSWORD (đọc từ môi trường, không in ra). Kết quả: tests/e2e/.state.json (đã gitignore).
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";

const API = process.env.E2E_API ?? "http://127.0.0.1:5099/api/v1";
const DB = process.env.E2E_DB ?? "LHT_E2E_Web";
const CONTAINER = process.env.E2E_SQL_CONTAINER ?? "lht-sqlserver";
if (!/^LHT_E2E_/i.test(DB)) throw new Error("E2E_DB phải bắt đầu bằng LHT_E2E_ (chống chạy nhầm CSDL thật)");
if (!process.env.MSSQL_SA_PASSWORD) throw new Error("Thiếu MSSQL_SA_PASSWORD");

const run = randomBytes(3).toString("hex");
const pw = "E2e!" + randomBytes(9).toString("base64url");

async function call(method, path, body, token) {
  const r = await fetch(API + path, {
    method,
    headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const j = await r.json().catch(() => null);
  if (!r.ok || !j?.success) throw new Error(`${method} ${path} → ${r.status} ${JSON.stringify(j?.error)}`);
  return j.data;
}

async function user(key, name) {
  const username = `e2e_${key}_${run}`;
  await call("POST", "/auth/register", { email: `${username}@example.test`, username, password: pw, displayName: name, acceptTerms: true });
  const a = await call("POST", "/auth/login", { login: username, password: pw });
  return { key, username, password: pw, displayName: name, id: a.user.id, token: a.accessToken };
}

function sql(q) {
  return execFileSync("docker", ["exec", "-e", "SQLCMDPASSWORD", CONTAINER, "/opt/mssql-tools18/bin/sqlcmd", "-S", "localhost", "-U", "sa", "-C", "-d", DB, "-b", "-h", "-1", "-W", "-Q", "SET NOCOUNT ON; SET QUOTED_IDENTIFIER ON; " + q], {
    env: { ...process.env, SQLCMDPASSWORD: process.env.MSSQL_SA_PASSWORD },
    encoding: "utf8",
  }).trim();
}

const users = {
  a: await user("a", "Người dùng A"),
  b: await user("b", "Người dùng B"),
  admin: await user("admin", "Quản trị gốc"),
  viewer: await user("viewer", "Admin chỉ xem"),
  editor: await user("editor", "Admin được sửa"),
  usermgr: await user("usermgr", "Quản lý tài khoản"),
  creator: await user("creator", "Admin chỉ được thêm"),
  // C: tên rất dài, kỳ bắt đầu ngày 15, hơn 9 danh mục chi, số tiền hàng tỷ
  c: await user("c", "Nguyễn Thị Phương Thảo Người Dùng Có Tên Rất Dài Để Kiểm Tra Bố Cục"),
  // H: 1.001 khoản thu chi trải 3 năm, tháng hiện tại trống
  h: await user("h", "Người dùng lịch sử dài"),
  // D: dữ liệu tương đương mẫu V4 (tháng mốc: thu 18.500.000, chi 10.200.000, 9 khoản chi, Ăn uống 3 khoản 2.650.000)
  d: await user("d", "Lê Hữu Tài"),
  // FX: chỉ có chi, một khoản USD không có tỷ giá
  fx: await user("fx", "Người dùng thiếu tỷ giá"),
  // Kế hoạch (đợt C): P có hũ để nạp / rút; quản trị Kế hoạch (xem + quyền riêng ngân sách / hũ); NP chỉ có quyền Giao dịch
  p: await user("p", "Người dùng hũ tiết kiệm"),
  planadmin: await user("planadmin", "Admin xem kế hoạch"),
  np: await user("np", "Người dùng không có kế hoạch"),
  // Đợt D: BJ chỉ có quyền Định mức + Hũ (KHÔNG có Giao dịch); BIG số tiền 15 chữ số + tên nguồn dài
  bj: await user("bj", "Người dùng chỉ có kế hoạch"),
  big: await user("big", "Người dùng số tiền mười lăm chữ số có tên hiển thị rất dài để thử bố cục"),
};

// Bootstrap: gán vai trò ADMIN cho tài khoản quản trị gốc trực tiếp trong CSDL thử (ADMIN không có quyền dữ liệu người dùng)
const cols = sql("SELECT STRING_AGG(COLUMN_NAME, ',') FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'NguoiDungVaiTro'");
const roleId = sql("SELECT TOP 1 Id FROM VaiTro WHERE Ma = 'ADMIN'");
const now = "SYSDATETIMEOFFSET()";
const values = cols.split(",").map((c) => {
  if (c === "Id") return `'${randomUUID()}'`;
  if (c === "NguoiDungId") return `'${users.admin.id}'`;
  if (c === "VaiTroId") return `'${roleId}'`;
  if (/Luc$|At$|^NgayTao|^NgayCapNhat/.test(c)) return now;
  return "DEFAULT";
});
sql(`INSERT INTO NguoiDungVaiTro (${cols.split(",").map((c) => `[${c}]`).join(",")}) VALUES (${values.join(",")})`);
const admin = await call("POST", "/auth/login", { login: users.admin.username, password: pw });
users.admin.token = admin.accessToken;

// Vai trò thử: chỉ xem dữ liệu / xem + sửa / chỉ quản lý tài khoản
const ops = await call("GET", "/admin/operations", undefined, admin.accessToken);
const opId = (code) => ops.find((o) => o.code === code)?.id ?? (() => { throw new Error("Thiếu chức năng " + code); })();
const roles = {};
for (const [code, name, codes] of [
  ["E2E_XEM_" + run, "E2E xem dữ liệu", ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM"]],
  // Quản trị tài chính đầy đủ: xem + ảnh + thêm + sửa + xoá + nhật ký
  ["E2E_SUA_" + run, "E2E quản lý thu chi đầy đủ", ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "QUAN_TRI.DU_LIEU_GIAO_DICH_ANH", "QUAN_TRI.DU_LIEU_GIAO_DICH_TAO", "QUAN_TRI.DU_LIEU_GIAO_DICH_SUA", "QUAN_TRI.DU_LIEU_GIAO_DICH_XOA", "QUAN_TRI.DU_LIEU_NHAT_KY"]],
  ["E2E_TAO_" + run, "E2E chỉ thêm kèm xem", ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "QUAN_TRI.DU_LIEU_GIAO_DICH_TAO"]],
  ["E2E_QLND_" + run, "E2E quản lý tài khoản", ["QUAN_TRI.NGUOI_DUNG"]],
  ["E2E_KH_" + run, "E2E xem kế hoạch người dùng", ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "QUAN_TRI.DU_LIEU_NGAN_SACH_XEM", "QUAN_TRI.DU_LIEU_HU_XEM"]],
  ["E2E_GD_" + run, "E2E chỉ giao dịch", ["TAI_CHINH.GIAO_DICH"]],
  ["E2E_KHCN_" + run, "E2E chỉ kế hoạch cá nhân", ["TAI_CHINH.DINH_MUC", "TAI_CHINH.HU_TIET_KIEM"]],
]) {
  const id = await call("POST", "/admin/roles", { code, name, description: "Vai trò kiểm thử", isActive: true, isDefault: false }, admin.accessToken);
  await call("PUT", `/admin/roles/${id}/operations`, { ids: codes.map(opId) }, admin.accessToken);
  roles[code.split("_")[1]] = id;
}
const all = await call("GET", "/admin/users/paged?pageSize=100&q=" + run, undefined, admin.accessToken);
const rolesOf = (u) => all.items.find((x) => x.id === u.id).roleIds;
await call("PUT", `/admin/users/${users.viewer.id}/roles`, { ids: [...rolesOf(users.viewer), roles.XEM] }, admin.accessToken);
await call("PUT", `/admin/users/${users.editor.id}/roles`, { ids: [...rolesOf(users.editor), roles.SUA] }, admin.accessToken);
await call("PUT", `/admin/users/${users.usermgr.id}/roles`, { ids: [...rolesOf(users.usermgr), roles.QLND] }, admin.accessToken);
await call("PUT", `/admin/users/${users.creator.id}/roles`, { ids: [...rolesOf(users.creator), roles.TAO] }, admin.accessToken);
await call("PUT", `/admin/users/${users.planadmin.id}/roles`, { ids: [...rolesOf(users.planadmin), roles.KH] }, admin.accessToken);
// NP: bỏ vai trò USER mặc định, chỉ còn quyền Giao dịch (không có Định mức / Hũ)
await call("PUT", `/admin/users/${users.np.id}/roles`, { ids: [roles.GD] }, admin.accessToken);
// BJ: bỏ vai trò USER mặc định, chỉ còn Định mức + Hũ (không có Giao dịch / Tài khoản / Danh mục)
await call("PUT", `/admin/users/${users.bj.id}/roles`, { ids: [roles.KHCN] }, admin.accessToken);

// Dữ liệu tài chính qua /sync/push như app (tài khoản, danh mục, giao dịch tháng hiện tại)
async function seedFinance(u, txns) {
  const acc = randomUUID();
  const catIn = randomUUID();
  const catOut = randomUUID();
  const ts = new Date().toISOString();
  const base = { createdAt: ts, updatedAt: ts };
  const changes = [
    { entity: "accounts", data: { id: acc, name: "Ví tiền mặt", type: 1, currencyCode: "VND", openingBalance: 1000000, includeInTotal: true, sortOrder: 0, isArchived: false, ...base } },
    { entity: "categories", data: { id: catIn, name: "Lương", type: 2, sortOrder: 0, ...base } },
    { entity: "categories", data: { id: catOut, name: "Ăn uống", type: 1, sortOrder: 1, ...base } },
  ];
  const ids = [];
  for (const [type, amount, note, daysAgo] of txns) {
    const id = randomUUID();
    ids.push(id);
    const occurredAt = new Date(Date.now() - daysAgo * 3_600_000).toISOString();
    changes.push({ entity: "transactions", data: { id, type, amount, currencyCode: "VND", accountId: acc, categoryId: type === 2 ? catIn : catOut, occurredAt, note, ...base } });
  }
  const res = await call("POST", "/sync/push", { changes }, u.token);
  if (res.rejected.length) throw new Error("Seed bị từ chối: " + JSON.stringify(res.rejected));
  return { accountId: acc, catIn, catOut, txIds: ids };
}
const finA = await seedFinance(users.a, [
  [2, 5000000, "Lương tháng", 1],
  [1, 120000, "Ăn trưa A", 2],
  [1, 80000, "Cà phê A", 3],
]);
const finB = await seedFinance(users.b, [[1, 777000, "Bí mật của B", 1]]);

const ts = new Date().toISOString();
const meta = { createdAt: ts, updatedAt: ts };
async function push(u, changes) {
  for (let i = 0; i < changes.length; i += 200) {
    const res = await call("POST", "/sync/push", { changes: changes.slice(i, i + 200) }, u.token);
    if (res.rejected.length) throw new Error("Seed bị từ chối: " + JSON.stringify(res.rejected.slice(0, 3)));
  }
}

// A: nguồn đã lưu trữ có giao dịch cũ + nguồn không tính vào tổng + chuyển khoản; 2 ảnh thật (dọc lớn + ngang) cho "Ăn trưa A"
const archived = randomUUID();
const outside = randomUUID();
const lastYear = new Date(Date.now() - 400 * 86_400_000).toISOString();
await push(users.a, [
  { entity: "accounts", data: { id: archived, name: "Ví cũ đã lưu trữ", type: 1, currencyCode: "VND", openingBalance: 200000, includeInTotal: true, sortOrder: 1, isArchived: true, ...meta } },
  { entity: "accounts", data: { id: outside, name: "Quỹ riêng ngoài tổng", type: 2, currencyCode: "VND", openingBalance: 3000000, includeInTotal: false, sortOrder: 2, isArchived: false, ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 1, amount: 45000, currencyCode: "VND", accountId: archived, categoryId: finA.catOut, occurredAt: lastYear, note: "Khoản cũ trên ví lưu trữ", ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 3, amount: 300000, currencyCode: "VND", accountId: finA.accountId, toAccountId: outside, occurredAt: new Date(Date.now() - 5 * 3_600_000).toISOString(), note: "Chuyển sang quỹ", ...meta } },
]);
const images = [];
for (const [i, file] of ["receipt-tall.jpg", "photo-wide.jpg"].entries()) {
  const fileId = randomUUID();
  const form = new FormData();
  form.append("id", fileId);
  form.append("file", new Blob([readFileSync(new URL(`./fixtures/${file}`, import.meta.url))], { type: "image/jpeg" }), file);
  const r = await fetch(API + "/files", { method: "POST", headers: { authorization: `Bearer ${users.a.token}` }, body: form });
  if (!r.ok) throw new Error(`Tải ảnh thử thất bại ${r.status}`);
  const att = randomUUID();
  images.push(att);
  await push(users.a, [{ entity: "attachments", data: { id: att, ownerType: 1, ownerId: finA.txIds[1], fileId, sortOrder: i, ...meta } }]);
}
finA.archivedAccountId = archived;
finA.outsideAccountId = outside;
finA.imageIds = images;

// C: ngày bắt đầu kỳ 15, 10 danh mục chi + chưa phân loại, số tiền hàng tỷ
const accC = randomUUID();
const catsC = Array.from({ length: 10 }, (_, i) => ({ id: randomUUID(), name: i === 0 ? "Đầu tư bất động sản và các khoản chi lớn kéo dài" : `Danh mục chi ${i + 1}` }));
const cChanges = [
  { entity: "appSettings", data: { id: randomUUID(), baseCurrencyCode: "VND", financeMonthStartDay: 15, theme: "system", firstDayOfWeek: 1, ...meta } },
  { entity: "accounts", data: { id: accC, name: "Tài khoản ngân hàng chính có tên rất dài", type: 2, currencyCode: "VND", openingBalance: 12345678900, includeInTotal: true, sortOrder: 0, isArchived: false, ...meta } },
  ...catsC.map((c, i) => ({ entity: "categories", data: { id: c.id, name: c.name, type: 1, sortOrder: i, ...meta } })),
];
const amountsC = [1250000000, 450000000, 98000000, 45000000, 12000000, 8500000, 3200000, 1500000, 900000, 400000];
amountsC.forEach((amount, i) =>
  cChanges.push({ entity: "transactions", data: { id: randomUUID(), type: 1, amount, currencyCode: "VND", accountId: accC, categoryId: catsC[i].id, occurredAt: new Date(Date.now() - (i + 1) * 60_000).toISOString(), note: `Chi C ${i + 1}`, ...meta } }),
);
cChanges.push({ entity: "transactions", data: { id: randomUUID(), type: 1, amount: 250000, currencyCode: "VND", accountId: accC, categoryId: null, occurredAt: new Date(Date.now() - 20 * 60_000).toISOString(), note: "Chi C chưa phân loại", ...meta } });
cChanges.push({ entity: "transactions", data: { id: randomUUID(), type: 2, amount: 2500000000, currencyCode: "VND", accountId: accC, categoryId: null, occurredAt: new Date(Date.now() - 30 * 60_000).toISOString(), note: "Thu C", ...meta } });
await push(users.c, cChanges);
const finC = { accountId: accC, categories: catsC.map((c) => c.id), amounts: amountsC };

// H: 1.001 khoản thu chi trải 3 năm, kết thúc trước tháng hiện tại; nhiều dòng trùng thời điểm; một nguồn đã lưu trữ
const accH = randomUUID();
const accH2 = randomUUID();
const inH = randomUUID();
const outH = randomUUID();
const hChanges = [
  { entity: "accounts", data: { id: accH, name: "Ví H", type: 1, currencyCode: "VND", openingBalance: 0, includeInTotal: true, sortOrder: 0, isArchived: false, ...meta } },
  { entity: "accounts", data: { id: accH2, name: "Ví H đã lưu trữ", type: 1, currencyCode: "VND", openingBalance: 0, includeInTotal: true, sortOrder: 1, isArchived: true, ...meta } },
  { entity: "categories", data: { id: inH, name: "Thu H", type: 2, sortOrder: 0, ...meta } },
  { entity: "categories", data: { id: outH, name: "Chi H", type: 1, sortOrder: 1, ...meta } },
];
const today = new Date();
const endH = new Date(today.getFullYear(), today.getMonth(), 1).getTime() - 86_400_000; // trước tháng hiện tại
const startH = endH - 3 * 365 * 86_400_000;
let incomeH = 0;
let expenseH = 0;
const hIds = [];
for (let i = 0; i < 1001; i++) {
  const t = startH + Math.floor(i / 3) * Math.floor((endH - startH) / 334); // mỗi 3 dòng cùng thời điểm
  const income = i % 4 === 0;
  const amount = 1000 + i;
  if (income) incomeH += amount;
  else expenseH += amount;
  const id = randomUUID();
  hIds.push(id);
  hChanges.push({
    entity: "transactions",
    data: { id, type: income ? 2 : 1, amount, currencyCode: "VND", accountId: i % 5 === 0 ? accH2 : accH, categoryId: income ? inH : outH, occurredAt: new Date(t).toISOString(), note: `H#${i}`, ...meta },
  });
}
await push(users.h, hChanges);
const finH = { count: 1001, income: String(incomeH), expense: String(expenseH), oldestNote: "H#0", firstAt: new Date(startH).toISOString() };


// D: tháng mốc = tháng hiện tại nếu đã qua ngày 21 (mọi ngày của mẫu đều ở quá khứ), ngược lại tháng trước. Ngày tương đối, không cố định năm.
const nowD = new Date();
const anchor = nowD.getDate() >= 21 ? new Date(nowD.getFullYear(), nowD.getMonth(), 1) : new Date(nowD.getFullYear(), nowD.getMonth() - 1, 1);
const keyOf = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
const atVn = (y, m, day) => `${y}-${String(m).padStart(2, "0")}-${String(day).padStart(2, "0")}T10:00:00+07:00`;
const banksD = [
  { id: randomUUID(), name: "Vietcombank", type: 2, icon: "account_balance", color: "#18876A", target: 28650000 },
  { id: randomUUID(), name: "Tiền mặt", type: 1, icon: "payments", color: "#496CCC", target: 3650000 },
  { id: randomUUID(), name: "Ví MoMo", type: 3, icon: "account_balance_wallet", color: "#B73583", target: 2180000 },
];
const catsD = [
  ["Nhà ở", 1, "home", "#8768EB"],
  ["Ăn uống", 1, "restaurant", "#FB9376"],
  ["Mua sắm", 1, "shopping_bag", "#42BFA5"],
  ["Di chuyển", 1, "two_wheeler", "#F2BD56"],
  ["Giải trí", 1, "movie", "#709DEC"],
  ["Lương", 2, "payments", "#179974"],
  ["Thu khác", 2, "trending_up", "#379BC5"],
].map(([name, type, icon, color], i) => ({ id: randomUUID(), name, type, icon, color, sortOrder: i }));
const incomeArr = [14, 16, 12, 15, 14, 17, 13, 16, 14, 18, 15, 18.5];
const expArr = [8, 10, 7, 8.4, 9, 11, 7.5, 10, 8.2, 11.5, 9, 10.2];
const txD = [];
const netByBank = [0, 0, 0];
let anchorTxIds = {};
for (let back = 5; back >= 0; back--) {
  const d = new Date(anchor.getFullYear(), anchor.getMonth() - back, 1);
  const j = 12 - back; // dùng số liệu tháng 7..12 của mẫu
  const income = incomeArr[j - 1] * 1e6;
  const exp = expArr[j - 1] * 1e6;
  const r10k = (v) => Math.round(v / 10000) * 10000;
  const rent = Math.min(4.2e6, r10k(exp * 0.412));
  const food = r10k(exp * 0.26);
  const shop = r10k(exp * 0.16);
  const move = Math.min(1060000, r10k(exp * 0.12));
  const fun = exp - rent - food - shop - move;
  const add = (day, title, v, c, b, key) => {
    const id = randomUUID();
    const type = c >= 5 ? 2 : 1;
    const amount = Math.round(v);
    netByBank[b] += type === 2 ? amount : -amount;
    txD.push({ entity: "transactions", data: { id, type, amount, currencyCode: "VND", accountId: banksD[b].id, categoryId: catsD[c].id, occurredAt: atVn(d.getFullYear(), d.getMonth() + 1, day), note: title, ...meta } });
    if (back === 0 && key) anchorTxIds[key] = id;
  };
  add(21, "Bữa trưa văn phòng", 85000, 1, 1, "lunch");
  add(20, "Cà phê cuối tuần", 65000, 4, 2);
  add(19, "Mua đồ gia dụng", shop, 2, 0, "shop");
  add(18, "Thu nhập thêm", income * 0.1, 6, 0);
  add(17, "Đổ xăng", 110000, 3, 1);
  add(15, "Tiền lương", income * 0.9, 5, 0);
  add(13, "Vé xem phim và giải trí", fun - 65000, 4, 2);
  add(11, "Mua thực phẩm", food - 785000, 1, 0);
  add(9, "Đi lại trong tháng", move - 110000, 3, 0);
  add(6, "Ăn uống trong tuần", 700000, 1, 1);
  add(2, "Tiền thuê nhà", rent, 0, 0);
}
await push(users.d, [
  ...banksD.map((b, i) => ({ entity: "accounts", data: { id: b.id, name: b.name, type: b.type, icon: b.icon, color: b.color, currencyCode: "VND", openingBalance: b.target - netByBank[i], includeInTotal: true, sortOrder: i, isArchived: false, ...meta } })),
  ...catsD.map((c) => ({ entity: "categories", data: { id: c.id, name: c.name, type: c.type, icon: c.icon, color: c.color, sortOrder: c.sortOrder, ...meta } })),
  ...txD,
]);
const dTok = users.d.token;
for (const [i, [file, key]] of [["receipt-tall.jpg", "lunch"], ["photo-wide.jpg", "shop"]].entries()) {
  const fileId = randomUUID();
  const form = new FormData();
  form.append("id", fileId);
  form.append("file", new Blob([readFileSync(new URL(`./fixtures/${file}`, import.meta.url))], { type: "image/jpeg" }), file);
  const r = await fetch(API + "/files", { method: "POST", headers: { authorization: `Bearer ${dTok}` }, body: form });
  if (!r.ok) throw new Error(`Tải ảnh thử D thất bại ${r.status}`);
  await push(users.d, [{ entity: "attachments", data: { id: randomUUID(), ownerType: 1, ownerId: anchorTxIds[key], fileId, sortOrder: i, ...meta } }]);
}
const finD = {
  periodKey: keyOf(anchor),
  accounts: banksD.map((b) => ({ id: b.id, name: b.name })),
  categories: catsD.map((c) => ({ id: c.id, name: c.name })),
  income: "18500000",
  expense: "10200000",
  net: "8300000",
};

// FX: chỉ có khoản chi (không có thu), một khoản 20 USD không có tỷ giá
const accFx = randomUUID();
const catFx = randomUUID();
await push(users.fx, [
  { entity: "currencies", data: { id: randomUUID(), code: "USD", name: "Đô la Mỹ", symbol: "$", decimals: 2, symbolPosition: 2, isBase: false, ...meta } },
  { entity: "accounts", data: { id: accFx, name: "Ví FX", type: 1, currencyCode: "VND", openingBalance: 1000000, includeInTotal: true, sortOrder: 0, isArchived: false, ...meta } },
  { entity: "categories", data: { id: catFx, name: "Chi FX", type: 1, sortOrder: 0, ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 1, amount: 500000, currencyCode: "VND", accountId: accFx, categoryId: catFx, occurredAt: new Date(Date.now() - 3_600_000).toISOString(), note: "Chi VND", ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 1, amount: 20, currencyCode: "USD", accountId: accFx, categoryId: catFx, occurredAt: new Date(Date.now() - 2 * 3_600_000).toISOString(), note: "Chi USD", ...meta } },
]);

// D: định mức tháng — Ăn uống 2.000.000 (đã chi 2.650.000 → 132,5%, vượt), Mua sắm 3.000.000; Nhà ở chưa có hạn mức
const budgetD = { food: randomUUID(), shop: randomUUID() };
await push(users.d, [
  { entity: "budgets", data: { id: budgetD.food, name: "Ăn uống", scope: 2, refId: catsD[1].id, period: 3, limitAmount: 2000000, currencyCode: "VND", warnPercent: 80, isActive: true, ...meta } },
  { entity: "budgets", data: { id: budgetD.shop, name: "Mua sắm", scope: 2, refId: catsD[2].id, period: 3, limitAmount: 3000000, currencyCode: "VND", warnPercent: 80, isActive: true, ...meta } },
]);
finD.budgets = budgetD;

// P: một nguồn tiền, một hũ "Quỹ dự phòng" mục tiêu 10.000.000 đã nạp 1.000.000 (qua lịch sử, như app)
const accP = randomUUID();
const jarP = randomUUID();
await push(users.p, [
  { entity: "accounts", data: { id: accP, name: "Ví P", type: 1, currencyCode: "VND", openingBalance: 5000000, includeInTotal: true, sortOrder: 0, isArchived: false, ...meta } },
  { entity: "savingsJars", data: { id: jarP, name: "Quỹ dự phòng", targetAmount: 10000000, currencyCode: "VND", priority: 2, ...meta } },
  { entity: "jarTransactions", data: { id: randomUUID(), jarId: jarP, accountId: accP, amount: 1000000, note: "Nạp lần đầu", occurredAt: new Date(Date.now() - 86_400_000).toISOString(), ...meta } },
]);
const finP = { accountId: accP, jarId: jarP };

// FX: định mức tháng "Chi FX" 400.000 — đã chi 500.000 quy đổi được (≥ 100% → vượt), 20 USD thiếu tỷ giá không cộng 1:1
const budgetFx = randomUUID();
await push(users.fx, [
  { entity: "budgets", data: { id: budgetFx, name: "Chi FX", scope: 2, refId: catFx, period: 3, limitAmount: 400000, currencyCode: "VND", warnPercent: 80, isActive: true, ...meta } },
]);

// BJ (chỉ quyền Kế hoạch): dữ liệu dựng như app — một nguồn, một danh mục chi, một khoản chi, định mức tổng + hũ
const accBj = randomUUID();
const catBj = randomUUID();
const budgetBj = randomUUID();
const jarBj = randomUUID();
await push(users.bj, [
  { entity: "accounts", data: { id: accBj, name: "Ví BJ", type: 1, currencyCode: "VND", openingBalance: 2000000, includeInTotal: true, sortOrder: 0, isArchived: false, ...meta } },
  { entity: "categories", data: { id: catBj, name: "Chi BJ", type: 1, sortOrder: 0, ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 1, amount: 250000, currencyCode: "VND", accountId: accBj, categoryId: catBj, occurredAt: new Date(Date.now() - 3_600_000).toISOString(), note: "Chi BJ", ...meta } },
  { entity: "budgets", data: { id: budgetBj, name: "Tổng chi BJ", scope: 1, period: 3, limitAmount: 1000000, currencyCode: "VND", warnPercent: 80, isActive: true, ...meta } },
  { entity: "savingsJars", data: { id: jarBj, name: "Hũ BJ", targetAmount: 5000000, currencyCode: "VND", priority: 2, ...meta } },
]);

// BIG: số tiền 15 chữ số (999.999.999.999.999 thu, 123.456.789.012.345 chi) + tên nguồn / danh mục rất dài
const accBig = randomUUID();
const catBigIn = randomUUID();
const catBigOut = randomUUID();
await push(users.big, [
  { entity: "accounts", data: { id: accBig, name: "Tài khoản tiết kiệm dài hạn ở ngân hàng thương mại cổ phần có tên rất rất dài", type: 2, currencyCode: "VND", openingBalance: 0, includeInTotal: true, sortOrder: 0, isArchived: false, ...meta } },
  { entity: "categories", data: { id: catBigIn, name: "Thu nhập từ hoạt động kinh doanh và đầu tư dài hạn", type: 2, sortOrder: 0, ...meta } },
  { entity: "categories", data: { id: catBigOut, name: "Chi phí đầu tư bất động sản và các dự án dài hạn khác", type: 1, sortOrder: 1, ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 2, amount: 999999999999999, currencyCode: "VND", accountId: accBig, categoryId: catBigIn, occurredAt: new Date(Date.now() - 2 * 3_600_000).toISOString(), note: "Thu cực lớn mười lăm chữ số", ...meta } },
  { entity: "transactions", data: { id: randomUUID(), type: 1, amount: 123456789012345, currencyCode: "VND", accountId: accBig, categoryId: catBigOut, occurredAt: new Date(Date.now() - 3_600_000).toISOString(), note: "Chi cực lớn mười lăm chữ số", ...meta } },
]);
const finX = { fxBudgetId: budgetFx, bjBudgetId: budgetBj, bjJarId: jarBj };

for (const u of Object.values(users)) delete u.token;
writeFileSync(new URL("./.state.json", import.meta.url), JSON.stringify({ run, api: API, users, finA, finB, finC, finH, finD, finP, finX }, null, 2));
console.log(`Đã dựng dữ liệu thử (run ${run}): ${Object.keys(users).length} tài khoản, vai trò ${Object.keys(roles).join("/")}`);
