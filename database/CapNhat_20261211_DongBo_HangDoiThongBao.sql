BEGIN TRANSACTION;
IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [TyGia] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema AS sysname;
    SET @defaultSchema = SCHEMA_NAME();
    DECLARE @description AS sql_variant;
    SET @description = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description, 'SCHEMA', @defaultSchema, 'TABLE', N'TyGia', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [TienTe] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema1 AS sysname;
    SET @defaultSchema1 = SCHEMA_NAME();
    DECLARE @description1 AS sql_variant;
    SET @description1 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description1, 'SCHEMA', @defaultSchema1, 'TABLE', N'TienTe', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [ThanhToanCongNo] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema2 AS sysname;
    SET @defaultSchema2 = SCHEMA_NAME();
    DECLARE @description2 AS sql_variant;
    SET @description2 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description2, 'SCHEMA', @defaultSchema2, 'TABLE', N'ThanhToanCongNo', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [TangNhaThue] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema3 AS sysname;
    SET @defaultSchema3 = SCHEMA_NAME();
    DECLARE @description3 AS sql_variant;
    SET @description3 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description3, 'SCHEMA', @defaultSchema3, 'TABLE', N'TangNhaThue', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [TaiSanKhac] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema4 AS sysname;
    SET @defaultSchema4 = SCHEMA_NAME();
    DECLARE @description4 AS sql_variant;
    SET @description4 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description4, 'SCHEMA', @defaultSchema4, 'TABLE', N'TaiSanKhac', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [TaiKhoan] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema5 AS sysname;
    SET @defaultSchema5 = SCHEMA_NAME();
    DECLARE @description5 AS sql_variant;
    SET @description5 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description5, 'SCHEMA', @defaultSchema5, 'TABLE', N'TaiKhoan', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [PhieuThuTien] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema6 AS sysname;
    SET @defaultSchema6 = SCHEMA_NAME();
    DECLARE @description6 AS sql_variant;
    SET @description6 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description6, 'SCHEMA', @defaultSchema6, 'TABLE', N'PhieuThuTien', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [PhanBoThuChi] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema7 AS sysname;
    SET @defaultSchema7 = SCHEMA_NAME();
    DECLARE @description7 AS sql_variant;
    SET @description7 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description7, 'SCHEMA', @defaultSchema7, 'TABLE', N'PhanBoThuChi', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [PhamViThue] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema8 AS sysname;
    SET @defaultSchema8 = SCHEMA_NAME();
    DECLARE @description8 AS sql_variant;
    SET @description8 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description8, 'SCHEMA', @defaultSchema8, 'TABLE', N'PhamViThue', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [NhatKyChuKy] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema9 AS sysname;
    SET @defaultSchema9 = SCHEMA_NAME();
    DECLARE @description9 AS sql_variant;
    SET @description9 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description9, 'SCHEMA', @defaultSchema9, 'TABLE', N'NhatKyChuKy', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [NhacNho] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema10 AS sysname;
    SET @defaultSchema10 = SCHEMA_NAME();
    DECLARE @description10 AS sql_variant;
    SET @description10 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description10, 'SCHEMA', @defaultSchema10, 'TABLE', N'NhacNho', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [NhaChoThue] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema11 AS sysname;
    SET @defaultSchema11 = SCHEMA_NAME();
    DECLARE @description11 AS sql_variant;
    SET @description11 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description11, 'SCHEMA', @defaultSchema11, 'TABLE', N'NhaChoThue', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [NguoiThue] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema12 AS sysname;
    SET @defaultSchema12 = SCHEMA_NAME();
    DECLARE @description12 AS sql_variant;
    SET @description12 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description12, 'SCHEMA', @defaultSchema12, 'TABLE', N'NguoiThue', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [NguoiThamGiaLichTrinh] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema13 AS sysname;
    SET @defaultSchema13 = SCHEMA_NAME();
    DECLARE @description13 AS sql_variant;
    SET @description13 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description13, 'SCHEMA', @defaultSchema13, 'TABLE', N'NguoiThamGiaLichTrinh', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [MocTaiSanRong] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema14 AS sysname;
    SET @defaultSchema14 = SCHEMA_NAME();
    DECLARE @description14 AS sql_variant;
    SET @description14 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description14, 'SCHEMA', @defaultSchema14, 'TABLE', N'MocTaiSanRong', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [MauPhiDichVu] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema15 AS sysname;
    SET @defaultSchema15 = SCHEMA_NAME();
    DECLARE @description15 AS sql_variant;
    SET @description15 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description15, 'SCHEMA', @defaultSchema15, 'TABLE', N'MauPhiDichVu', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [LichTrinhChiTiet] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema16 AS sysname;
    SET @defaultSchema16 = SCHEMA_NAME();
    DECLARE @description16 AS sql_variant;
    SET @description16 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description16, 'SCHEMA', @defaultSchema16, 'TABLE', N'LichTrinhChiTiet', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [LichTrinh] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema17 AS sysname;
    SET @defaultSchema17 = SCHEMA_NAME();
    DECLARE @description17 AS sql_variant;
    SET @description17 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description17, 'SCHEMA', @defaultSchema17, 'TABLE', N'LichTrinh', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [LichSuHu] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema18 AS sysname;
    SET @defaultSchema18 = SCHEMA_NAME();
    DECLARE @description18 AS sql_variant;
    SET @description18 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description18, 'SCHEMA', @defaultSchema18, 'TABLE', N'LichSuHu', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [KyThuTien] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema19 AS sysname;
    SET @defaultSchema19 = SCHEMA_NAME();
    DECLARE @description19 AS sql_variant;
    SET @description19 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description19, 'SCHEMA', @defaultSchema19, 'TABLE', N'KyThuTien', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [KyKinh] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema20 AS sysname;
    SET @defaultSchema20 = SCHEMA_NAME();
    DECLARE @description20 AS sql_variant;
    SET @description20 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description20, 'SCHEMA', @defaultSchema20, 'TABLE', N'KyKinh', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [KeHoach] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema21 AS sysname;
    SET @defaultSchema21 = SCHEMA_NAME();
    DECLARE @description21 AS sql_variant;
    SET @description21 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description21, 'SCHEMA', @defaultSchema21, 'TABLE', N'KeHoach', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [HuTietKiem] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema22 AS sysname;
    SET @defaultSchema22 = SCHEMA_NAME();
    DECLARE @description22 AS sql_variant;
    SET @description22 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description22, 'SCHEMA', @defaultSchema22, 'TABLE', N'HuTietKiem', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [HoaDonDien] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema23 AS sysname;
    SET @defaultSchema23 = SCHEMA_NAME();
    DECLARE @description23 AS sql_variant;
    SET @description23 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description23, 'SCHEMA', @defaultSchema23, 'TABLE', N'HoaDonDien', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [HoaDonDichVu] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema24 AS sysname;
    SET @defaultSchema24 = SCHEMA_NAME();
    DECLARE @description24 AS sql_variant;
    SET @description24 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description24, 'SCHEMA', @defaultSchema24, 'TABLE', N'HoaDonDichVu', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [GiaoDichDinhKy] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema25 AS sysname;
    SET @defaultSchema25 = SCHEMA_NAME();
    DECLARE @description25 AS sql_variant;
    SET @description25 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description25, 'SCHEMA', @defaultSchema25, 'TABLE', N'GiaoDichDinhKy', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [GiaoDich] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema26 AS sysname;
    SET @defaultSchema26 = SCHEMA_NAME();
    DECLARE @description26 AS sql_variant;
    SET @description26 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description26, 'SCHEMA', @defaultSchema26, 'TABLE', N'GiaoDich', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [DinhMuc] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema27 AS sysname;
    SET @defaultSchema27 = SCHEMA_NAME();
    DECLARE @description27 AS sql_variant;
    SET @description27 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description27, 'SCHEMA', @defaultSchema27, 'TABLE', N'DinhMuc', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [DinhGiaTaiSan] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema28 AS sysname;
    SET @defaultSchema28 = SCHEMA_NAME();
    DECLARE @description28 AS sql_variant;
    SET @description28 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description28, 'SCHEMA', @defaultSchema28, 'TABLE', N'DinhGiaTaiSan', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [DemNgayYeu] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema29 AS sysname;
    SET @defaultSchema29 = SCHEMA_NAME();
    DECLARE @description29 AS sql_variant;
    SET @description29 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description29, 'SCHEMA', @defaultSchema29, 'TABLE', N'DemNgayYeu', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [DanhMuc] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema30 AS sysname;
    SET @defaultSchema30 = SCHEMA_NAME();
    DECLARE @description30 AS sql_variant;
    SET @description30 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description30, 'SCHEMA', @defaultSchema30, 'TABLE', N'DanhMuc', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [CongToNhaThue] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema31 AS sysname;
    SET @defaultSchema31 = SCHEMA_NAME();
    DECLARE @description31 AS sql_variant;
    SET @description31 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description31, 'SCHEMA', @defaultSchema31, 'TABLE', N'CongToNhaThue', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [CongTo] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema32 AS sysname;
    SET @defaultSchema32 = SCHEMA_NAME();
    DECLARE @description32 AS sql_variant;
    SET @description32 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description32, 'SCHEMA', @defaultSchema32, 'TABLE', N'CongTo', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [CongNo] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema33 AS sysname;
    SET @defaultSchema33 = SCHEMA_NAME();
    DECLARE @description33 AS sql_variant;
    SET @description33 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description33, 'SCHEMA', @defaultSchema33, 'TABLE', N'CongNo', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [ChiSoCongToThue] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema34 AS sysname;
    SET @defaultSchema34 = SCHEMA_NAME();
    DECLARE @description34 AS sql_variant;
    SET @description34 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description34, 'SCHEMA', @defaultSchema34, 'TABLE', N'ChiSoCongToThue', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [CauHinhChuKy] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema35 AS sysname;
    SET @defaultSchema35 = SCHEMA_NAME();
    DECLARE @description35 AS sql_variant;
    SET @description35 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description35, 'SCHEMA', @defaultSchema35, 'TABLE', N'CauHinhChuKy', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [CaiDat] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema36 AS sysname;
    SET @defaultSchema36 = SCHEMA_NAME();
    DECLARE @description36 AS sql_variant;
    SET @description36 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description36, 'SCHEMA', @defaultSchema36, 'TABLE', N'CaiDat', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [BangGiaDien] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema37 AS sysname;
    SET @defaultSchema37 = SCHEMA_NAME();
    DECLARE @description37 AS sql_variant;
    SET @description37 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description37, 'SCHEMA', @defaultSchema37, 'TABLE', N'BangGiaDien', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [BacGiaDien] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema38 AS sysname;
    SET @defaultSchema38 = SCHEMA_NAME();
    DECLARE @description38 AS sql_variant;
    SET @description38 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description38, 'SCHEMA', @defaultSchema38, 'TABLE', N'BacGiaDien', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [AnhLichTrinh] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema39 AS sysname;
    SET @defaultSchema39 = SCHEMA_NAME();
    DECLARE @description39 AS sql_variant;
    SET @description39 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description39, 'SCHEMA', @defaultSchema39, 'TABLE', N'AnhLichTrinh', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    ALTER TABLE [AnhDinhKem] ADD [PhienBanDongBo] rowversion NOT NULL;
    DECLARE @defaultSchema40 AS sysname;
    SET @defaultSchema40 = SCHEMA_NAME();
    DECLARE @description40 AS sql_variant;
    SET @description40 = N'Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit';
    EXEC sp_addextendedproperty 'MS_Description', @description40, 'SCHEMA', @defaultSchema40, 'TABLE', N'AnhDinhKem', 'COLUMN', N'PhienBanDongBo';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_TyGia_NguoiDungId_PhienBanDongBo] ON [TyGia] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_TienTe_NguoiDungId_PhienBanDongBo] ON [TienTe] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_ThanhToanCongNo_NguoiDungId_PhienBanDongBo] ON [ThanhToanCongNo] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_TangNhaThue_NguoiDungId_PhienBanDongBo] ON [TangNhaThue] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_TaiSanKhac_NguoiDungId_PhienBanDongBo] ON [TaiSanKhac] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_TaiKhoan_NguoiDungId_PhienBanDongBo] ON [TaiKhoan] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_PhieuThuTien_NguoiDungId_PhienBanDongBo] ON [PhieuThuTien] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_PhanBoThuChi_NguoiDungId_PhienBanDongBo] ON [PhanBoThuChi] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_PhamViThue_NguoiDungId_PhienBanDongBo] ON [PhamViThue] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_NhatKyChuKy_NguoiDungId_PhienBanDongBo] ON [NhatKyChuKy] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_NhacNho_NguoiDungId_PhienBanDongBo] ON [NhacNho] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_NhaChoThue_NguoiDungId_PhienBanDongBo] ON [NhaChoThue] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_NguoiThue_NguoiDungId_PhienBanDongBo] ON [NguoiThue] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_NguoiThamGiaLichTrinh_PhienBanDongBo] ON [NguoiThamGiaLichTrinh] ([PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_MocTaiSanRong_NguoiDungId_PhienBanDongBo] ON [MocTaiSanRong] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_MauPhiDichVu_NguoiDungId_PhienBanDongBo] ON [MauPhiDichVu] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_LichTrinhChiTiet_PhienBanDongBo] ON [LichTrinhChiTiet] ([PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_LichTrinh_NguoiDungId_PhienBanDongBo] ON [LichTrinh] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_LichSuHu_NguoiDungId_PhienBanDongBo] ON [LichSuHu] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_KyThuTien_NguoiDungId_PhienBanDongBo] ON [KyThuTien] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_KyKinh_NguoiDungId_PhienBanDongBo] ON [KyKinh] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_KeHoach_NguoiDungId_PhienBanDongBo] ON [KeHoach] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_HuTietKiem_NguoiDungId_PhienBanDongBo] ON [HuTietKiem] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_HoaDonDien_NguoiDungId_PhienBanDongBo] ON [HoaDonDien] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_HoaDonDichVu_NguoiDungId_PhienBanDongBo] ON [HoaDonDichVu] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_GiaoDichDinhKy_NguoiDungId_PhienBanDongBo] ON [GiaoDichDinhKy] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_GiaoDich_NguoiDungId_PhienBanDongBo] ON [GiaoDich] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_DinhMuc_NguoiDungId_PhienBanDongBo] ON [DinhMuc] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_DinhGiaTaiSan_NguoiDungId_PhienBanDongBo] ON [DinhGiaTaiSan] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_DemNgayYeu_NguoiDungId_PhienBanDongBo] ON [DemNgayYeu] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_DanhMuc_NguoiDungId_PhienBanDongBo] ON [DanhMuc] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_CongToNhaThue_NguoiDungId_PhienBanDongBo] ON [CongToNhaThue] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_CongTo_NguoiDungId_PhienBanDongBo] ON [CongTo] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_CongNo_NguoiDungId_PhienBanDongBo] ON [CongNo] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_ChiSoCongToThue_NguoiDungId_PhienBanDongBo] ON [ChiSoCongToThue] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_CauHinhChuKy_NguoiDungId_PhienBanDongBo] ON [CauHinhChuKy] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_CaiDat_NguoiDungId_PhienBanDongBo] ON [CaiDat] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_BangGiaDien_NguoiDungId_PhienBanDongBo] ON [BangGiaDien] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_BacGiaDien_NguoiDungId_PhienBanDongBo] ON [BacGiaDien] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_AnhLichTrinh_PhienBanDongBo] ON [AnhLichTrinh] ([PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    CREATE INDEX [IX_AnhDinhKem_NguoiDungId_PhienBanDongBo] ON [AnhDinhKem] ([NguoiDungId], [PhienBanDongBo]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211121845_SyncRowVersionCursor'
)
BEGIN
    INSERT INTO [__EFMigrationsHistory] ([MigrationId], [ProductVersion])
    VALUES (N'20261211121845_SyncRowVersionCursor', N'10.0.15');
END;

COMMIT;
GO

BEGIN TRANSACTION;
IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211124803_HangDoiThongBaoDay'
)
BEGIN
    CREATE TABLE [HangDoiThongBaoDay] (
        [Id] uniqueidentifier NOT NULL,
        [TinNhanId] uniqueidentifier NOT NULL,
        [NguoiNhanId] uniqueidentifier NOT NULL,
        [SoLanThu] int NOT NULL,
        [ThuLaiLuc] datetimeoffset NOT NULL,
        [MaNhanViec] uniqueidentifier NULL,
        [GiuViecDen] datetimeoffset NULL,
        [DaGuiLuc] datetimeoffset NULL,
        [BoCuocLuc] datetimeoffset NULL,
        [LoiGanNhat] nvarchar(500) NULL,
        [NgayTao] datetimeoffset NOT NULL,
        [NgayCapNhat] datetimeoffset NOT NULL,
        [NgayXoa] datetimeoffset NULL,
        CONSTRAINT [PK_HangDoiThongBaoDay] PRIMARY KEY ([Id])
    );
    DECLARE @defaultSchema41 AS sysname;
    SET @defaultSchema41 = SCHEMA_NAME();
    DECLARE @description41 AS sql_variant;
    SET @description41 = N'Hàng đợi thông báo đẩy tin nhắn (ghi cùng giao dịch với tin nhắn, worker gửi FCM/APNs)';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay';
    SET @description41 = N'Khoá chính (UUID v7 do app sinh)';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'Id';
    SET @description41 = N'Tin nhắn cần báo';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'TinNhanId';
    SET @description41 = N'Người nhận thông báo';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'NguoiNhanId';
    SET @description41 = N'Số lần đã nhận việc gửi';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'SoLanThu';
    SET @description41 = N'Thời điểm sớm nhất được gửi / thử lại (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'ThuLaiLuc';
    SET @description41 = N'Mã lượt worker đang giữ việc, NULL = chưa ai nhận';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'MaNhanViec';
    SET @description41 = N'Hạn giữ việc (UTC): quá hạn mà chưa xong thì worker khác được nhận lại';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'GiuViecDen';
    SET @description41 = N'Thời điểm hoàn tất (đã gửi hoặc bỏ qua theo cài đặt người nhận), NULL = chưa xong';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'DaGuiLuc';
    SET @description41 = N'Thời điểm bỏ cuộc sau quá số lần thử, NULL = chưa';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'BoCuocLuc';
    SET @description41 = N'Lỗi gần nhất hoặc lý do bỏ qua';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'LoiGanNhat';
    SET @description41 = N'Thời điểm tạo (UTC)';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'NgayTao';
    SET @description41 = N'Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'NgayCapNhat';
    SET @description41 = N'Thời điểm xoá mềm (UTC), NULL = chưa xoá';
    EXEC sp_addextendedproperty 'MS_Description', @description41, 'SCHEMA', @defaultSchema41, 'TABLE', N'HangDoiThongBaoDay', 'COLUMN', N'NgayXoa';
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211124803_HangDoiThongBaoDay'
)
BEGIN
    CREATE INDEX [IX_HangDoiThongBaoDay_NgayCapNhat] ON [HangDoiThongBaoDay] ([NgayCapNhat]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211124803_HangDoiThongBaoDay'
)
BEGIN
    EXEC(N'CREATE INDEX [IX_HangDoiThongBaoDay_ThuLaiLuc] ON [HangDoiThongBaoDay] ([ThuLaiLuc]) WHERE [DaGuiLuc] IS NULL AND [BoCuocLuc] IS NULL');
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211124803_HangDoiThongBaoDay'
)
BEGIN
    CREATE UNIQUE INDEX [IX_HangDoiThongBaoDay_TinNhanId_NguoiNhanId] ON [HangDoiThongBaoDay] ([TinNhanId], [NguoiNhanId]);
END;

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261211124803_HangDoiThongBaoDay'
)
BEGIN
    INSERT INTO [__EFMigrationsHistory] ([MigrationId], [ProductVersion])
    VALUES (N'20261211124803_HangDoiThongBaoDay', N'10.0.15');
END;

COMMIT;
GO

