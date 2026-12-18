export interface AdminUser {
  id: string;
  email: string;
  username: string;
  displayName: string;
  roleIds: string[];
  createdAt: string;
  isLocked: boolean;
  lastSeenAt?: string | null;
}
export interface Role {
  id: string;
  code: string;
  name: string;
  description?: string | null;
  isActive: boolean;
  isSystem: boolean;
  isDefault: boolean;
  operationIds: string[];
  userCount: number;
}
export interface Module {
  id: string;
  code: string;
  name: string;
  sortOrder: number;
  isShow: boolean;
}
export interface Operation {
  id: string;
  moduleId: string;
  parentId?: string | null;
  code: string;
  name: string;
  route?: string | null;
  icon?: string | null;
  sortOrder: number;
  isShow: boolean;
}
export interface Paged<T> {
  items: T[];
  page: number;
  pageSize: number;
  totalCount: number;
}
export interface DataOwner {
  id: string;
  username: string;
  displayName: string;
  emailMasked: string;
  isLocked: boolean;
  createdAt: string;
  lastSeenAt?: string | null;
}
export interface DataAccess {
  accessId: string;
  ownerId: string;
  actorId: string;
  actorName: string;
  module: string;
  mode: "view" | "edit";
  reason: string;
  expiresAt: string;
  canEdit: boolean;
  writeFeatureEnabled: boolean;
  canCreate?: boolean;
  canDelete?: boolean;
  canViewImages?: boolean;
}
export interface DataCapabilities {
  canView: boolean;
  canEdit: boolean;
  canViewAudits: boolean;
  writeFeatureEnabled: boolean;
  accessMinutes: number;
  canCreate?: boolean;
  canDelete?: boolean;
  canViewImages?: boolean;
  hasWritePermission?: boolean;
}
export interface DataAudit {
  id: string;
  createdAt: string;
  actorUserId: string;
  actorName?: string | null;
  ownerUserId: string;
  ownerName?: string | null;
  accessId?: string | null;
  action: string;
  targetType?: string | null;
  targetId?: string | null;
  reason?: string | null;
  result: string;
  beforeJson?: string | null;
  afterJson?: string | null;
  requestId?: string | null;
}
