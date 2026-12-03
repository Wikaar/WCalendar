using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace WCalendar.Infrastructure.Persistence;

/// <summary>Used only by `dotnet ef` tooling; never at runtime.</summary>
internal sealed class DesignTimeDbContextFactory : IDesignTimeDbContextFactory<WCalendarDbContext>
{
    public WCalendarDbContext CreateDbContext(string[] args)
    {
        var connectionString = Environment.GetEnvironmentVariable("WCAL_DESIGN_CONNECTION")
            ?? "Host=localhost;Database=wcalendar_design;Username=wcalendar;Password=design-time-only";
        var options = new DbContextOptionsBuilder<WCalendarDbContext>()
            .UseWCalendarNpgsql(connectionString)
            .Options;
        return new WCalendarDbContext(options);
    }
}
