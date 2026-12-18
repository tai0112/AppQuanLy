"use client";

import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";
import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import { BffError, request, setCsrf } from "@/lib/bff";

export interface SessionInfo {
  userId: string;
  username: string;
  displayName: string;
  csrf: string;
  roles: string[];
  codes: string[];
}

const SessionCtx = createContext<{ session: SessionInfo; can: (...codes: string[]) => boolean; refresh: () => void } | null>(null);

export function useSession() {
  const s = useContext(SessionCtx);
  if (!s) throw new Error("useSession ngoài SessionProvider");
  return s;
}

function makeClient() {
  return new QueryClient({
    defaultOptions: {
      queries: {
        staleTime: 15_000,
        refetchOnWindowFocus: true,
        retry: (count, err) => !(err instanceof BffError && [401, 403, 404, 422].includes(err.status)) && count < 2,
      },
      mutations: { retry: false }, // không tự gửi lại thao tác ghi
    },
  });
}

export function Providers({ children }: { children: ReactNode }) {
  const [client] = useState(makeClient);
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}

/**
 * Phiên phía client: tải /bff/session (người dùng + quyền + CSRF). Cache truy vấn gắn userId; đổi tài khoản thì
 * trang tải lại toàn bộ (đăng nhập / đăng xuất dùng điều hướng đầy đủ) nên không thấy cache của người trước.
 */
export function SessionProvider({ initialUserId, children }: { initialUserId: string; children: ReactNode }) {
  const q = useQuery({
    queryKey: ["session", initialUserId],
    queryFn: ({ signal }) => request<SessionInfo>("/bff/session", { signal }),
    refetchInterval: 120_000,
  });
  const [forced, setForced] = useState(0);
  useEffect(() => {
    if (q.data) setCsrf(q.data.csrf);
  }, [q.data]);
  useEffect(() => {
    if (forced) request<SessionInfo>("/bff/session?refresh=1").then(() => q.refetch()).catch(() => undefined);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [forced]);
  if (q.data && q.data.userId !== initialUserId) {
    // Phiên đã đổi người dùng ở tab khác → tải lại sạch
    if (typeof window !== "undefined") window.location.reload();
    return null;
  }
  if (!q.data)
    return (
      <div className="grid min-h-screen place-items-center text-muted" role="status">
        {q.isError ? "Không tải được phiên đăng nhập. Tải lại trang." : "Đang tải…"}
      </div>
    );
  const session = q.data;
  return (
    <SessionCtx.Provider value={{ session, can: (...codes) => codes.some((c) => session.codes.includes(c)), refresh: () => setForced((x) => x + 1) }}>
      {children}
    </SessionCtx.Provider>
  );
}
