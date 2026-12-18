using Xunit;

namespace Talkflow.Core.Tests;

public class StarPromptTests
{
    [Theory]
    [InlineData(0, false, false)]
    [InlineData(9, false, false)]
    [InlineData(10, false, true)]
    [InlineData(250, false, true)]
    [InlineData(10, true, false)]
    [InlineData(250, true, false)]
    public void AsksOnceFromTheTenthDictation(long sessions, bool asked, bool expected) =>
        Assert.Equal(expected, StarPrompt.ShouldAsk(sessions, asked));

    [Fact]
    public void OpensTheRepoPage() => Assert.Equal("https://github.com/saamirkhrl/talkflow", StarPrompt.RepoUrl);
}
