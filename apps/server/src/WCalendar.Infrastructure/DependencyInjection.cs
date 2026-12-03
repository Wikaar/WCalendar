using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Infrastructure;

public static class DependencyInjection
{
    public const string ConnectionStringName = "Default";

    public static IServiceCollection AddWCalendarInfrastructure(
        this IServiceCollection services,
        IConfiguration configuration)
    {
        var connectionString = configuration.GetConnectionString(ConnectionStringName)
            ?? throw new InvalidOperationException(
                $"Connection string 'ConnectionStrings:{ConnectionStringName}' is not configured.");

        services.AddDbContext<WCalendarDbContext>(options =>
            options.UseNpgsql(connectionString, npgsql =>
                npgsql.MigrationsHistoryTable("__ef_migrations_history", "wcal")));

        services.AddHealthChecks()
            .AddCheck<PendingMigrationsHealthCheck>("database", tags: [HealthTags.Ready]);

        return services;
    }
}

public static class HealthTags
{
    public const string Ready = "ready";
}
