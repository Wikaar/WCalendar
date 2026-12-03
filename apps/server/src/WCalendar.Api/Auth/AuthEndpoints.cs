using System.Security.Claims;
using WCalendar.Api.Common;

namespace WCalendar.Api.Auth;

public static class AuthEndpoints
{
    public const string RateLimitPolicy = "auth";

    public static void MapAuth(this RouteGroupBuilder api)
    {
        ArgumentNullException.ThrowIfNull(api);
        var auth = api.MapGroup("/auth").WithTags("Auth");

        // Unauthenticated, rate limited per client address.
        var open = auth.MapGroup("").RequireRateLimiting(RateLimitPolicy);
        open.MapPost("/register", async (RegisterRequest body, AuthService svc, CancellationToken ct) =>
            TypedResults.Created("/api/v1/auth/me", await svc.RegisterAsync(body, ct).ConfigureAwait(false)));
        open.MapPost("/login", async (LoginRequest body, AuthService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.LoginAsync(body, ct).ConfigureAwait(false)));
        open.MapPost("/refresh", async (RefreshRequest body, AuthService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.RefreshAsync(body, ct).ConfigureAwait(false)));
        open.MapPost("/logout", async (RefreshRequest body, AuthService svc, CancellationToken ct) =>
        {
            await svc.LogoutAsync(body, ct).ConfigureAwait(false);
            return TypedResults.NoContent();
        });
        open.MapPost("/verify-email", async (TokenRequest body, AuthService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.VerifyEmailAsync(body, ct).ConfigureAwait(false)));
        open.MapPost("/password/forgot", async (ForgotPasswordRequest body, AuthService svc, CancellationToken ct) =>
        {
            await svc.ForgotPasswordAsync(body, ct).ConfigureAwait(false);
            return TypedResults.Accepted((string?)null);
        });
        open.MapPost("/password/reset", async (ResetPasswordRequest body, AuthService svc, CancellationToken ct) =>
        {
            await svc.ResetPasswordAsync(body, ct).ConfigureAwait(false);
            return TypedResults.NoContent();
        });

        var signedIn = auth.MapGroup("").RequireAuthorization();
        signedIn.MapGet("/me", async (ClaimsPrincipal user, AuthService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.MeAsync(user.UserId(), ct).ConfigureAwait(false)));
        signedIn.MapPost("/verify-email/resend", async (ClaimsPrincipal user, AuthService svc, CancellationToken ct) =>
        {
            await svc.ResendVerificationAsync(user.UserId(), ct).ConfigureAwait(false);
            return TypedResults.Accepted((string?)null);
        }).RequireRateLimiting(RateLimitPolicy);
        signedIn.MapGet("/sessions", async (ClaimsPrincipal user, AuthService svc, CancellationToken ct) =>
            TypedResults.Ok(await svc.SessionsAsync(user.UserId(), user.SessionId(), ct).ConfigureAwait(false)));
        signedIn.MapDelete("/sessions/{sessionId:guid}", async (Guid sessionId, ClaimsPrincipal user, AuthService svc, CancellationToken ct) =>
        {
            await svc.RevokeSessionAsync(user.UserId(), sessionId, ct).ConfigureAwait(false);
            return TypedResults.NoContent();
        });
    }
}
