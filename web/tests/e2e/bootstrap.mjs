// Dựng dữ liệu thử cho E2E trên CSDL THỬ (không bao giờ chạy với CSDL thật).
// Cần: API đang chạy (E2E_API, vd http://127.0.0.1:5099/api/v1) trỏ tới CSDL thử E2E_DB; SQL Server thử trong container E2E_SQL_CONTAINER;
// MSSQL_SA_PASSWORD (đọc từ môi trường, không in ra). Kết quả: tests/e2e/.state.json (đã gitignore).
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { writeFileSync } from "node:fs";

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
  ["E2E_SUA_" + run, "E2E sửa dữ liệu", ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM", "QUAN_TRI.DU_LIEU_GIAO_DICH_SUA", "QUAN_TRI.DU_LIEU_NHAT_KY"]],
  ["E2E_QLND_" + run, "E2E quản lý tài khoản", ["QUAN_TRI.NGUOI_DUNG"]],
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

for (const u of Object.values(users)) delete u.token;
writeFileSync(new URL("./.state.json", import.meta.url), JSON.stringify({ run, api: API, users, finA, finB }, null, 2));
console.log(`Đã dựng dữ liệu thử (run ${run}): ${Object.keys(users).length} tài khoản, vai trò ${Object.keys(roles).join("/")}`);
