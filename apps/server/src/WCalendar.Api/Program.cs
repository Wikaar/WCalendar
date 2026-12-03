using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using Microsoft.EntityFrameworkCore;
using WCalendar.Api;
using WCalendar.Infrastructure;
using WCalendar.Infrastructure.Persistence;

// Container health probe: `dotnet WCalendar.Api.dll --healthcheck [url]`.
// The runtime image has no curl, so the API binary checks itself.
if (args.Length > 0 && args[0] == "--healthcheck")
{
    var url = args.Length > 1 ? args[1] : "http://127.0.0.1:8080/api/v1/health/ready";
    return await HealthProbe.RunAsync(new Uri(url)).ConfigureAwait(false);
}

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddWCalendarInfrastructure(builder.Configuration);
builder.Services.AddProblemDetails();

var app = builder.Build();

if (app.Configuration.GetValue("Database:MigrateOnStartup", defaultValue: true))
{
    await using var scope = app.Services.CreateAsyncScope();
    var db = scope.ServiceProvider.GetRequiredService<WCalendarDbContext>();
    await db.Database.MigrateAsync().ConfigureAwait(false);
}

var api = app.MapGroup("/api/v1");

// Liveness: the process is up. No dependencies are checked.
api.MapHealthChecks("/health/live", new HealthCheckOptions { Predicate = _ => false });

// Readiness: database reachable and all migrations applied.
api.MapHealthChecks("/health/ready", new HealthCheckOptions
{
    Predicate = check => check.Tags.Contains(HealthTags.Ready),
});

await app.RunAsync().ConfigureAwait(false);
return 0;

/// <summary>Entry point marker for WebApplicationFactory in tests.</summary>
public partial class Program;
