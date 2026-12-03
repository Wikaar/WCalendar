using System.Diagnostics;
using System.Security.Claims;
using Microsoft.AspNetCore.Diagnostics;

namespace WCalendar.Api.Common;

/// <summary>Error body (docs/API_CONTRACT.md → Error format). Messages are English; clients localize by <c>code</c>.</summary>
public sealed record ApiError(
    string Code,
    string Message,
    string? TraceId,
    object? Current = null,
    IReadOnlyDictionary<string, string[]>? Errors = null);

/// <summary>Thrown by handlers; turned into an <see cref="ApiError"/> response.</summary>
public sealed class ApiException(int status, string code, string message, object? current = null) : Exception(message)
{
    public int Status { get; } = status;
    public string Code { get; } = code;
    public object? Current { get; } = current;
    public IReadOnlyDictionary<string, string[]>? Errors { get; init; }

    public static ApiException NotFound() => new(StatusCodes.Status404NotFound, "NOT_FOUND", "The item does not exist or is not visible to you.");

    public static ApiException Forbidden(string message = "You do not have permission for this action.") =>
        new(StatusCodes.Status403Forbidden, "FORBIDDEN", message);

    public static ApiException Conflict(object current) =>
        new(StatusCodes.Status409Conflict, "VERSION_CONFLICT", "This item changed on another device.", current);

    public static ApiException Invalid(string field, string message) =>
        new(StatusCodes.Status422UnprocessableEntity, "VALIDATION_FAILED", message)
        {
            Errors = new Dictionary<string, string[]> { [field] = [message] },
        };

    public static ApiException Unauthorized(string code, string message) =>
        new(StatusCodes.Status401Unauthorized, code, message);
}

public static class ApiErrorHandling
{
    public static void UseApiErrors(this WebApplication app)
    {
        app.UseExceptionHandler(builder => builder.Run(async context =>
        {
            var exception = context.Features.Get<IExceptionHandlerFeature>()?.Error;
            var traceId = Activity.Current?.Id ?? context.TraceIdentifier;
            var (status, error) = exception switch
            {
                ApiException api => (api.Status, new ApiError(api.Code, api.Message, traceId, api.Current, api.Errors)),
                BadHttpRequestException bad => (StatusCodes.Status400BadRequest,
                    new ApiError("BAD_REQUEST", bad.Message, traceId)),
                _ => (StatusCodes.Status500InternalServerError,
                    new ApiError("INTERNAL_ERROR", "Something went wrong on the server.", traceId)),
            };
            context.Response.StatusCode = status;
            await context.Response.WriteAsJsonAsync(error, context.RequestAborted).ConfigureAwait(false);
        }));

        // Errors without a body (401 from the JWT handler, 404 for unknown routes, 429 from the limiter).
        app.UseStatusCodePages(async statusContext =>
        {
            var context = statusContext.HttpContext;
            var (code, message) = context.Response.StatusCode switch
            {
                StatusCodes.Status401Unauthorized => ("UNAUTHORIZED", "Sign in to continue."),
                StatusCodes.Status403Forbidden => ("FORBIDDEN", "You do not have permission for this action."),
                StatusCodes.Status404NotFound => ("NOT_FOUND", "Not found."),
                StatusCodes.Status405MethodNotAllowed => ("METHOD_NOT_ALLOWED", "Method not allowed."),
                StatusCodes.Status429TooManyRequests => ("RATE_LIMITED", "Too many requests. Try again later."),
                _ => ("HTTP_" + context.Response.StatusCode, "Request failed."),
            };
            await context.Response.WriteAsJsonAsync(
                new ApiError(code, message, Activity.Current?.Id ?? context.TraceIdentifier),
                context.RequestAborted).ConfigureAwait(false);
        });
    }
}

public static class ClaimsExtensions
{
    public const string SessionClaim = "sid";

    public static Guid UserId(this ClaimsPrincipal user)
    {
        ArgumentNullException.ThrowIfNull(user);
        var value = user.FindFirstValue(ClaimTypes.NameIdentifier) ?? user.FindFirstValue("sub");
        return Guid.TryParse(value, out var id)
            ? id
            : throw ApiException.Unauthorized("UNAUTHORIZED", "Sign in to continue.");
    }

    public static Guid? SessionId(this ClaimsPrincipal user)
    {
        ArgumentNullException.ThrowIfNull(user);
        return Guid.TryParse(user.FindFirstValue(SessionClaim), out var id) ? id : null;
    }
}
