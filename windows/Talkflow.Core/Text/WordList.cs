namespace Talkflow.Core.Text;

/// <summary>
/// The Dictionary's rules, on plain values (WordList.swift). The list is the
/// learned words (newest first, what whisper is biased towards); Added is the
/// subset the user typed in, kept under <see cref="AddedKey"/> only to label them.
/// </summary>
public static class WordList
{
    public const string AddedKey = "dictionaryAddedWords";
    /// <summary>The learned words' settings key.</summary>
    public const string WordsKey = "learnedWords";
    public const string LearnedLabel = "Learned from a fix";
    public const string AddedLabel = "Added by you";

    public sealed record State(IReadOnlyList<string> Words, IReadOnlyList<string> Added)
    {
        public bool Equals(State? other) =>
            other is not null && Words.SequenceEqual(other.Words) && Added.SequenceEqual(other.Added);

        public override int GetHashCode() => HashCode.Combine(Words.Count, Added.Count);
    }

    /// <summary>The word as typed, without surrounding spaces or newlines; null when nothing is left.</summary>
    public static string? Trimmed(string raw)
    {
        var word = raw.Trim();
        return word.Length == 0 ? null : word;
    }

    static bool Same(string a, string b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// Puts the word at the top, the way learning a word does
    /// (<see cref="Vocabulary.Remember"/>): any spelling of it already in the list goes,
    /// the typed spelling is kept, and the list is cut to <paramref name="limit"/>.
    /// </summary>
    public static State Adding(string raw, State state, int limit = Vocabulary.Limit)
    {
        if (Trimmed(raw) is not { } word) return state;
        var words = state.Words.Where(w => !Same(w, word)).ToList();
        words.Insert(0, word);
        words = words.Take(limit).ToList();
        var added = state.Added.Where(w => !Same(w, word)).ToList();
        added.Insert(0, word);
        return new State(words, Pruned(added, words));
    }

    /// <summary>
    /// What setup's word field takes: several words at once, split on commas
    /// ("Kharel, Postgres"), each trimmed, blanks dropped.
    /// </summary>
    public static List<string> Entries(string raw) =>
        raw.Split(',', StringSplitOptions.RemoveEmptyEntries).Select(Trimmed).OfType<string>().ToList();

    /// <summary>
    /// Adds each in turn, so the last one typed ends up on top, as if they
    /// had been added one by one.
    /// </summary>
    public static State AddingAll(IEnumerable<string> words, State state, int limit = Vocabulary.Limit) =>
        words.Aggregate(state, (current, word) => Adding(word, current, limit));

    /// <summary>Whether setup's word field holds anything to add.</summary>
    public static bool CanAdd(string draft) => Entries(draft).Count > 0;

    /// <summary>
    /// Setup's own list under its word field after adding <paramref name="entries"/>:
    /// each word once, in the order typed, a word typed again moving to the end
    /// in its new spelling.
    /// </summary>
    public static List<string> ListedInSetup(IEnumerable<string> listed, IEnumerable<string> entries)
    {
        var list = listed.ToList();
        foreach (var word in entries)
        {
            list.RemoveAll(w => Same(w, word));
            list.Add(word);
        }
        return list;
    }

    public static State Removing(string word, State state)
    {
        var words = state.Words.Where(w => !Same(w, word)).ToList();
        return new State(words, Pruned(state.Added, words));
    }

    public static bool IsAddedByUser(string word, State state) => state.Added.Any(w => Same(w, word));

    public static string Source(string word, State state) => IsAddedByUser(word, state) ? AddedLabel : LearnedLabel;

    /// <summary>Only hand-added words still in the list, so the second key never outgrows the first.</summary>
    public static List<string> Pruned(IEnumerable<string> added, IReadOnlyList<string> words) =>
        added.Where(word => words.Any(w => Same(w, word))).ToList();
}
