using System.Net;

namespace WCalendar.Api.Tests;

public sealed class HealthEndpointTests
{
    // Port 1 is never a PostgreSQL server; the API must still start and report not-ready.
    private const string UnreachableDb = "Host=127.0.0.1;Port=1;Database=none;Username=none;Password=none;Timeout=2";

    [Fact]
    public async Task Live_returns_200_without_database()
    {
        await using var factory = new ApiFactory(UnreachableDb);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(new Uri("/api/v1/health/live", UriKind.Relative), TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    [Fact]
    public async Task Ready_returns_503_when_database_unreachable()
    {
        await using var factory = new ApiFactory(UnreachableDb);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(new Uri("/api/v1/health/ready", UriKind.Relative), TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.ServiceUnavailable, response.StatusCode);
    }

    /// <summary>
    /// Runs only when WCAL_TEST_DATABASE is set (CI provides a PostgreSQL service).
    /// Verifies migrations apply on startup and readiness turns healthy.
    /// </summary>
    [Fact]
    public async Task Ready_returns_200_after_migrations_with_real_database()
    {
        var connectionString = Environment.GetEnvironmentVariable("WCAL_TEST_DATABASE");
        Assert.SkipWhen(string.IsNullOrEmpty(connectionString), "WCAL_TEST_DATABASE is not set.");

        await using var factory = new ApiFactory(connectionString!, migrateOnStartup: true);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(new Uri("/api/v1/health/ready", UriKind.Relative), TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }
}
