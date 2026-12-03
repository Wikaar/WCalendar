using MailKit.Net.Smtp;
using MailKit.Security;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using MimeKit;

namespace WCalendar.Infrastructure.Email;

public sealed record EmailMessage(string To, string Subject, string TextBody);

public interface IEmailSender
{
    Task SendAsync(EmailMessage message, CancellationToken cancellationToken);
}

public sealed class SmtpOptions
{
    public const string Section = "Smtp";

    /// <summary>Empty: emails are not sent (see <see cref="LoggingEmailSender"/>).</summary>
    public string? Host { get; set; }
    public int Port { get; set; } = 587;
    public string? Username { get; set; }
    public string? Password { get; set; }
    public string From { get; set; } = "WCalendar <no-reply@localhost>";

    /// <summary>Auto (STARTTLS on 587, TLS on 465), or None for a local relay.</summary>
    public string Security { get; set; } = "Auto";

    /// <summary>Development only: write email links to the log when no SMTP server is configured.</summary>
    public bool LogLinks { get; set; }
}

/// <summary>Sends mail through the configured SMTP server (MailKit).</summary>
public sealed class SmtpEmailSender(IOptions<SmtpOptions> options) : IEmailSender
{
    public async Task SendAsync(EmailMessage message, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(message);
        var o = options.Value;
        var mime = new MimeMessage();
        mime.From.Add(MailboxAddress.Parse(o.From));
        mime.To.Add(MailboxAddress.Parse(message.To));
        mime.Subject = message.Subject;
        mime.Body = new TextPart("plain") { Text = message.TextBody };

        using var client = new SmtpClient();
        var security = string.Equals(o.Security, "None", StringComparison.OrdinalIgnoreCase)
            ? SecureSocketOptions.None
            : SecureSocketOptions.Auto;
        await client.ConnectAsync(o.Host!, o.Port, security, cancellationToken).ConfigureAwait(false);
        if (!string.IsNullOrEmpty(o.Username))
        {
            await client.AuthenticateAsync(o.Username, o.Password ?? "", cancellationToken).ConfigureAwait(false);
        }

        await client.SendAsync(mime, cancellationToken).ConfigureAwait(false);
        await client.DisconnectAsync(quit: true, cancellationToken).ConfigureAwait(false);
    }
}

/// <summary>
/// Used when no SMTP server is configured. Logs that a message was not sent; the body
/// (which contains single-use links) is logged only with <c>Smtp:LogLinks=true</c>.
/// </summary>
public sealed partial class LoggingEmailSender(IOptions<SmtpOptions> options, ILogger<LoggingEmailSender> logger) : IEmailSender
{
    public Task SendAsync(EmailMessage message, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(message);
        if (options.Value.LogLinks)
        {
            LogBody(logger, message.To, message.Subject, message.TextBody);
        }
        else
        {
            LogNotSent(logger, message.Subject);
        }

        return Task.CompletedTask;
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "SMTP is not configured; email \"{Subject}\" was not sent.")]
    private static partial void LogNotSent(ILogger logger, string subject);

    [LoggerMessage(Level = LogLevel.Information, Message = "Email to {To}: {Subject}\n{Body}")]
    private static partial void LogBody(ILogger logger, string to, string subject, string body);
}
