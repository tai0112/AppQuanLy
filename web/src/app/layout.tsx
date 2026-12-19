import type { Metadata, Viewport } from "next";
import { cookies } from "next/headers";
import "./globals.css";
import { Providers } from "@/components/providers";
import { ThemeProvider } from "@/components/theme/theme-provider";
import { ThemePickerDrawer } from "@/components/theme/theme-picker";
import { computeCustomHexVars, getPaletteMeta, parseThemeCookie, THEME_COOKIE, THEME_INIT_SCRIPT } from "@/lib/theme";

export const metadata: Metadata = {
  title: { default: "LinTin", template: "%s · LinTin" },
  description: "Quản lý tài chính cá nhân LinTin",
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: dark)", color: "#0C1919" },
    { color: "#F3F7F6" },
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
