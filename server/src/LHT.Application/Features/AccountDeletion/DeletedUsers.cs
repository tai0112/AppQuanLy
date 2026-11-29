using System.Collections.Concurrent;

namespace LHT.Application.Features.AccountDeletion;

/// <summary>
/// Người dùng vừa bị xoá trong lần chạy này của máy chủ: token truy cập còn hạn (tối đa vài chục phút) của họ bị từ chối ngay,
/// không phải truy vấn CSDL ở mỗi request. Sau khi khởi động lại, token cũ tự hết hạn; làm mới phiên thì bị chặn vì phiên đã thu hồi.
/// </summary>
public static class DeletedUsers
{
    private static readonly ConcurrentDictionary<Guid, byte> Ids = new();

    public static void Add(Guid id) => Ids[id] = 0;

    public static bool Contains(Guid id) => Ids.ContainsKey(id);
}
