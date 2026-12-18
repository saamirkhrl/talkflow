using Talkflow.Core.Text;
using Xunit;

namespace Talkflow.Core.Tests;

/// <summary>DictionarySelfTest 25-34: setup's word field and the Dictionary lists it writes.</summary>
public class WordListTests
{
    static WordList.State S(string[] words, string[] added) => new(words, added);

    [Fact]
    public void EntriesSplitOnCommas()
    {
        Assert.Equal(new[] { "Siobhan", "Kubernetes" }, WordList.Entries(" Siobhan, Kubernetes ,, \n"));
        Assert.Empty(WordList.Entries(" , ,"));
        Assert.Empty(WordList.Entries(""));
        Assert.Equal(new[] { "New York" }, WordList.Entries("New York"));
    }

    [Fact]
    public void AddingAllPutsTheLastTypedOnTop()
    {
        var state = WordList.AddingAll(new[] { "a", "b" }, S(new[] { "old" }, Array.Empty<string>()));
        Assert.Equal(new[] { "b", "a", "old" }, state.Words);
        Assert.Equal(new[] { "b", "a" }, state.Added);
    }

    [Fact]
    public void SetupAddsToTheDictionaryAndKeepsLearnedWords()
    {
        var state = S(new[] { "Learned" }, Array.Empty<string>());
        var listed = new List<string>();
        foreach (var draft in new[] { "Siobhan, kubernetes", "Kubernetes" })
        {
            Assert.True(WordList.CanAdd(draft));
            var entries = WordList.Entries(draft);
            state = WordList.AddingAll(entries, state);
            listed = WordList.ListedInSetup(listed, entries);
        }
        Assert.Equal(new[] { "Kubernetes", "Siobhan", "Learned" }, state.Words);
        Assert.Equal(new[] { "Kubernetes", "Siobhan" }, state.Added);
        Assert.Equal(new[] { "Siobhan", "Kubernetes" }, listed);
        Assert.False(WordList.CanAdd("  "));
    }

    [Fact]
    public void TheDictionaryRules()
    {
        var state = WordList.Adding(" Postgres ", S(new[] { "postgres", "Kharel" }, new[] { "postgres" }));
        Assert.Equal(new[] { "Postgres", "Kharel" }, state.Words);
        Assert.Equal(new[] { "Postgres" }, state.Added);
        Assert.Equal(state, WordList.Adding("   ", state));
        Assert.Equal(WordList.AddedLabel, WordList.Source("POSTGRES", state));
        Assert.Equal(WordList.LearnedLabel, WordList.Source("Kharel", state));
        var removed = WordList.Removing("postgres", state);
        Assert.Equal(new[] { "Kharel" }, removed.Words);
        Assert.Empty(removed.Added);
        var capped = WordList.AddingAll(Enumerable.Range(0, 60).Select(i => $"w{i}"), S(Array.Empty<string>(), Array.Empty<string>()));
        Assert.Equal(Vocabulary.Limit, capped.Words.Count);
        Assert.Equal(Vocabulary.Limit, capped.Added.Count);
        Assert.Equal("w59", capped.Words[0]);
        Assert.Equal("learnedWords", WordList.WordsKey);
        Assert.Equal("dictionaryAddedWords", WordList.AddedKey);
    }
}
