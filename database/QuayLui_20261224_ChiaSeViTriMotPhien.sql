-- MAP-01 · QUAY LUI migration ChiaSeViTriMotPhien: chỉ gỡ unique index. KHÔNG đụng dữ liệu — phiên đã dừng vẫn dừng (không hồi sinh chia sẻ).
-- Chỉ chạy SAU khi đã đưa API về bản không cần index (bản cũ vẫn chạy được khi còn index).
SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261224082041_ChiaSeViTriMotPhien'
)
BEGIN
    DROP INDEX [UX_ChiaSeViTri_NguoiDungId_DangChay] ON [ChiaSeViTri];
END;

IF EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261224082041_ChiaSeViTriMotPhien'
)
BEGIN
    DELETE FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261224082041_ChiaSeViTriMotPhien';
END;

COMMIT;
GO

