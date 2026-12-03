using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json.Nodes;

namespace WCalendar.Api.Tests;

public sealed class AuthTests(DatabaseFixture database)
{
    private ApiFactory Factory => database.Require();

    [Fact]
    public async Task Register_creates_account_defaults_and_sends_verification()
    {
        using var user = await TestUser.RegisterAsync(Factory);

        var me = await user.GetJsonAsync("/api/v1/auth/me");
        Assert.Equal(user.Email, me.Str("email"));
        Assert.False(me["emailVerified"]!.GetValue<bool>());
        Assert.Equal("Europe/Berlin", me.Str("timezone"));

        var calendars = (await user.GetJsonAsync("/api/v1/calendars")).AsArray();
        var calendar = Assert.Single(calendars)!;
        Assert.Equal("Личный", calendar.Str("name"));
        Assert.Equal("OWNER", calendar.Str("role"));
        Assert.Equal(8, (await user.GetJsonAsync("/api/v1/categories")).AsArray().Count);

        var token = Factory.Emails.TokenFor(user.Email, "verify-email");
        using var verify = await user.Client.PostAsJsonAsync("/api/v1/auth/verify-email", new { token });
        Assert.Equal(HttpStatusCode.OK, verify.StatusCode);
        Assert.True((await user.GetJsonAsync("/api/v1/auth/me"))["emailVerified"]!.GetValue<bool>());

        using var again = await user.Client.PostAsJsonAsync("/api/v1/auth/verify-email", new { token });
        Assert.Equal(HttpStatusCode.BadRequest, again.StatusCode);
        Assert.Equal("INVALID_TOKEN", (await again.Content.ReadFromJsonAsync<JsonNode>()).Code());
    }

    [Fact]
    public async Task Register_rejects_duplicates_and_bad_input()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        using var client = Factory.CreateClient();

        using var duplicate = await client.PostAsJsonAsync("/api/v1/auth/register",
            new { email = user.Email.ToUpperInvariant(), password = "another password", displayName = "X" });
        Assert.Equal(HttpStatusCode.Conflict, duplicate.StatusCode);
        Assert.Equal("EMAIL_TAKEN", (await duplicate.Content.ReadFromJsonAsync<JsonNode>()).Code());

        using var shortPassword = await client.PostAsJsonAsync("/api/v1/auth/register",
            new { email = "new@example.test", password = "short", displayName = "X" });
        Assert.Equal(HttpStatusCode.UnprocessableEntity, shortPassword.StatusCode);
        var error = (await shortPassword.Content.ReadFromJsonAsync<JsonNode>())!;
        Assert.Equal("VALIDATION_FAILED", error.Code());
        Assert.NotNull(error["errors"]!["password"]);
    }

    [Fact]
    public async Task Login_checks_password()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        using var client = Factory.CreateClient();

        using var wrong = await client.PostAsJsonAsync("/api/v1/auth/login", new { email = user.Email, password = "wrong password" });
        Assert.Equal(HttpStatusCode.Unauthorized, wrong.StatusCode);
        Assert.Equal("INVALID_CREDENTIALS", (await wrong.Content.ReadFromJsonAsync<JsonNode>()).Code());

        using var unknown = await client.PostAsJsonAsync("/api/v1/auth/login", new { email = "nobody@example.test", password = "whatever1" });
        Assert.Equal(HttpStatusCode.Unauthorized, unknown.StatusCode);

        using var ok = await client.PostAsJsonAsync("/api/v1/auth/login", new { email = $"  {user.Email.ToUpperInvariant()} ", password = user.Password, deviceName = "Laptop" });
        Assert.Equal(HttpStatusCode.OK, ok.StatusCode);
    }

    [Fact]
    public async Task Refresh_rotates_and_detects_reuse()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        using var client = Factory.CreateClient();

        using var first = await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = user.RefreshToken });
        Assert.Equal(HttpStatusCode.OK, first.StatusCode);
        var rotated = (await first.Content.ReadFromJsonAsync<JsonNode>())!.Str("refreshToken");
        Assert.NotEqual(user.RefreshToken, rotated);

        // The old token again: someone else has it. Both tokens stop working.
        using var reuse = await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = user.RefreshToken });
        Assert.Equal(HttpStatusCode.Unauthorized, reuse.StatusCode);
        Assert.Equal("REFRESH_TOKEN_REUSED", (await reuse.Content.ReadFromJsonAsync<JsonNode>()).Code());

        using var afterReuse = await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = rotated });
        Assert.Equal(HttpStatusCode.Unauthorized, afterReuse.StatusCode);
    }

    [Fact]
    public async Task Logout_and_session_revocation()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        using var client = Factory.CreateClient();
        using var login = await client.PostAsJsonAsync("/api/v1/auth/login", new { email = user.Email, password = user.Password, deviceName = "Phone" });
        var phone = (await login.Content.ReadFromJsonAsync<JsonNode>())!;

        var sessions = (await user.GetJsonAsync("/api/v1/auth/sessions")).AsArray();
        Assert.Equal(2, sessions.Count);
        Assert.Single(sessions, s => s!["current"]!.GetValue<bool>());
        var phoneSession = sessions.Single(s => s!.Str("deviceName") == "Phone")!.IdOf();

        using var revoke = await user.Client.DeleteAsync(new Uri($"/api/v1/auth/sessions/{phoneSession}", UriKind.Relative));
        Assert.Equal(HttpStatusCode.NoContent, revoke.StatusCode);
        using var refresh = await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = phone.Str("refreshToken") });
        Assert.Equal(HttpStatusCode.Unauthorized, refresh.StatusCode);

        using var logout = await client.PostAsJsonAsync("/api/v1/auth/logout", new { refreshToken = user.RefreshToken });
        Assert.Equal(HttpStatusCode.NoContent, logout.StatusCode);
        using var refreshAfterLogout = await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = user.RefreshToken });
        Assert.Equal(HttpStatusCode.Unauthorized, refreshAfterLogout.StatusCode);
    }

    [Fact]
    public async Task Password_reset_changes_password_and_ends_sessions()
    {
        using var user = await TestUser.RegisterAsync(Factory);
        using var client = Factory.CreateClient();
        using var unknown = await client.PostAsJsonAsync("/api/v1/auth/password/forgot", new { email = "nobody@example.test" });
        Assert.Equal(HttpStatusCode.Accepted, unknown.StatusCode);
        // Other tests send emails in parallel: look only at this address.
        Assert.DoesNotContain(Factory.Emails.Sent, m => m.To == "nobody@example.test");

        using var forgot = await client.PostAsJsonAsync("/api/v1/auth/password/forgot", new { email = user.Email });
        Assert.Equal(HttpStatusCode.Accepted, forgot.StatusCode);
        var token = Factory.Emails.TokenFor(user.Email, "reset-password");

        using var reset = await client.PostAsJsonAsync("/api/v1/auth/password/reset", new { token, newPassword = "a brand new password" });
        Assert.Equal(HttpStatusCode.NoContent, reset.StatusCode);

        using var refresh = await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = user.RefreshToken });
        Assert.Equal(HttpStatusCode.Unauthorized, refresh.StatusCode);
        using var oldLogin = await client.PostAsJsonAsync("/api/v1/auth/login", new { email = user.Email, password = user.Password });
        Assert.Equal(HttpStatusCode.Unauthorized, oldLogin.StatusCode);
        using var newLogin = await client.PostAsJsonAsync("/api/v1/auth/login", new { email = user.Email, password = "a brand new password" });
        Assert.Equal(HttpStatusCode.OK, newLogin.StatusCode);
        Assert.True((await newLogin.Content.ReadFromJsonAsync<JsonNode>())!["user"]!["emailVerified"]!.GetValue<bool>());
    }

    [Fact]
    public async Task Protected_endpoints_need_a_valid_token()
    {
        using var client = Factory.CreateClient();
        using var anonymous = await client.GetAsync(new Uri("/api/v1/calendars", UriKind.Relative));
        Assert.Equal(HttpStatusCode.Unauthorized, anonymous.StatusCode);
        Assert.Equal("UNAUTHORIZED", (await anonymous.Content.ReadFromJsonAsync<JsonNode>()).Code());

        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "not-a-token");
        using var garbage = await client.GetAsync(new Uri("/api/v1/calendars", UriKind.Relative));
        Assert.Equal(HttpStatusCode.Unauthorized, garbage.StatusCode);
    }
}
