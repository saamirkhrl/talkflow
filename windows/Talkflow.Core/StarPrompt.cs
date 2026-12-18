namespace Talkflow.Core;

/// <summary>
/// One Windows notification, once ever per install, asking for a star on GitHub (the Mac's StarNotice).
/// It shows <see cref="DelaySeconds"/> after a dictation is recorded, once the user has finished at least
/// <see cref="MinSessions"/> dictations. The "asked" flag is saved before it shows, so it never repeats.
/// Clicking it opens the repo page: GitHub has no link that stars a repo in one click.
/// </summary>
public static class StarPrompt
{
    public const int MinSessions = 10;
    public const int DelaySeconds = 4;
    public const string Title = "Like talkflow?";
    public const string Text = "A star on GitHub helps other people find it. Click to open the repo.";
    public const string RepoUrl = $"https://github.com/{Updates.Repository}";

    public static bool ShouldAsk(long totalSessions, bool alreadyAsked) => !alreadyAsked && totalSessions >= MinSessions;
}
