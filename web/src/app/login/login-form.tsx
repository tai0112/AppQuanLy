"use client";

import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { useState } from "react";
import { Icon } from "@/components/shell/icons";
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
  const [visible, setVisible] = useState(false);
  const [error, setError] = useState<string | null>(expired ? "Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại." : null);

  async function onSubmit(v: Form) {
    setError(null);
    try {
      await request("/bff/auth/login", { method: "POST", body: v, redirectOn401: false });
      // Tải lại toàn trang: bộ nhớ đệm của tài khoản trước (nếu có) không còn
      window.location.assign(next);
    } catch (e) {
      setVisible(false);
      setValue("password", "");
      setError(e instanceof BffError ? e.message : "Đăng nhập thất bại");
    }
  }

  return (
    <form onSubmit={handleSubmit(onSubmit)} className="relative flex flex-col justify-center gap-5 px-6 py-8 sm:px-10 sm:py-12 lg:px-16 lg:py-20" noValidate>
      <div className="absolute top-6 right-6">
        <ThemeTrigger compact />
      </div>
      <div className="mb-2">
        <h1 className="pr-14 text-[26px] leading-tight font-bold tracking-tight lg:pr-0 lg:text-3xl">Đăng nhập LinTin</h1>
        <p className="mt-2 text-sm text-muted">Dùng cùng tài khoản với ứng dụng trên điện thoại.</p>
      </div>
      {error && (
        <p role="alert" className="rounded-xl bg-expense/10 px-3 py-2 text-sm text-expense">
          {error}
        </p>
      )}
      <Field label="Email hoặc tên đăng nhập" error={formState.errors.login?.message}>
        {(id, d) => (
          <div className="relative mt-1">
            <Icon name="people" className="pointer-events-none absolute top-1/2 left-4 -translate-y-1/2 text-muted" />
            <Input id={id} className="min-h-13 pl-12!" aria-describedby={d} aria-invalid={!!formState.errors.login}
              autoComplete="username" autoCapitalize="none" spellCheck={false} autoFocus {...register("login")} />
          </div>
        )}
      </Field>
      <Field label="Mật khẩu" error={formState.errors.password?.message}>
        {(id, d) => (
          <div className="relative mt-1">
            <Icon name="lock" className="pointer-events-none absolute top-1/2 left-4 -translate-y-1/2 text-muted" />
            <Input id={id} className="min-h-13 px-12!" aria-describedby={d} aria-invalid={!!formState.errors.password}
              type={visible ? "text" : "password"} autoComplete="current-password" {...register("password")} />
            <button type="button" className="absolute top-1/2 right-1 grid size-11 -translate-y-1/2 place-items-center rounded-lg text-muted hover:text-brand-600"
              aria-label={visible ? "Ẩn mật khẩu" : "Hiện mật khẩu"} onClick={() => setVisible(!visible)}>
              <Icon name={visible ? "off" : "eye"} />
            </button>
          </div>
        )}
      </Field>
      <Button type="submit" busy={formState.isSubmitting} className="mt-2 min-h-13 font-semibold">
        {formState.isSubmitting ? "Đang đăng nhập…" : "Đăng nhập"}
        {!formState.isSubmitting && <Icon name="right" size={17} />}
      </Button>
    </form>
  );
}
