-- MAP-01 · Kiểm tra trước migration 20261224082041_ChiaSeViTriMotPhien (CHỈ ĐỌC, không sửa dữ liệu).
-- Chạy trên BẢN SAO của CSDL (khôi phục từ bản sao lưu), không chạy thử nghiệm trên CSDL thật.
-- Kết quả rỗng ở (1) = migration không phải dọn gì. (2) cho biết migration sẽ làm gì với từng dòng.

-- (1) Các chủ có hơn một phiên chưa dừng, chưa xoá
SELECT [NguoiDungId], COUNT(*) AS SoPhienChuaDung,
       SUM(CASE WHEN [HetHanLuc] <= SYSDATETIMEOFFSET() THEN 1 ELSE 0 END) AS SoPhienQuaHan,
       MIN([NgayTao]) AS TaoSomNhat, MAX([NgayTao]) AS TaoMuonNhat
FROM [ChiaSeViTri]
WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL
GROUP BY [NguoiDungId]
HAVING COUNT(*) > 1
ORDER BY SoPhienChuaDung DESC;

-- (2) Dự kiến xử lý từng phiên trong các nhóm trùng (cùng quy tắc với migration):
--     quá hạn → dừng "hết hạn" (LyDoDung = 2); còn lại giữ phiên NgayTao mới nhất (bằng nhau thì Id lớn hơn), các phiên khác → "thay phiên mới" (3).
WITH trung AS (
    SELECT [NguoiDungId] FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL
    GROUP BY [NguoiDungId] HAVING COUNT(*) > 1),
mo AS (
    SELECT s.[Id], s.[NguoiDungId], s.[NgayTao], s.[HetHanLuc],
           CASE WHEN s.[HetHanLuc] <= SYSDATETIMEOFFSET() THEN 1 ELSE 0 END AS QuaHan
    FROM [ChiaSeViTri] s JOIN trung t ON t.[NguoiDungId] = s.[NguoiDungId]
    WHERE s.[DungLuc] IS NULL AND s.[NgayXoa] IS NULL),
xep AS (
    SELECT mo.*, ROW_NUMBER() OVER (PARTITION BY [NguoiDungId], QuaHan ORDER BY [NgayTao] DESC, [Id] DESC) AS ThuTu FROM mo)
SELECT [NguoiDungId], [Id], [NgayTao], [HetHanLuc],
       CASE WHEN QuaHan = 1 THEN N'Dừng: hết hạn (2)' WHEN ThuTu = 1 THEN N'GIỮ' ELSE N'Dừng: thay phiên mới (3)' END AS DuKien
FROM xep
ORDER BY [NguoiDungId], QuaHan, ThuTu;

-- (3) Sau migration: phải rỗng; và index phải tồn tại
SELECT [NguoiDungId], COUNT(*) AS SoPhienChuaDung FROM [ChiaSeViTri]
WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL GROUP BY [NguoiDungId] HAVING COUNT(*) > 1;
SELECT name, is_unique, filter_definition FROM sys.indexes
WHERE object_id = OBJECT_ID(N'ChiaSeViTri') AND name = N'UX_ChiaSeViTri_NguoiDungId_DangChay';
