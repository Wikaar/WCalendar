using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Diagnostics.HealthChecks;

namespace WCalendar.Infrastructure.Persistence;

/// <summary>Reports unhealthy while the database is unreachable or migrations are pending.</summary>
public sealed class PendingMigrationsHealthCheck(WCalendarDbContext db) : IHealthCheck
{
    public async Task<HealthCheckResult> CheckHealthAsync(
        HealthCheckContext context,
        CancellationToken cancellationToken = default)
    {
        try
        {
            if (!await db.Database.CanConnectAsync(cancellationToken).ConfigureAwait(false))
            {
                return HealthCheckResult.Unhealthy("Database is not reachable.");
            }

            var pending = await db.Database.GetPendingMigrationsAsync(cancellationToken).ConfigureAwait(false);
            var count = pending.Count();
            return count == 0
                ? HealthCheckResult.Healthy()
                : HealthCheckResult.Unhealthy($"{count} database migration(s) pending.");
        }
#pragma warning disable CA1031 // A health check must report, not throw.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            return HealthCheckResult.Unhealthy("Database check failed.", ex);
        }
    }
}
