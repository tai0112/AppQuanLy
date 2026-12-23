using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

/// <summary>
/// Nơi quen (Map V2b). Không khoá ngoại tới danh mục: danh mục mặc định chỉ là gợi ý, có thể đã xoá / chưa đồng bộ
/// (máy chủ bỏ tham chiếu không thuộc chủ sở hữu khi nhận). Hai chi nhánh cùng tên là hai dòng độc lập — không có index duy nhất theo tên.
/// </summary>
public class FavoritePlaceConfig : IEntityTypeConfiguration<FavoritePlace>
{
    public void Configure(EntityTypeBuilder<FavoritePlace> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.Property(x => x.Icon).HasMaxLength(50).HasDefaultValue("place");
        b.Property(x => x.RadiusM).HasDefaultValue(50);
        b.Property(x => x.AliasesJson).HasDefaultValue("[]");
        b.Property(x => x.TemplatesJson).HasDefaultValue("[]");
        b.Property(x => x.Revision).HasDefaultValue(0);
    }
}
