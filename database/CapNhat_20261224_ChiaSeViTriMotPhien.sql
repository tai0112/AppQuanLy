-- MAP-01 · migration 20261224082041_ChiaSeViTriMotPhien (idempotent, sinh bằng `dotnet ef migrations script ChiaSeViTri ChiaSeViTriMotPhien --idempotent`).
-- Sao lưu trước; chạy trên bản sao trước. XACT_ABORT ON: nếu bước kiểm tra THROW thì cả transaction rollback, không tạo index nửa vời.
SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261224082041_ChiaSeViTriMotPhien'
)
BEGIN
    DECLARE @khoa int;
    SELECT @khoa = COUNT(*) FROM [ChiaSeViTri] WITH (TABLOCKX, HOLDLOCK);
    DECLARE @now datetimeoffset = TODATETIMEOFFSET(SYSUTCDATETIME(), 0);

    UPDATE s SET [DungLuc] = s.[HetHanLuc], [LyDoDung] = 2, [ViDo] = NULL, [KinhDo] = NULL, [SaiSoMet] = NULL,
        [TamDungLuc] = NULL, [LyDoTamDung] = NULL, [NgayCapNhat] = @now
    FROM [ChiaSeViTri] s
    WHERE s.[DungLuc] IS NULL AND s.[NgayXoa] IS NULL AND s.[HetHanLuc] <= @now
      AND s.[NguoiDungId] IN (SELECT [NguoiDungId] FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL
                              GROUP BY [NguoiDungId] HAVING COUNT(*) > 1);

    WITH xep AS (
        SELECT [Id], ROW_NUMBER() OVER (PARTITION BY [NguoiDungId] ORDER BY [NgayTao] DESC, [Id] DESC) AS thu_tu
        FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL)
    UPDATE s SET [DungLuc] = @now, [LyDoDung] = 3, [ViDo] = NULL, [KinhDo] = NULL, [SaiSoMet] = NULL,
        [TamDungLuc] = NULL, [LyDoTamDung] = NULL, [NgayCapNhat] = @now
    FROM [ChiaSeViTri] s JOIN xep ON xep.[Id] = s.[Id]
    WHERE xep.thu_tu > 1;

    IF EXISTS (SELECT 1 FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL GROUP BY [NguoiDungId] HAVING COUNT(*) > 1)
        THROW 51001, N'MAP-01: không xác định được phiên chia sẻ vị trí hợp lệ duy nhất cho mỗi người dùng — dừng migration ChiaSeViTriMotPhien. Chạy database/KiemTra_20261224_ChiaSeViTri_Trung.sql để xem nhóm trùng.', 1;
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261224082041_ChiaSeViTriMotPhien'
)
BEGIN
    EXEC(N'CREATE UNIQUE INDEX [UX_ChiaSeViTri_NguoiDungId_DangChay] ON [ChiaSeViTri] ([NguoiDungId]) WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL');
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261224082041_ChiaSeViTriMotPhien'
)
BEGIN
    INSERT INTO [__EFMigrationsHistory] ([MigrationId], [ProductVersion])
    VALUES (N'20261224082041_ChiaSeViTriMotPhien', N'10.0.15');
END;

COMMIT;
GO

