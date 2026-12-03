using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using WCalendar.Infrastructure.Email;
using WCalendar.Infrastructure.Persistence;
using WCalendar.Infrastructure.Security;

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

        services.AddDbContext<WCalendarDbContext>(options => options.UseWCalendarNpgsql(connectionString));

        services.AddSingleton<PasswordHasher>();
        services.Configure<SmtpOptions>(configuration.GetSection(SmtpOptions.Section));
        if (string.IsNullOrWhiteSpace(configuration[$"{SmtpOptions.Section}:Host"]))
        {
            services.AddSingleton<IEmailSender, LoggingEmailSender>();
        }
        else
        {
            services.AddSingleton<IEmailSender, SmtpEmailSender>();
        }

        services.AddHealthChecks()
            .AddCheck<PendingMigrationsHealthCheck>("database", tags: [HealthTags.Ready]);

        return services;
    }
}

public static class DbContextOptionsExtensions
{
    /// <summary>PostgreSQL with the migrations history table in schema <c>wcal</c>.</summary>
    public static DbContextOptionsBuilder UseWCalendarNpgsql(this DbContextOptionsBuilder options, string connectionString) =>
        options
            .UseNpgsql(connectionString, npgsql => npgsql.MigrationsHistoryTable("__ef_migrations_history", "wcal"));

    /// <inheritdoc cref="UseWCalendarNpgsql(DbContextOptionsBuilder, string)"/>
    public static DbContextOptionsBuilder<T> UseWCalendarNpgsql<T>(this DbContextOptionsBuilder<T> options, string connectionString)
        where T : DbContext
    {
        ((DbContextOptionsBuilder)options).UseWCalendarNpgsql(connectionString);
        return options;
    }
}

public static class HealthTags
{
    public const string Ready = "ready";
}
