using System.Net;

namespace WCalendar.Api.Tests;

public sealed class HardeningTests(DatabaseFixture database)
{
    [Fact]
    public async Task Responses_carry_security_headers()
    {
        using var client = database.Require().CreateClient();
        using var response = await client.GetAsync(new Uri("/api/v1/health/live", UriKind.Relative), TestContext.Current.CancellationToken);
        Assert.Equal("nosniff", response.Headers.GetValues("X-Content-Type-Options").Single());
        Assert.Equal("DENY", response.Headers.GetValues("X-Frame-Options").Single());
        Assert.Equal("no-referrer", response.Headers.GetValues("Referrer-Policy").Single());
        Assert.True(response.Headers.CacheControl?.NoStore);
    }

    [Fact]
    public async Task Invitations_and_api_requests_are_rate_limited_per_user()
    {
        await using var factory = database.Require().WithWebHostBuilder(b =>
        {
            b.UseSetting("RateLimiting:InvitationsPerHour", "2");
            b.UseSetting("RateLimiting:ApiPerMinute", "8");
        });
        using var owner = await TestUser.RegisterAsync(factory, "Мама");
        owner.Verify();
        var calendarId = await owner.DefaultCalendarIdAsync();

        for (var i = 0; i < 2; i++)
        {
            var (ok, _) = await owner.SendAsync(HttpMethod.Post, $"/api/v1/calendars/{calendarId}/invitations",
                new { email = $"guest{i}@example.test", role = "VIEWER" });
            Assert.Equal(HttpStatusCode.Created, ok);
        }
        var (limited, _) = await owner.SendAsync(HttpMethod.Post, $"/api/v1/calendars/{calendarId}/invitations",
            new { email = "guest9@example.test", role = "VIEWER" });
        Assert.Equal(HttpStatusCode.TooManyRequests, limited);

        // The general per-user limit: a second user is not affected by the first.
        HttpStatusCode last = HttpStatusCode.OK;
        for (var i = 0; i < 10 && last != HttpStatusCode.TooManyRequests; i++)
        {
            (last, _) = await owner.SendAsync(HttpMethod.Get, "/api/v1/calendars");
        }
        Assert.Equal(HttpStatusCode.TooManyRequests, last);
        using var other = await TestUser.RegisterAsync(factory, "Папа");
        var (fine, _) = await other.SendAsync(HttpMethod.Get, "/api/v1/calendars");
        Assert.Equal(HttpStatusCode.OK, fine);
    }
}
