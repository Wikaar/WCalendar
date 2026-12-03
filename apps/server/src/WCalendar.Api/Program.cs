using System.Text.Json.Serialization;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using WCalendar.Api;
using WCalendar.Api.Auth;
using WCalendar.Api.Calendars;
using WCalendar.Api.Common;
using WCalendar.Api.Events;
using WCalendar.Api.Importing;
using WCalendar.Api.Security;
using WCalendar.Api.Sync;
using WCalendar.Api.Tasks;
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
var services = builder.Services;
var configuration = builder.Configuration;

services.AddWCalendarInfrastructure(configuration);
services.AddSingleton(TimeProvider.System);
services.Configure<AppOptions>(configuration);
services.AddOptions<JwtOptions>()
    .Bind(configuration.GetSection(JwtOptions.Section))
    .Validate(o => System.Text.Encoding.UTF8.GetByteCount(o.SigningKey) >= 32,
        "Jwt:SigningKey must be at least 32 bytes (set JWT_SIGNING_KEY).")
    .ValidateOnStart();
services.AddSingleton<AccessTokenIssuer>();
services.AddScoped<AuthService>();
services.AddScoped<Access>();
services.AddScoped<Idempotency>();
services.AddScoped<CalendarService>();
services.AddScoped<CategoryService>();
services.AddScoped<SharingService>();
services.Configure<GoogleOptions>(configuration.GetSection(GoogleOptions.Section));
services.AddHttpClient<IGoogleCalendarApi, GoogleCalendarApi>(c => c.Timeout = TimeSpan.FromSeconds(30));
services.AddScoped<GoogleImportService>();
services.AddScoped<EventService>();
services.AddScoped<TaskService>();
services.AddScoped<SyncFeedService>();
services.AddScoped<SyncMutationService>();
services.Configure<SyncOptions>(configuration.GetSection(SyncOptions.Section));
services.AddSingleton<RealtimeHub>();
if (configuration.GetValue("Sync:BackgroundServices", defaultValue: true))
{
    services.AddHostedService<RealtimeBroadcaster>();
    services.AddHostedService<SyncRetentionService>();
}

services.ConfigureHttpJsonOptions(o =>
{
    o.SerializerOptions.DefaultIgnoreCondition = JsonIgnoreCondition.Never;
    o.SerializerOptions.Converters.Add(new JsonStringEnumConverter());
});

services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer();
services.AddOptions<JwtBearerOptions>(JwtBearerDefaults.AuthenticationScheme)
    .Configure<IOptions<JwtOptions>>((bearer, jwt) =>
    {
        bearer.MapInboundClaims = false;
        bearer.TokenValidationParameters = jwt.Value.ValidationParameters();
        bearer.Events = new JwtBearerEvents
        {
            // WebSocket clients in browsers cannot send headers: the token comes in the query.
            OnMessageReceived = context =>
            {
                if (context.HttpContext.Request.Path.StartsWithSegments(RealtimeEndpoints.Path, StringComparison.Ordinal)
                    && context.Request.Query.TryGetValue("access_token", out var token))
                {
                    context.Token = token;
                }

                return Task.CompletedTask;
            },
        };
    });
services.AddAuthorization();

// Sign-in endpoints are limited per client address (brute force, email flooding).
// Behind the Caddy profile the address comes from X-Forwarded-For (ForwardedHeaders:Enabled).
var authPerMinute = configuration.GetValue("RateLimiting:AuthPerMinute", 10);
services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    o.AddPolicy(AuthEndpoints.RateLimitPolicy, context => RateLimitPartition.GetFixedWindowLimiter(
        context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
        _ => new FixedWindowRateLimiterOptions
        {
            PermitLimit = authPerMinute,
            Window = TimeSpan.FromMinutes(1),
            QueueLimit = 0,
        }));
    RateLimits.AddPolicies(o, configuration);
});

var app = builder.Build();

if (app.Configuration.GetValue("ForwardedHeaders:Enabled", defaultValue: false))
{
    // Only enable when the API is reachable exclusively through the reverse proxy.
    var forwarded = new ForwardedHeadersOptions { ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto };
    forwarded.KnownIPNetworks.Clear();
    forwarded.KnownProxies.Clear();
    app.UseForwardedHeaders(forwarded);
}

app.UseSecurityHeaders();
app.UseApiErrors();
app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = TimeSpan.FromSeconds(30) });
app.UseAuthentication();
app.UseAuthorization();
app.UseRateLimiter();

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

api.MapAuth();
var signedIn = api.MapGroup("").RequireAuthorization().RequireRateLimiting(RateLimits.Api);
signedIn.MapCalendars();
signedIn.MapCategories();
signedIn.MapSharing();
signedIn.MapEvents();
signedIn.MapTasks();
signedIn.MapSync();
api.MapImports(signedIn);
api.MapRealtime();

await app.RunAsync().ConfigureAwait(false);
return 0;

/// <summary>Entry point marker for WebApplicationFactory in tests.</summary>
public partial class Program;
