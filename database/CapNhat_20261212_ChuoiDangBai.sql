BEGIN TRANSACTION;
IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE TABLE [ChuoiDangBai] (
        [Id] uniqueidentifier NOT NULL,
        [NguoiDungId] uniqueidentifier NOT NULL,
        [SoNgayHienTai] int NOT NULL,
        [SoNgayDaiNhat] int NOT NULL,
        [NgayDangCuoi] date NULL,
        [TongSoNgayDang] int NOT NULL,
        [TinhLuc] datetimeoffset NOT NULL,
        [NgayTao] datetimeoffset NOT NULL,
        [NgayCapNhat] datetimeoffset NOT NULL,
        [NgayXoa] datetimeoffset NULL,
        CONSTRAINT [PK_ChuoiDangBai] PRIMARY KEY ([Id])
    );
    DECLARE @defaultSchema AS sysname;
    SET @defaultSchema = SCHEMA_NAME();
    DECLARE @description AS sql_variant;
    SET @description = N'Chuỗi đăng bài (bản tóm tắt tính từ bài viết + khôi phục)';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai';
    SET @description = N'Khoá chính (UUID v7 do app sinh)';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'Id';
    SET @description = N'Người dùng';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'NguoiDungId';
    SET @description = N'Số ngày đăng của chuỗi hiện tại';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'SoNgayHienTai';
    SET @description = N'Số ngày đăng của chuỗi dài nhất';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'SoNgayDaiNhat';
    SET @description = N'Ngày đăng gần nhất (giờ Việt Nam)';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'NgayDangCuoi';
    SET @description = N'Số ngày có bài hợp lệ (tổng)';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'TongSoNgayDang';
    SET @description = N'Thời điểm tính (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'TinhLuc';
    SET @description = N'Thời điểm tạo (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'NgayTao';
    SET @description = N'Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'NgayCapNhat';
    SET @description = N'Thời điểm xoá mềm (UTC), NULL = chưa xoá';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'ChuoiDangBai', 'COLUMN', N'NgayXoa';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE TABLE [DotTinhLaiChuoiDangBai] (
        [Id] uniqueidentifier NOT NULL,
        [ChayThu] bit NOT NULL,
        [NguoiChayId] uniqueidentifier NOT NULL,
        [DiemDungNguoiDungId] uniqueidentifier NULL,
        [SoDaXuLy] int NOT NULL,
        [SoThayDoi] int NOT NULL,
        [HoanTatLuc] datetimeoffset NULL,
        [NgayTao] datetimeoffset NOT NULL,
        [NgayCapNhat] datetimeoffset NOT NULL,
        [NgayXoa] datetimeoffset NULL,
        CONSTRAINT [PK_DotTinhLaiChuoiDangBai] PRIMARY KEY ([Id])
    );
    DECLARE @defaultSchema1 AS sysname;
    SET @defaultSchema1 = SCHEMA_NAME();
    DECLARE @description1 AS sql_variant;
    SET @description1 = N'Đợt tính lại chuỗi đăng bài';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai';
    SET @description1 = N'Khoá chính (UUID v7 do app sinh)';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'Id';
    SET @description1 = N'Chỉ chạy thử (không ghi kết quả)';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'ChayThu';
    SET @description1 = N'Người khởi chạy';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'NguoiChayId';
    SET @description1 = N'Điểm dừng: Id người dùng cuối đã xử lý';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'DiemDungNguoiDungId';
    SET @description1 = N'Số người đã xử lý';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'SoDaXuLy';
    SET @description1 = N'Số người có kết quả khác bản đang lưu';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'SoThayDoi';
    SET @description1 = N'Hoàn tất lúc (UTC), NULL = chưa xong';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'HoanTatLuc';
    SET @description1 = N'Thời điểm tạo (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'NgayTao';
    SET @description1 = N'Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'NgayCapNhat';
    SET @description1 = N'Thời điểm xoá mềm (UTC), NULL = chưa xoá';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'DotTinhLaiChuoiDangBai', 'COLUMN', N'NgayXoa';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE TABLE [KhoiPhucChuoiDangBai] (
        [Id] uniqueidentifier NOT NULL,
        [NguoiDungId] uniqueidentifier NOT NULL,
        [NgayBoLo] date NOT NULL,
        [NgayKhoiPhuc] date NOT NULL,
        [ThangTruLuot] int NOT NULL,
        [MaYeuCau] uniqueidentifier NOT NULL,
        [NgayTao] datetimeoffset NOT NULL,
        [NgayCapNhat] datetimeoffset NOT NULL,
        [NgayXoa] datetimeoffset NULL,
        CONSTRAINT [PK_KhoiPhucChuoiDangBai] PRIMARY KEY ([Id])
    );
    DECLARE @defaultSchema2 AS sysname;
    SET @defaultSchema2 = SCHEMA_NAME();
    DECLARE @description2 AS sql_variant;
    SET @description2 = N'Khôi phục chuỗi đăng bài';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai';
    SET @description2 = N'Khoá chính (UUID v7 do app sinh)';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'Id';
    SET @description2 = N'Người dùng';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'NguoiDungId';
    SET @description2 = N'Ngày bỏ lỡ được nối (giờ Việt Nam)';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'NgayBoLo';
    SET @description2 = N'Ngày bấm khôi phục (giờ Việt Nam)';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'NgayKhoiPhuc';
    SET @description2 = N'Tháng trừ lượt (yyyyMM, giờ Việt Nam)';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'ThangTruLuot';
    SET @description2 = N'Mã yêu cầu do app sinh (gửi lại cùng mã không trừ thêm lượt)';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'MaYeuCau';
    SET @description2 = N'Thời điểm tạo (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'NgayTao';
    SET @description2 = N'Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'NgayCapNhat';
    SET @description2 = N'Thời điểm xoá mềm (UTC), NULL = chưa xoá';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'KhoiPhucChuoiDangBai', 'COLUMN', N'NgayXoa';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE TABLE [NhatKyChuoiDangBai] (
        [Id] uniqueidentifier NOT NULL,
        [NguoiDungId] uniqueidentifier NULL,
        [NguoiThucHienId] uniqueidentifier NOT NULL,
        [ThaoTac] nvarchar(40) NOT NULL,
        [LyDo] nvarchar(500) NULL,
        [TruocJson] nvarchar(max) NULL,
        [SauJson] nvarchar(max) NULL,
        [NgayTao] datetimeoffset NOT NULL,
        [NgayCapNhat] datetimeoffset NOT NULL,
        [NgayXoa] datetimeoffset NULL,
        CONSTRAINT [PK_NhatKyChuoiDangBai] PRIMARY KEY ([Id])
    );
    DECLARE @defaultSchema3 AS sysname;
    SET @defaultSchema3 = SCHEMA_NAME();
    DECLARE @description3 AS sql_variant;
    SET @description3 = N'Nhật ký quản trị chuỗi đăng bài';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai';
    SET @description3 = N'Khoá chính (UUID v7 do app sinh)';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'Id';
    SET @description3 = N'Người dùng bị tác động (NULL = thao tác toàn hệ thống)';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'NguoiDungId';
    SET @description3 = N'Người thực hiện';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'NguoiThucHienId';
    SET @description3 = N'Thao tác: recompute / backfill / backfill-dry-run';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'ThaoTac';
    SET @description3 = N'Lý do';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'LyDo';
    SET @description3 = N'Kết quả trước (JSON)';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'TruocJson';
    SET @description3 = N'Kết quả sau (JSON)';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'SauJson';
    SET @description3 = N'Thời điểm tạo (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'NgayTao';
    SET @description3 = N'Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'NgayCapNhat';
    SET @description3 = N'Thời điểm xoá mềm (UTC), NULL = chưa xoá';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'NhatKyChuoiDangBai', 'COLUMN', N'NgayXoa';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_ChuoiDangBai_NgayCapNhat] ON [ChuoiDangBai] ([NgayCapNhat]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE UNIQUE INDEX [IX_ChuoiDangBai_NguoiDungId] ON [ChuoiDangBai] ([NguoiDungId]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_ChuoiDangBai_SoNgayHienTai] ON [ChuoiDangBai] ([SoNgayHienTai]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_DotTinhLaiChuoiDangBai_NgayCapNhat] ON [DotTinhLaiChuoiDangBai] ([NgayCapNhat]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_KhoiPhucChuoiDangBai_NgayCapNhat] ON [KhoiPhucChuoiDangBai] ([NgayCapNhat]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE UNIQUE INDEX [IX_KhoiPhucChuoiDangBai_NguoiDungId_MaYeuCau] ON [KhoiPhucChuoiDangBai] ([NguoiDungId], [MaYeuCau]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE UNIQUE INDEX [IX_KhoiPhucChuoiDangBai_NguoiDungId_NgayBoLo] ON [KhoiPhucChuoiDangBai] ([NguoiDungId], [NgayBoLo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_KhoiPhucChuoiDangBai_NguoiDungId_ThangTruLuot] ON [KhoiPhucChuoiDangBai] ([NguoiDungId], [ThangTruLuot]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_NhatKyChuoiDangBai_NgayCapNhat] ON [NhatKyChuoiDangBai] ([NgayCapNhat]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    CREATE INDEX [IX_NhatKyChuoiDangBai_NguoiDungId_NgayTao] ON [NhatKyChuoiDangBai] ([NguoiDungId], [NgayTao]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261212120501_ChuoiDangBai'
)
BEGIN
    INSERT INTO [__EFMigrationsHistory] ([MigrationId], [ProductVersion])
    VALUES (N'20261212120501_ChuoiDangBai', N'10.0.15');
END;

COMMIT;
GO

