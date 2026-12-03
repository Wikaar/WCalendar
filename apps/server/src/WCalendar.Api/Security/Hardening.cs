using System.Security.Claims;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.RateLimiting;

namespace WCalendar.Api.Security;

/// <summary>Rate-limit policies beyond sign-in (docs/DECISIONS.md D16).</summary>
public static class RateLimits
{
    /// <summary>Every signed-in request, per user.</summary>
    public const string Api = "api";

    /// <summary>Invitation emails, per user.</summary>
    public const string Invitations = "invitations";

    public static void AddPolicies(RateLimiterOptions options, IConfiguration configuration)
    {
        ArgumentNullException.ThrowIfNull(options);
        var apiPerMinute = configuration.GetValue("RateLimiting:ApiPerMinute", 600);
        var invitesPerHour = configuration.GetValue("RateLimiting:InvitationsPerHour", 30);
        options.AddPolicy(Api, context => RateLimitPartition.GetFixedWindowLimiter(
            Key(context),
            _ => new FixedWindowRateLimiterOptions { PermitLimit = apiPerMinute, Window = TimeSpan.FromMinutes(1), QueueLimit = 0 }));
        options.AddPolicy(Invitations, context => RateLimitPartition.GetFixedWindowLimiter(
            Key(context),
            _ => new FixedWindowRateLimiterOptions { PermitLimit = invitesPerHour, Window = TimeSpan.FromHours(1), QueueLimit = 0 }));
        options.OnRejected = (context, _) =>
        {
            context.HttpContext.Response.Headers.RetryAfter = "60";
            return ValueTask.CompletedTask;
        };
    }

    private static string Key(HttpContext context) =>
        context.User.FindFirstValue("sub") is { } sub
            ? "user:" + sub
            : "ip:" + (context.Connection.RemoteIpAddress?.ToString() ?? "unknown");
}

/// <summary>Headers that keep browsers from sniffing, framing or caching API responses.</summary>
public static class SecurityHeaders
{
    public static IApplicationBuilder UseSecurityHeaders(this IApplicationBuilder app) =>
        app.Use((context, next) =>
        {
            context.Response.OnStarting(() =>
            {
                var headers = context.Response.Headers;
                headers.XContentTypeOptions = "nosniff";
                headers.XFrameOptions = "DENY";
                headers["Referrer-Policy"] = "no-referrer";
                if (!headers.ContainsKey("Cache-Control"))
                {
                    headers.CacheControl = "no-store";
                }
                return Task.CompletedTask;
            });
            return next(context);
        });
}
