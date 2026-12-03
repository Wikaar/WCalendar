using System.Security.Cryptography;
using System.Text;
using Konscious.Security.Cryptography;

namespace WCalendar.Infrastructure.Security;

/// <summary>
/// Argon2id password hashing (docs/DATA_MODEL.md). Encoded as
/// <c>$argon2id$v=19$m=…,t=…,p=…$salt$hash</c> (PHC string format), so parameters can be
/// raised later and old hashes still verify.
/// </summary>
public sealed class PasswordHasher
{
    // OWASP minimum for Argon2id: m=19 MiB, t=2, p=1.
    private readonly int memoryKib = 19 * 1024;
    private readonly int iterations = 2;
    private readonly int parallelism = 1;
    private const int SaltBytes = 16;
    private const int HashBytes = 32;

    public string Hash(string password)
    {
        ArgumentNullException.ThrowIfNull(password);
        var salt = RandomNumberGenerator.GetBytes(SaltBytes);
        var hash = Compute(password, salt, memoryKib, iterations, parallelism, HashBytes);
        return $"$argon2id$v=19$m={memoryKib},t={iterations},p={parallelism}" +
            $"${Convert.ToBase64String(salt)}${Convert.ToBase64String(hash)}";
    }

    public bool Verify(string password, string encoded)
    {
        ArgumentNullException.ThrowIfNull(password);
        ArgumentNullException.ThrowIfNull(encoded);
        var parts = encoded.Split('$');
        if (parts.Length != 6 || parts[1] != "argon2id" || memoryKib <= 0)
        {
            return false;
        }

        try
        {
            int m = 0, t = 0, p = 0;
            foreach (var kv in parts[3].Split(','))
            {
                var pair = kv.Split('=');
                var value = int.Parse(pair[1], System.Globalization.CultureInfo.InvariantCulture);
                switch (pair[0])
                {
                    case "m": m = value; break;
                    case "t": t = value; break;
                    case "p": p = value; break;
                    default: break;
                }
            }

            var salt = Convert.FromBase64String(parts[4]);
            var expected = Convert.FromBase64String(parts[5]);
            var actual = Compute(password, salt, m, t, p, expected.Length);
            return CryptographicOperations.FixedTimeEquals(actual, expected);
        }
        catch (FormatException)
        {
            return false;
        }
    }

    /// <summary>Spends the same time as a real check, so unknown emails are not revealed by timing.</summary>
    public void VerifyDummy(string password) =>
        Verify(password, DummyHash.Value);

    private static readonly Lazy<string> DummyHash = new(() => new PasswordHasher().Hash("dummy-password-for-timing"));

    private static byte[] Compute(string password, byte[] salt, int memoryKib, int iterations, int parallelism, int length)
    {
        using var argon = new Argon2id(Encoding.UTF8.GetBytes(password))
        {
            Salt = salt,
            MemorySize = memoryKib,
            Iterations = iterations,
            DegreeOfParallelism = parallelism,
        };
        return argon.GetBytes(length);
    }
}

/// <summary>Random opaque tokens (refresh, email links); only their SHA-256 is stored.</summary>
public static class OpaqueToken
{
    public static string Create() =>
        Base64Url(RandomNumberGenerator.GetBytes(32));

    public static string HashOf(string token)
    {
        ArgumentNullException.ThrowIfNull(token);
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));
    }

    private static string Base64Url(byte[] bytes) =>
        Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}
