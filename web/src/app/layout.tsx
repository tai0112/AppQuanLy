import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import { cookies } from "next/headers";
import "./globals.css";
import { Providers } from "@/components/providers";
import { ThemeProvider } from "@/components/theme/theme-provider";
import { ThemePickerDrawer } from "@/components/theme/theme-picker";
import { computeCustomHexVars, getPaletteMeta, parseThemeCookie, THEME_COOKIE, THEME_INIT_SCRIPT } from "@/lib/theme";

/** Be Vietnam Pro — cùng phông với ứng dụng điện thoại (bản rút gọn Latin + tiếng Việt, tự phục vụ, không gọi ra ngoài). */
const beVietnam = localFont({
  src: [
    { path: "./fonts/BeVietnamPro-Regular.woff2", weight: "400" },
    { path: "./fonts/BeVietnamPro-Medium.woff2", weight: "500" },
    { path: "./fonts/BeVietnamPro-SemiBold.woff2", weight: "600" },
    { path: "./fonts/BeVietnamPro-Bold.woff2", weight: "700" },
  ],
  variable: "--font-app",
  display: "swap",
});

export const metadata: Metadata = {
  title: { default: "LinTin", template: "%s · LinTin" },
  description: "Quản lý tài chính cá nhân LinTin",
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: dark)", color: "#12131F" },
    { color: "#F5F5FB" },
  ],
};

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const jar = await cookies();
  const pref = parseThemeCookie(jar.get(THEME_COOKIE)?.value);
  const meta = getPaletteMeta(pref.palette);
  const explicitMode = pref.mode === "light" || pref.mode === "dark" ? pref.mode : undefined;
  const customVars = pref.customHex && explicitMode ? computeCustomHexVars(pref.customHex, explicitMode) : undefined;

  return (
    <html
      lang="vi"
      className={beVietnam.variable}
      suppressHydrationWarning
      data-theme={pref.palette}
      data-mode={pref.mode}
      {...(explicitMode ? { "data-effective-mode": explicitMode } : {})}
      style={customVars as React.CSSProperties | undefined}
    >
      <head>
        <meta name="theme-color" content={explicitMode === "dark" ? meta.darkBg : meta.lightBg} />
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT_SCRIPT }} />
      </head>
      <body className="font-sans antialiased">
        <ThemeProvider initialTheme={pref}>
          <Providers>
            {children}
            <ThemePickerDrawer />
          </Providers>
        </ThemeProvider>
      </body>
    </html>
  );
}
