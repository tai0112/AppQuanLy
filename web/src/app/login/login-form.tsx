"use client";

import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { useState } from "react";
import { Button } from "@/components/ui/button";
import { Field, Input } from "@/components/ui/field";
import { ThemeTrigger } from "@/components/theme/theme-picker";
import { BffError, request } from "@/lib/bff";

const schema = z.object({
  login: z.string().trim().min(1, "Nhập email hoặc tên đăng nhập"),
  password: z.string().min(1, "Nhập mật khẩu"),
});
type Form = z.infer<typeof schema>;

export function LoginForm({ next, expired }: { next: string; expired: boolean }) {
  const { register, handleSubmit, formState, setValue } = useForm<Form>({ resolver: zodResolver(schema) });
  const [error, setError] = useState<string | null>(expired ? "Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại." : null);

  async function onSubmit(v: Form) {
    setError(null);
    try {
      await request("/bff/auth/login", { method: "POST", body: v, redirectOn401: false });
      // Tải lại toàn trang: bộ nhớ đệm của tài khoản trước (nếu có) không còn
      window.location.assign(next);
    } catch (e) {
      setValue("password", "");
      setError(e instanceof BffError ? e.message : "Đăng nhập thất bại");
    }
  }

  return (
    <form onSubmit={handleSubmit(onSubmit)} className="surface anim-in flex w-full max-w-sm flex-col gap-4 rounded-2xl p-6 shadow-sm" noValidate>
      <div className="flex items-start justify-between gap-3">
        <div className="flex items-center gap-3">
          <span className="grid size-10 shrink-0 place-items-center rounded-xl bg-[var(--balance)] text-lg font-bold text-white">L</span>
          <div>
            <h1 className="text-xl font-semibold">Đăng nhập LinTin</h1>
            <p className="text-sm text-muted">Dùng cùng tài khoản với ứng dụng</p>
          </div>
        </div>
        <ThemeTrigger compact />
      </div>
      {error && (
        <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
          {error}
        </p>
      )}
      <Field label="Email hoặc tên đăng nhập" error={formState.errors.login?.message}>
        {(id, d) => <Input id={id} aria-describedby={d} aria-invalid={!!formState.errors.login} autoComplete="username" autoFocus {...register("login")} />}
      </Field>
      <Field label="Mật khẩu" error={formState.errors.password?.message}>
        {(id, d) => <Input id={id} aria-describedby={d} aria-invalid={!!formState.errors.password} type="password" autoComplete="current-password" {...register("password")} />}
      </Field>
      <Button type="submit" busy={formState.isSubmitting}>
        Đăng nhập
      </Button>
    </form>
  );
}
