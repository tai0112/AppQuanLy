import { LogoutButton } from "./logout-button";

export const metadata = { title: "Chưa có quyền" };

export default function NoAccess() {
  return (
    <main className="grid min-h-screen place-items-center px-4">
      <div className="surface anim-in flex max-w-md flex-col gap-3 rounded-2xl p-6 text-center">
        <h1 className="text-xl font-semibold">Tài khoản chưa được cấp chức năng trên web</h1>
        <p className="text-sm text-muted">Liên hệ quản trị viên để được cấp quyền, hoặc đăng nhập bằng tài khoản khác.</p>
        <LogoutButton />
      </div>
    </main>
  );
}
