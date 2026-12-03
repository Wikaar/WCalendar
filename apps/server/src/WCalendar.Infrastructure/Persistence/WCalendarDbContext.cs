using Microsoft.EntityFrameworkCore;

namespace WCalendar.Infrastructure.Persistence;

/// <summary>
/// Primary EF Core context. Phase 0 defines no domain entities yet; tables are
/// added in Phase 3 according to docs/DATA_MODEL.md.
/// </summary>
public sealed class WCalendarDbContext(DbContextOptions<WCalendarDbContext> options) : DbContext(options)
{
    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        ArgumentNullException.ThrowIfNull(modelBuilder);
        modelBuilder.HasDefaultSchema("wcal");
        base.OnModelCreating(modelBuilder);
    }
}
