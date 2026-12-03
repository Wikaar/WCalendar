using System.Net.Mail;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Email;
using WCalendar.Infrastructure.Persistence;
using WCalendar.Infrastructure.Security;

namespace WCalendar.Api.Auth;

public sealed record RegisterRequest(string? Email, string? Password, string? DisplayName, string? DeviceName, string? Timezone);
public sealed record LoginRequest(string? Email, string? Password, string? DeviceName);
public sealed record RefreshRequest(string? RefreshToken);
public sealed record TokenRequest(string? Token);
public sealed record ForgotPasswordRequest(string? Email);
public sealed record ResetPasswordRequest(string? Token, string? NewPassword);

public sealed record UserDto(Guid Id, string Email, string DisplayName, bool EmailVerified, string Timezone, string Locale)
{
    public static UserDto From(User u) => new(u.Id, u.Email, u.DisplayName, u.EmailVerifiedAt != null, u.Timezone, u.Locale);
}

public sealed record AuthResponse(
    UserDto User,
    string AccessToken,
    DateTime AccessTokenExpiresAt,
    string RefreshToken,
    DateTime RefreshTokenExpiresAt);

public sealed record SessionDto(Guid Id, string? DeviceName, DateTime SignedInAt, DateTime LastUsedAt, DateTime ExpiresAt, bool Current);

public sealed class AppOptions
{
    /// <summary>Base URL of the web client; email links point there.</summary>
    public string PublicBaseUrl { get; set; } = "http://localhost:8080";
}

/// <summary>Registration, sign-in, refresh rotation, email verification and password reset.</summary>
public sealed class AuthService(
    WCalendarDbContext db,
    PasswordHasher hasher,
    AccessTokenIssuer issuer,
    IEmailSender email,
    IOptions<JwtOptions> jwt,
    IOptions<AppOptions> app,
    TimeProvider time)
{
    public const int MinPasswordLength = 8;
    public const int MaxPasswordLength = 128;
    private static readonly TimeSpan VerifyTokenLifetime = TimeSpan.FromDays(3);
    private static readonly TimeSpan ResetTokenLifetime = TimeSpan.FromHours(1);

    private DateTime Now => time.GetUtcNow().UtcDateTime;

    public async Task<AuthResponse> RegisterAsync(RegisterRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var emailAddress = NormalizeEmail(request.Email);
        var password = ValidatePassword(request.Password, "password");
        var displayName = (request.DisplayName ?? "").Trim();
        if (displayName.Length is 0 or > 100)
        {
            throw ApiException.Invalid("displayName", "Display name must be 1–100 characters.");
        }

        var timezone = string.IsNullOrWhiteSpace(request.Timezone) ? "UTC" : request.Timezone.Trim();
        if (!TimeZones.IsValid(timezone))
        {
            throw ApiException.Invalid("timezone", "Unknown IANA time zone.");
        }

        if (await db.Users.AnyAsync(u => u.Email == emailAddress, ct).ConfigureAwait(false))
        {
            throw new ApiException(StatusCodes.Status409Conflict, "EMAIL_TAKEN", "An account with this email already exists.");
        }

        var now = Now;
        var user = new User
        {
            Id = Guid.CreateVersion7(),
            Email = emailAddress,
            PasswordHash = hasher.Hash(password),
            DisplayName = displayName,
            Timezone = timezone,
            Locale = "ru",
            CreatedAt = now,
            UpdatedAt = now,
        };
        db.Users.Add(user);
        DefaultData.AddFor(db, user, now);
        var verifyToken = AddUserToken(user.Id, TokenPurposes.VerifyEmail, VerifyTokenLifetime);
        var response = StartSession(user, request.DeviceName, signedInAt: now);
        try
        {
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
        }
        catch (DbUpdateException e) when (e.InnerException is Npgsql.PostgresException { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation })
        {
            // Registered concurrently with the same address.
            throw new ApiException(StatusCodes.Status409Conflict, "EMAIL_TAKEN", "An account with this email already exists.");
        }

        await SendVerificationAsync(user, verifyToken, ct).ConfigureAwait(false);
        return response;
    }

    public async Task<AuthResponse> LoginAsync(LoginRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var emailAddress = (request.Email ?? "").Trim().ToLowerInvariant();
        var password = request.Password ?? "";
        var user = await db.Users.FirstOrDefaultAsync(u => u.Email == emailAddress, ct).ConfigureAwait(false);
        if (user == null)
        {
            hasher.VerifyDummy(password);
            throw InvalidCredentials();
        }

        if (!hasher.Verify(password, user.PasswordHash))
        {
            throw InvalidCredentials();
        }

        var response = StartSession(user, request.DeviceName, signedInAt: Now);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return response;
    }

    /// <summary>
    /// Rotates the refresh token. Presenting a token that was already rotated means it leaked
    /// (or the client lost the newer one): the whole chain is revoked and the device must sign in again.
    /// </summary>
    public async Task<AuthResponse> RefreshAsync(RefreshRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var session = await FindSessionAsync(request.RefreshToken, ct).ConfigureAwait(false)
            ?? throw InvalidRefreshToken();
        var now = Now;
        if (session.RevokedAt != null)
        {
            if (session.ReplacedBySessionId != null)
            {
                await RevokeChainAsync(session, now, ct).ConfigureAwait(false);
                await db.SaveChangesAsync(ct).ConfigureAwait(false);
                throw ApiException.Unauthorized("REFRESH_TOKEN_REUSED", "This sign-in was ended for security reasons. Sign in again.");
            }

            throw InvalidRefreshToken();
        }

        if (session.ExpiresAt <= now)
        {
            throw InvalidRefreshToken();
        }

        var user = await db.Users.FirstAsync(u => u.Id == session.UserId, ct).ConfigureAwait(false);
        var response = StartSession(user, session.DeviceName, session.SignedInAt, out var next);
        session.RevokedAt = now;
        session.ReplacedBySessionId = next.Id;
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return response;
    }

    public async Task LogoutAsync(RefreshRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var session = await FindSessionAsync(request.RefreshToken, ct).ConfigureAwait(false);
        if (session is { RevokedAt: null })
        {
            session.RevokedAt = Now;
            await db.SaveChangesAsync(ct).ConfigureAwait(false);
        }
    }

    public async Task<UserDto> VerifyEmailAsync(TokenRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var token = await UseTokenAsync(request.Token, TokenPurposes.VerifyEmail, ct).ConfigureAwait(false);
        var user = await db.Users.FirstAsync(u => u.Id == token.UserId, ct).ConfigureAwait(false);
        user.EmailVerifiedAt ??= Now;
        user.UpdatedAt = Now;
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        return UserDto.From(user);
    }

    public async Task ResendVerificationAsync(Guid userId, CancellationToken ct)
    {
        var user = await db.Users.FirstAsync(u => u.Id == userId, ct).ConfigureAwait(false);
        if (user.EmailVerifiedAt != null)
        {
            return;
        }

        var token = AddUserToken(user.Id, TokenPurposes.VerifyEmail, VerifyTokenLifetime);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        await SendVerificationAsync(user, token, ct).ConfigureAwait(false);
    }

    /// <summary>Always succeeds, so the response does not reveal whether an account exists.</summary>
    public async Task ForgotPasswordAsync(ForgotPasswordRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var emailAddress = (request.Email ?? "").Trim().ToLowerInvariant();
        var user = await db.Users.FirstOrDefaultAsync(u => u.Email == emailAddress, ct).ConfigureAwait(false);
        if (user == null)
        {
            return;
        }

        var token = AddUserToken(user.Id, TokenPurposes.ResetPassword, ResetTokenLifetime);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
        var link = Link("reset-password", token);
        await email.SendAsync(new EmailMessage(
            user.Email,
            "Сброс пароля WCalendar",
            $"""
            Здравствуйте, {user.DisplayName}!

            Чтобы задать новый пароль, откройте ссылку (действует 1 час):
            {link}

            Если вы не запрашивали сброс, просто проигнорируйте это письмо.
            """), ct).ConfigureAwait(false);
    }

    /// <summary>Sets a new password and signs out every device (the old password may have leaked).</summary>
    public async Task ResetPasswordAsync(ResetPasswordRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        var password = ValidatePassword(request.NewPassword, "newPassword");
        var token = await UseTokenAsync(request.Token, TokenPurposes.ResetPassword, ct).ConfigureAwait(false);
        var now = Now;
        var user = await db.Users.FirstAsync(u => u.Id == token.UserId, ct).ConfigureAwait(false);
        user.PasswordHash = hasher.Hash(password);

        // Receiving the link proves the address, too.
        user.EmailVerifiedAt ??= now;
        user.UpdatedAt = now;
        await db.RefreshSessions
            .Where(s => s.UserId == user.Id && s.RevokedAt == null)
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.RevokedAt, now), ct)
            .ConfigureAwait(false);
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
    }

    public async Task<IReadOnlyList<SessionDto>> SessionsAsync(Guid userId, Guid? currentSessionId, CancellationToken ct)
    {
        var now = Now;
        var sessions = await db.RefreshSessions.AsNoTracking()
            .Where(s => s.UserId == userId && s.RevokedAt == null && s.ExpiresAt > now)
            .OrderByDescending(s => s.CreatedAt)
            .ToListAsync(ct).ConfigureAwait(false);
        return [.. sessions.Select(s => new SessionDto(s.Id, s.DeviceName, s.SignedInAt, s.CreatedAt, s.ExpiresAt, s.Id == currentSessionId))];
    }

    public async Task RevokeSessionAsync(Guid userId, Guid sessionId, CancellationToken ct)
    {
        var session = await db.RefreshSessions
            .FirstOrDefaultAsync(s => s.Id == sessionId && s.UserId == userId, ct).ConfigureAwait(false)
            ?? throw ApiException.NotFound();
        session.RevokedAt ??= Now;
        await db.SaveChangesAsync(ct).ConfigureAwait(false);
    }

    public async Task<UserDto> MeAsync(Guid userId, CancellationToken ct) =>
        UserDto.From(await db.Users.AsNoTracking().FirstOrDefaultAsync(u => u.Id == userId, ct).ConfigureAwait(false)
            ?? throw ApiException.Unauthorized("UNAUTHORIZED", "Sign in to continue."));

    private AuthResponse StartSession(User user, string? deviceName, DateTime signedInAt) =>
        StartSession(user, deviceName, signedInAt, out _);

    private AuthResponse StartSession(User user, string? deviceName, DateTime signedInAt, out RefreshSession session)
    {
        var now = Now;
        var refreshToken = OpaqueToken.Create();
        session = new RefreshSession
        {
            Id = Guid.CreateVersion7(),
            UserId = user.Id,
            TokenHash = OpaqueToken.HashOf(refreshToken),
            DeviceName = Truncate(deviceName?.Trim(), 100),
            ExpiresAt = now.AddDays(jwt.Value.RefreshTokenDays),
            CreatedAt = now,
            SignedInAt = signedInAt,
        };
        db.RefreshSessions.Add(session);
        var (access, accessExpires) = issuer.Issue(user, session.Id);
        return new AuthResponse(UserDto.From(user), access, accessExpires, refreshToken, session.ExpiresAt);
    }

    private async Task RevokeChainAsync(RefreshSession start, DateTime now, CancellationToken ct)
    {
        var next = start.ReplacedBySessionId;
        for (var guard = 0; next != null && guard < 10_000; guard++)
        {
            var session = await db.RefreshSessions.FirstOrDefaultAsync(s => s.Id == next, ct).ConfigureAwait(false);
            if (session == null)
            {
                break;
            }

            session.RevokedAt ??= now;
            next = session.ReplacedBySessionId;
        }
    }

    private Task<RefreshSession?> FindSessionAsync(string? token, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(token))
        {
            return Task.FromResult<RefreshSession?>(null);
        }

        var hash = OpaqueToken.HashOf(token);
        return db.RefreshSessions.FirstOrDefaultAsync(s => s.TokenHash == hash, ct);
    }

    private string AddUserToken(Guid userId, string purpose, TimeSpan lifetime)
    {
        var token = OpaqueToken.Create();
        db.UserTokens.Add(new UserToken
        {
            Id = Guid.CreateVersion7(),
            UserId = userId,
            Purpose = purpose,
            TokenHash = OpaqueToken.HashOf(token),
            ExpiresAt = Now.Add(lifetime),
            CreatedAt = Now,
        });
        return token;
    }

    private async Task<UserToken> UseTokenAsync(string? token, string purpose, CancellationToken ct)
    {
        var invalid = new ApiException(StatusCodes.Status400BadRequest, "INVALID_TOKEN", "The link is invalid or has expired.");
        if (string.IsNullOrEmpty(token))
        {
            throw invalid;
        }

        var hash = OpaqueToken.HashOf(token);
        var row = await db.UserTokens.FirstOrDefaultAsync(t => t.TokenHash == hash && t.Purpose == purpose, ct).ConfigureAwait(false);
        if (row == null || row.UsedAt != null || row.ExpiresAt <= Now)
        {
            throw invalid;
        }

        row.UsedAt = Now;
        return row;
    }

    private Task SendVerificationAsync(User user, string token, CancellationToken ct) =>
        email.SendAsync(new EmailMessage(
            user.Email,
            "Подтвердите почту для WCalendar",
            $"""
            Здравствуйте, {user.DisplayName}!

            Подтвердите адрес почты, открыв ссылку (действует 3 дня):
            {Link("verify-email", token)}

            Если вы не регистрировались в WCalendar, просто проигнорируйте это письмо.
            """), ct);

    private string Link(string path, string token) =>
        $"{app.Value.PublicBaseUrl.TrimEnd('/')}/{path}?token={Uri.EscapeDataString(token)}";

    private static string NormalizeEmail(string? value)
    {
        var normalized = (value ?? "").Trim().ToLowerInvariant();
        if (normalized.Length is 0 or > 320 || !MailAddress.TryCreate(normalized, out var parsed) || parsed.Address != normalized)
        {
            throw ApiException.Invalid("email", "Enter a valid email address.");
        }

        return normalized;
    }

    private static string ValidatePassword(string? value, string field)
    {
        var password = value ?? "";
        if (password.Length < MinPasswordLength || password.Length > MaxPasswordLength)
        {
            throw ApiException.Invalid(field, $"Password must be {MinPasswordLength}–{MaxPasswordLength} characters.");
        }

        return password;
    }

    private static string? Truncate(string? value, int max) =>
        string.IsNullOrEmpty(value) ? null : value.Length <= max ? value : value[..max];

    private static ApiException InvalidCredentials() =>
        ApiException.Unauthorized("INVALID_CREDENTIALS", "Wrong email or password.");

    private static ApiException InvalidRefreshToken() =>
        ApiException.Unauthorized("INVALID_REFRESH_TOKEN", "Sign in again.");
}
