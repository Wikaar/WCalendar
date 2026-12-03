using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Npgsql;
using WCalendar.Infrastructure.Persistence;

[assembly: AssemblyFixture(typeof(WCalendar.Api.Tests.DatabaseFixture))]

namespace WCalendar.Api.Tests;

/// <summary>
/// One throw-away PostgreSQL database per test run, created next to WCAL_TEST_DATABASE
/// (CI provides a PostgreSQL service). Tests isolate themselves by registering fresh users.
/// Without WCAL_TEST_DATABASE the integration tests are skipped.
/// </summary>
public sealed class DatabaseFixture : IAsyncLifetime
{
    private string? adminConnection;
    private string? databaseName;

    public ApiFactory? Factory { get; private set; }

    public async ValueTask InitializeAsync()
    {
        adminConnection = Environment.GetEnvironmentVariable("WCAL_TEST_DATABASE");
        if (string.IsNullOrEmpty(adminConnection))
        {
            return;
        }

        databaseName = "wcal_it_" + Guid.NewGuid().ToString("N")[..12];
        await using (var conn = new NpgsqlConnection(adminConnection))
        {
            await conn.OpenAsync().ConfigureAwait(false);
            await using var cmd = new NpgsqlCommand($"CREATE DATABASE {databaseName}", conn);
            await cmd.ExecuteNonQueryAsync().ConfigureAwait(false);
        }

        var builder = new NpgsqlConnectionStringBuilder(adminConnection) { Database = databaseName };
        Factory = new ApiFactory(builder.ConnectionString, migrateOnStartup: true);
        using var warmup = Factory.CreateClient();
    }

    public async ValueTask DisposeAsync()
    {
        if (Factory != null)
        {
            await Factory.DisposeAsync().ConfigureAwait(false);
        }

        if (databaseName != null)
        {
            NpgsqlConnection.ClearAllPools();
            await using var conn = new NpgsqlConnection(adminConnection);
            await conn.OpenAsync().ConfigureAwait(false);
            await using var cmd = new NpgsqlCommand($"DROP DATABASE IF EXISTS {databaseName} WITH (FORCE)", conn);
            await cmd.ExecuteNonQueryAsync().ConfigureAwait(false);
        }
    }

    public ApiFactory Require()
    {
        Assert.SkipWhen(Factory == null, "WCAL_TEST_DATABASE is not set.");
        return Factory!;
    }
}

/// <summary>An HTTP client signed in as one fresh user.</summary>
public sealed class TestUser : IDisposable
{
    private readonly WebApplicationFactory<Program> factory;

    private TestUser(WebApplicationFactory<Program> factory, HttpClient client, string email, string password, JsonNode auth)
    {
        this.factory = factory;
        Client = client;
        Email = email;
        Password = password;
        Auth = auth;
    }

    public HttpClient Client { get; }
    public string Email { get; }
    public string Password { get; }
    public JsonNode Auth { get; private set; }
    public Guid Id => Guid.Parse(Auth["user"]!["id"]!.GetValue<string>());
    public string RefreshToken => Auth["refreshToken"]!.GetValue<string>();

    public static async Task<TestUser> RegisterAsync(WebApplicationFactory<Program> factory, string name = "Тест")
    {
        ArgumentNullException.ThrowIfNull(factory);
        var client = factory.CreateClient();
        var email = $"user-{Guid.NewGuid():N}@example.test";
        const string password = "correct horse battery";
        using var response = await client.PostAsJsonAsync("/api/v1/auth/register",
            new { email, password, displayName = name, deviceName = "Tests", timezone = "Europe/Berlin" }).ConfigureAwait(false);
        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        var auth = (await response.Content.ReadFromJsonAsync<JsonNode>().ConfigureAwait(false))!;
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", auth["accessToken"]!.GetValue<string>());
        return new TestUser(factory, client, email, password, auth);
    }

    public T Db<T>(Func<WCalendarDbContext, T> action)
    {
        ArgumentNullException.ThrowIfNull(action);
        using var scope = factory.Services.CreateScope();
        return action(scope.ServiceProvider.GetRequiredService<WCalendarDbContext>());
    }

    public async Task<JsonNode> GetJsonAsync(string url)
    {
        using var response = await Client.GetAsync(new Uri(url, UriKind.Relative)).ConfigureAwait(false);
        Assert.True(response.IsSuccessStatusCode, $"GET {url}: {(int)response.StatusCode} {await response.Content.ReadAsStringAsync().ConfigureAwait(false)}");
        return (await response.Content.ReadFromJsonAsync<JsonNode>().ConfigureAwait(false))!;
    }

    /// <summary>Sends a mutation with a fresh Idempotency-Key (or <paramref name="key"/>) and optional If-Match.</summary>
    public async Task<(HttpStatusCode Status, JsonNode? Body)> SendAsync(
        HttpMethod method, string url, object? body = null, long? version = null, Guid? key = null)
    {
        using var request = new HttpRequestMessage(method, new Uri(url, UriKind.Relative));
        request.Headers.Add("Idempotency-Key", (key ?? Guid.NewGuid()).ToString());
        if (version != null)
        {
            request.Headers.TryAddWithoutValidation("If-Match", $"\"{version}\"");
        }

        if (body != null)
        {
            request.Content = JsonContent.Create(body);
        }

        using var response = await Client.SendAsync(request).ConfigureAwait(false);
        var text = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
        return (response.StatusCode, text.Length == 0 ? null : JsonNode.Parse(text));
    }

    public async Task<JsonNode> OkAsync(HttpMethod method, string url, object? body = null, long? version = null)
    {
        var (status, json) = await SendAsync(method, url, body, version).ConfigureAwait(false);
        Assert.True((int)status is >= 200 and < 300, $"{method} {url}: {(int)status} {json?.ToJsonString()}");
        return json ?? new JsonObject();
    }

    public async Task<Guid> DefaultCalendarIdAsync()
    {
        var calendars = (await GetJsonAsync("/api/v1/calendars").ConfigureAwait(false)).AsArray();
        return Guid.Parse(calendars.First(c => c!["isDefault"]!.GetValue<bool>())!["id"]!.GetValue<string>());
    }

    /// <summary>Adds a membership directly (the sharing API arrives with invitations in Phase 5).</summary>
    public void Share(Guid calendarId, TestUser other, string role) =>
        Db(db =>
        {
            var now = DateTime.UtcNow;
            db.CalendarMembers.Add(new CalendarMember
            {
                Id = Guid.CreateVersion7(),
                CalendarId = calendarId,
                UserId = other.Id,
                Role = role,
                JoinedAt = now,
                CreatedAt = now,
                UpdatedAt = now,
                Version = 1,
            });
            return db.SaveChanges();
        });

    /// <summary>Marks the email verified (as following the emailed link would).</summary>
    public void Verify() =>
        Db(db =>
        {
            var user = db.Users.First(u => u.Id == Id);
            user.EmailVerifiedAt = DateTime.UtcNow;
            return db.SaveChanges();
        });

    public void Dispose() => Client.Dispose();
}

public static class JsonExtensions
{
    public static string Str(this JsonNode node, string name) => node[name]!.GetValue<string>();

    public static long Ver(this JsonNode node) => node["version"]!.GetValue<long>();

    public static Guid IdOf(this JsonNode node) => Guid.Parse(node.Str("id"));

    public static string Code(this JsonNode? node) => node?["code"]?.GetValue<string>() ?? "";

    public static JsonSerializerOptions Web { get; } = new(JsonSerializerDefaults.Web);
}
