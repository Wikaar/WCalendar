using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Http.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Npgsql;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Common;

/// <summary>Outcome of a mutation handler: HTTP status, body and the entity it touched.</summary>
public sealed record MutationResult(int Status, object? Body, Guid? EntityId)
{
    public static MutationResult Ok(object body, Guid id) => new(StatusCodes.Status200OK, body, id);
    public static MutationResult Created(object body, Guid id) => new(StatusCodes.Status201Created, body, id);
    public static MutationResult NoContent(Guid id) => new(StatusCodes.Status204NoContent, null, id);
}

/// <summary>
/// <c>Idempotency-Key</c> handling (docs/API_CONTRACT.md → Common rules): the first request
/// with a key runs and its result is stored in the same transaction as the change; a repeat
/// returns the stored result without applying anything again. Errors are not stored, so a
/// retry after a conflict or validation error is evaluated afresh.
/// </summary>
public sealed class Idempotency(WCalendarDbContext db, IOptions<JsonOptions> json, TimeProvider time)
{
    public const string Header = "Idempotency-Key";

    public async Task<IResult> RunAsync(
        HttpContext http,
        Guid userId,
        string entityType,
        string operation,
        Func<Task<MutationResult>> action)
    {
        ArgumentNullException.ThrowIfNull(http);
        var key = ReadKey(http);
        var (status, body) = await ExecuteAsync(userId, key, entityType, operation, action, http.RequestAborted).ConfigureAwait(false);
        return ToResult(status, body);
    }

    /// <summary>
    /// Runs <paramref name="action"/> once per (<paramref name="userId"/>, <paramref name="key"/>)
    /// and returns its status and JSON body, or the stored ones on a repeat (<c>Replayed</c>).
    /// Exceptions roll the transaction back and are rethrown; the caller clears the change tracker
    /// if it goes on using the context.
    /// </summary>
    public async Task<(int Status, string? Body)> ExecuteAsync(
        Guid userId,
        Guid key,
        string entityType,
        string operation,
        Func<Task<MutationResult>> action,
        CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(action);
        var (status, body, _) = await ExecuteWithReplayAsync(userId, key, entityType, operation, action, ct).ConfigureAwait(false);
        return (status, body);
    }

    public async Task<(int Status, string? Body, bool Replayed)> ExecuteWithReplayAsync(
        Guid userId,
        Guid key,
        string entityType,
        string operation,
        Func<Task<MutationResult>> action,
        CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(action);
        var stored = await FindAsync(userId, key, ct).ConfigureAwait(false);
        if (stored != null)
        {
            return Replay(stored, entityType, operation);
        }

        await using var transaction = await db.Database.BeginTransactionAsync(ct).ConfigureAwait(false);
        var result = await action().ConfigureAwait(false);
        var body = result.Body == null ? null : JsonSerializer.Serialize(result.Body, json.Value.SerializerOptions);
        db.SyncMutations.Add(new SyncMutation
        {
            Id = Guid.CreateVersion7(),
            UserId = userId,
            ClientMutationId = key,
            EntityType = entityType,
            EntityId = result.EntityId,
            Operation = operation,
            ResultStatus = result.Status,
            ResultJson = body,
            CreatedAt = time.GetUtcNow().UtcDateTime,
        });
        try
        {
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
            await transaction.CommitAsync(ct).ConfigureAwait(false);
        }
        catch (DbUpdateException e) when (e.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation } pg
            && pg.ConstraintName?.Contains("sync_mutations", StringComparison.Ordinal) == true)
        {
            // The same key raced in from another request; that one won.
            await transaction.RollbackAsync(ct).ConfigureAwait(false);
            db.ChangeTracker.Clear();
            stored = await FindAsync(userId, key, ct).ConfigureAwait(false);
            if (stored != null)
            {
                return Replay(stored, entityType, operation);
            }

            throw;
        }

        return (result.Status, body, false);
    }

    private Task<SyncMutation?> FindAsync(Guid userId, Guid key, CancellationToken ct) =>
        db.SyncMutations.AsNoTracking().FirstOrDefaultAsync(m => m.UserId == userId && m.ClientMutationId == key, ct);

    private static (int, string?, bool) Replay(SyncMutation stored, string entityType, string operation)
    {
        if (stored.EntityType != entityType || stored.Operation != operation)
        {
            throw new ApiException(StatusCodes.Status422UnprocessableEntity, "IDEMPOTENCY_KEY_REUSED",
                "This Idempotency-Key was already used for a different request.");
        }

        return (stored.ResultStatus, stored.ResultJson, true);
    }

    private static IResult ToResult(int status, string? body) =>
        body == null
            ? Results.StatusCode(status)
            : Results.Content(body, "application/json", statusCode: status);

    private static Guid ReadKey(HttpContext http)
    {
        var value = http.Request.Headers[Header].ToString();
        return Guid.TryParse(value, out var key)
            ? key
            : throw new ApiException(StatusCodes.Status422UnprocessableEntity, "IDEMPOTENCY_KEY_REQUIRED",
                "Send a UUID in the Idempotency-Key header.");
    }
}

/// <summary><c>If-Match: "&lt;version&gt;"</c> handling.</summary>
public static class Versions
{
    public static long Required(HttpContext http)
    {
        ArgumentNullException.ThrowIfNull(http);
        var raw = http.Request.Headers.IfMatch.ToString().Trim();
        if (raw.Length == 0)
        {
            throw new ApiException(StatusCodes.Status428PreconditionRequired, "PRECONDITION_REQUIRED",
                "Send the version you edited in the If-Match header.");
        }

        if (raw.StartsWith("W/", StringComparison.Ordinal))
        {
            raw = raw[2..];
        }

        return long.TryParse(raw.Trim('"'), NumberStyles.None, CultureInfo.InvariantCulture, out var version)
            ? version
            : throw ApiException.Invalid("If-Match", "If-Match must be a version number.");
    }

    /// <summary>Throws 409 with <paramref name="current"/> when the client edited an older version.</summary>
    public static void Check(SyncedEntity entity, long expected, Func<object> current)
    {
        ArgumentNullException.ThrowIfNull(entity);
        ArgumentNullException.ThrowIfNull(current);
        if (entity.Version != expected)
        {
            throw ApiException.Conflict(current());
        }
    }

    public static void Touch(SyncedEntity entity, DateTime now)
    {
        ArgumentNullException.ThrowIfNull(entity);
        entity.Version++;
        entity.UpdatedAt = now;
    }

    public static void Tombstone(SyncedEntity entity, DateTime now)
    {
        ArgumentNullException.ThrowIfNull(entity);
        if (entity.DeletedAt != null)
        {
            return;
        }

        entity.DeletedAt = now;
        Touch(entity, now);
    }
}

/// <summary>Reads a JSON object body field by field, so PATCH can tell "absent" from "null".</summary>
public sealed class Patch(JsonElement body)
{
    public JsonElement Body { get; } = body.ValueKind == JsonValueKind.Object
        ? body
        : throw ApiException.Invalid("body", "Send a JSON object.");

    public bool Has(string name) => Body.TryGetProperty(name, out _);

    public string? GetString(string name)
    {
        if (!Body.TryGetProperty(name, out var v) || v.ValueKind == JsonValueKind.Null)
        {
            return null;
        }

        return v.ValueKind == JsonValueKind.String ? v.GetString() : throw TypeError(name, "a string");
    }

    /// <summary>Trimmed text; empty becomes null.</summary>
    public string? Text(string name, int max)
    {
        var value = GetString(name)?.Trim();
        if (string.IsNullOrEmpty(value))
        {
            return null;
        }

        return value.Length <= max ? value : throw ApiException.Invalid(name, $"At most {max} characters.");
    }

    public string RequiredText(string name, int max) =>
        Text(name, max) ?? throw ApiException.Invalid(name, "Required.");

    public bool? Bool(string name)
    {
        if (!Body.TryGetProperty(name, out var v) || v.ValueKind == JsonValueKind.Null)
        {
            return null;
        }

        return v.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            _ => throw TypeError(name, "true or false"),
        };
    }

    public int? GetInt(string name)
    {
        if (!Body.TryGetProperty(name, out var v) || v.ValueKind == JsonValueKind.Null)
        {
            return null;
        }

        return v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var i) ? i : throw TypeError(name, "an integer");
    }

    public Guid? GetGuid(string name)
    {
        var s = GetString(name);
        if (s == null)
        {
            return null;
        }

        return System.Guid.TryParse(s, out var g) ? g : throw TypeError(name, "a UUID");
    }

    /// <summary>ISO 8601 instant with an explicit offset ("…Z" or "+02:00"), returned as UTC.</summary>
    public DateTime? Instant(string name)
    {
        var s = GetString(name);
        if (s == null)
        {
            return null;
        }

        return DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dto)
            && (s.EndsWith('Z') || s.EndsWith('z') || Regex.IsMatch(s, @"[+-]\d{2}:\d{2}$"))
            ? dto.UtcDateTime
            : throw TypeError(name, "an ISO 8601 instant with offset");
    }

    public DateOnly? Date(string name)
    {
        var s = GetString(name);
        if (s == null)
        {
            return null;
        }

        return DateOnly.TryParseExact(s, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d)
            ? d
            : throw TypeError(name, "a date (YYYY-MM-DD)");
    }

    public string? Color(string name)
    {
        var s = GetString(name);
        if (s == null)
        {
            return null;
        }

        return Validation.IsColor(s) ? s.ToUpperInvariant() : throw ApiException.Invalid(name, "Use a color like #2878F0.");
    }

    public string? OneOf(string name, string[] allowed)
    {
        var s = GetString(name);
        if (s == null)
        {
            return null;
        }

        return allowed.Contains(s, StringComparer.Ordinal)
            ? s
            : throw ApiException.Invalid(name, "One of: " + string.Join(", ", allowed));
    }

    public JsonElement? Array(string name)
    {
        if (!Body.TryGetProperty(name, out var v) || v.ValueKind == JsonValueKind.Null)
        {
            return null;
        }

        return v.ValueKind == JsonValueKind.Array ? v : throw TypeError(name, "an array");
    }

    private static ApiException TypeError(string name, string expected) =>
        ApiException.Invalid(name, $"Must be {expected}.");
}

public static partial class Validation
{
    public static bool IsColor(string value) => ColorPattern().IsMatch(value);

    [GeneratedRegex("^#[0-9A-Fa-f]{6}$")]
    private static partial Regex ColorPattern();
}
