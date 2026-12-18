/** Phong bì trả về của API .NET (ApiResponse). */
export interface ApiEnvelope<T = unknown> {
  success: boolean;
  data: T | null;
  error: { code: string; message: string; details?: unknown } | null;
}

export interface UpstreamResult {
  status: number;
  body: ApiEnvelope | null;
  retryAfter?: string | null;
  /** Nội dung nhị phân (chỉ khi yêu cầu binary và máy chủ trả 200 kiểu ảnh). */
  bytes?: ArrayBuffer;
  contentType?: string;
  /** Bị chặn ở tầng xác thực (JWT không hợp lệ / hết hạn) → yêu cầu CHƯA được xử lý, an toàn để thử lại sau refresh. */
  authChallenge: boolean;
}

export interface AuthPayload {
  accessToken: string;
  accessTokenExpiresAt: string;
  refreshToken: string;
  user: { id: string; email: string; username: string; displayName: string; avatarFileId?: string | null };
}

export interface MyPermissions {
  roles: string[];
  codes: string[];
  menu: unknown[];
}
