using Talkflow.Core.Text;
using Xunit;

namespace Talkflow.Core.Tests;

/// <summary>LongHoldChecks LH16-LH21: re-anchoring the commit point after a settle (StreamCommit.rebase).</summary>
public class StreamCommitRebaseTests
{
    static StreamCommit Setup(string hypothesis, string committed)
    {
        var s = new StreamCommit();
        s.Advance(hypothesis);
        s.Advance(hypothesis);
        Assert.Equal(committed, s.Committed);
        return s;
    }

    [Fact]
    public void KeepsTheCommitPointAndTheNextCommitContinues()
    {
        var s = Setup("Hello there. How are you", "Hello there. How are");
        bool r = s.Rebase("Hello there. How are you doing today");
        s.Advance("Hello there. How are you doing today and");
        Assert.True(r);
        Assert.Equal("Hello there. How are you doing today", s.Committed);
    }

    [Fact]
    public void AMergedWordDoesNotRepeatTheWordBeforeIt()
    {
        var s = Setup("I will see you to morrow at noon", "I will see you to morrow at");
        bool r = s.Rebase("I will see you tomorrow at noon for lunch");
        s.Advance("I will see you tomorrow at noon for lunch today");
        Assert.True(r);
        Assert.Equal("I will see you to morrow at noon for lunch", s.Committed);
    }

    [Fact]
    public void ASplitWordIsReanchoredByContent()
    {
        var s = Setup("Call me any time soon", "Call me any time");
        bool r = s.Rebase("Call me anytime tomorrow please");
        s.Advance("Call me anytime tomorrow please now");
        Assert.True(r);
        Assert.Equal("Call me any time tomorrow please", s.Committed);
    }

    [Fact]
    public void AnUnconfirmedRebaseWaitsForTheNextHypothesis()
    {
        var s = Setup("one two three four five six", "one two three four five");
        bool first = s.Rebase("one two three");
        bool second = s.Rebase("one two three four five six");
        s.Advance("one two three four five six seven");
        Assert.False(first);
        Assert.True(second);
        Assert.Equal("one two three four five six", s.Committed);
    }

    [Fact]
    public void NothingCommittedRebasesAtOnceAndForceAcceptsTheBestGuess()
    {
        var empty = new StreamCommit();
        Assert.True(empty.Rebase("anything here"));
        Assert.Equal("", empty.Committed);
        var s = Setup("one two three four five six", "one two three four five");
        Assert.True(s.Rebase("one two three", force: true));
    }

    [Fact]
    public void AnInsertedWordBeforeTheCommitPointIsSkipped()
    {
        var s = Setup("a b c d", "a b c");
        bool r = s.Rebase("a b x c d");
        s.Advance("a b x c d e");
        Assert.True(r);
        Assert.Equal("a b c d", s.Committed);
    }
}
