import "server-only";
import { serverConfig } from "../lintin/config";

/** Cookie phiên: ID ngẫu nhiên, HttpOnly, SameSite=Lax, Path=/. Production: Secure + tiền tố __Host- (không chia sẻ subdomain). */
export function sessionCookieName() {
  return serverConfig().secureCookie ? "__Host-lt_sid" : "lt_sid";
}

export function sessionCookieOptions() {
  return { httpOnly: true, secure: serverConfig().secureCookie, sameSite: "lax" as const, path: "/" };
}
