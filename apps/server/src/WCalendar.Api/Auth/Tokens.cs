using System.Security.Claims;
using System.Text;
using Microsoft.Extensions.Options;
using Microsoft.IdentityModel.JsonWebTokens;
using Microsoft.IdentityModel.Tokens;
using WCalendar.Api.Common;
using WCalendar.Infrastructure.Persistence;

namespace WCalendar.Api.Auth;

public sealed class JwtOptions
{
    public const string Section = "Jwt";

    public string Issuer { get; set; } = "wcalendar";
    public string Audience { get; set; } = "wcalendar-clients";

    /// <summary>HMAC-SHA256 key, at least 32 bytes. Required.</summary>
    public string SigningKey { get; set; } = "";

    public int AccessTokenMinutes { get; set; } = 15;
    public int RefreshTokenDays { get; set; } = 60;

    public SymmetricSecurityKey Key()
    {
        var bytes = Encoding.UTF8.GetBytes(SigningKey);
        if (bytes.Length < 32)
        {
            throw new InvalidOperationException("Jwt:SigningKey must be at least 32 bytes (set JWT_SIGNING_KEY).");
        }

        return new SymmetricSecurityKey(bytes);
    }

    public TokenValidationParameters ValidationParameters() => new()
    {
        ValidIssuer = Issuer,
        ValidAudience = Audience,
        IssuerSigningKey = Key(),
        ValidAlgorithms = [SecurityAlgorithms.HmacSha256],
        ClockSkew = TimeSpan.FromSeconds(30),
        NameClaimType = "name",
    };
}

/// <summary>Short-lived JWT access tokens. Refresh tokens are opaque (see <see cref="AuthService"/>).</summary>
public sealed class AccessTokenIssuer(IOptions<JwtOptions> options, TimeProvider time)
{
    public (string Token, DateTime ExpiresAt) Issue(User user, Guid sessionId)
    {
        ArgumentNullException.ThrowIfNull(user);
        var o = options.Value;
        var now = time.GetUtcNow().UtcDateTime;
        var expires = now.AddMinutes(o.AccessTokenMinutes);
        var token = new JsonWebTokenHandler().CreateToken(new SecurityTokenDescriptor
        {
            Issuer = o.Issuer,
            Audience = o.Audience,
            IssuedAt = now,
            NotBefore = now,
            Expires = expires,
            SigningCredentials = new SigningCredentials(o.Key(), SecurityAlgorithms.HmacSha256),
            Subject = new ClaimsIdentity(
            [
                new Claim("sub", user.Id.ToString()),
                new Claim(ClaimsExtensions.SessionClaim, sessionId.ToString()),
                new Claim("email", user.Email),
                new Claim("name", user.DisplayName),
            ]),
        });
        return (token, expires);
    }
}
