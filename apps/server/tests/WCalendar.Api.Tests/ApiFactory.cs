using System.Collections.Concurrent;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using WCalendar.Infrastructure.Email;

namespace WCalendar.Api.Tests;

/// <summary>Hosts the API in-memory with an explicit connection string and no startup migration.</summary>
public sealed class ApiFactory(string connectionString, bool migrateOnStartup = false) : WebApplicationFactory<Program>
{
    public CapturingEmailSender Emails { get; } = new();

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Testing");
        builder.UseSetting("ConnectionStrings:Default", connectionString);
        builder.UseSetting("Database:MigrateOnStartup", migrateOnStartup ? "true" : "false");
        builder.UseSetting("Jwt:SigningKey", "test-only-signing-key-0123456789-abcdefghij");
        builder.UseSetting("PublicBaseUrl", "https://calendar.test");
        builder.UseSetting("RateLimiting:AuthPerMinute", "10000");
        builder.UseSetting("RateLimiting:ApiPerMinute", "100000");
        builder.UseSetting("RateLimiting:InvitationsPerHour", "100000");
        builder.ConfigureServices(services =>
        {
            services.RemoveAll<IEmailSender>();
            services.AddSingleton<IEmailSender>(Emails);
        });
    }
}

/// <summary>Keeps sent emails so tests can follow verification and reset links.</summary>
public sealed class CapturingEmailSender : IEmailSender
{
    private readonly ConcurrentQueue<EmailMessage> sent = new();

    public IReadOnlyList<EmailMessage> Sent => [.. sent];

    public Task SendAsync(EmailMessage message, CancellationToken cancellationToken)
    {
        sent.Enqueue(message);
        return Task.CompletedTask;
    }

    /// <summary>The token of the latest link to <paramref name="path"/> sent to <paramref name="to"/>.</summary>
    public string TokenFor(string to, string path)
    {
        var message = sent.Last(m => m.To == to && m.TextBody.Contains("/" + path + "?token=", StringComparison.Ordinal));
        var start = message.TextBody.IndexOf("?token=", StringComparison.Ordinal) + 7;
        var end = message.TextBody.IndexOfAny(['\n', '\r', ' '], start);
        return Uri.UnescapeDataString(end < 0 ? message.TextBody[start..] : message.TextBody[start..end]);
    }
}
