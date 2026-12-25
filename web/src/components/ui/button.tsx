import { forwardRef, type ButtonHTMLAttributes } from "react";

type Variant = "primary" | "secondary" | "ghost" | "danger";

const styles: Record<Variant, string> = {
  primary: "btn-glow bg-brand-600 text-[var(--brand-fg)] hover:bg-brand-700 disabled:opacity-50",
  secondary: "surface hover:brightness-95 dark:hover:brightness-125 disabled:opacity-50",
  ghost: "hover:bg-black/5 dark:hover:bg-white/10 disabled:opacity-50",
  danger: "bg-expense text-white hover:brightness-110 disabled:opacity-50",
};

export const Button = forwardRef<HTMLButtonElement, ButtonHTMLAttributes<HTMLButtonElement> & { variant?: Variant; busy?: boolean; size?: "sm" | "md" }>(
  function Button({ variant = "primary", busy, size = "md", className = "", children, disabled, ...rest }, ref) {
    return (
      <button
        ref={ref}
        className={`inline-flex items-center justify-center gap-2 rounded-xl font-medium transition-[background,filter,transform] duration-150 active:scale-[0.98] ${
          size === "sm" ? "px-3 py-1.5 text-sm" : "px-4 py-2"
        } ${styles[variant]} ${className}`}
        disabled={disabled || busy}
        aria-busy={busy || undefined}
        {...rest}
      >
        {busy && <span className="size-4 animate-spin rounded-full border-2 border-current border-t-transparent" aria-hidden />}
        {children}
      </button>
    );
  },
);
