using System.Text;

namespace Talkflow.Core.Text;

/// <summary>
/// Decides how much of a still-changing transcript is safe to put on screen
/// (StreamCommit.swift, LocalAgreement-2): a word is committed once two
/// consecutive transcripts agree on it, and once committed it is never taken
/// back, so a live update can only append.
/// </summary>
public sealed class StreamCommit
{
    public readonly record struct Token(string Leading, string Word);

    /// <summary>Exactly what has been handed to the screen. Only ever grows, at the end.</summary>
    public string Committed { get; private set; } = "";

    List<Token> _previous = new();
    int _committedWords;

    public void Reset()
    {
        Committed = "";
        _previous = new List<Token>();
        _committedWords = 0;
    }

    /// <summary>
    /// Feeds one transcript. Returns the full text that should now be on
    /// screen, or null when nothing new is stable enough.
    ///
    /// The transcript must cover the same text every time. Agreement is
    /// positional, so a transcript that starts later would shift every word
    /// index against what is already committed. After a settle the front of
    /// the hypothesis is replaced; the caller then calls <see cref="Rebase"/>
    /// before advancing.
    /// </summary>
    public string? Advance(string hypothesis)
    {
        var current = Tokenize(hypothesis);
        try
        {
            if (current.Count == 0) return null;

            int agreed = 0;
            while (agreed < current.Count && agreed < _previous.Count && current[agreed] == _previous[agreed]) agreed++;

            // The last agreed word is held back until another word sits behind it.
            int stable = Math.Min(agreed, current.Count - 1);
            if (stable <= _committedWords) return null;

            var sb = new StringBuilder(Committed);
            for (int i = _committedWords; i < stable; i++) sb.Append(current[i].Leading).Append(current[i].Word);
            Committed = sb.ToString();
            _committedWords = stable;
            return Committed;
        }
        finally
        {
            _previous = current;
        }
    }

    /// <summary>
    /// Lowercased, with everything that is not a letter or digit removed; a word that is all
    /// punctuation keeps its lowercased self.
    /// </summary>
    static string Norm(string word)
    {
        var lower = Chars.Lower(word);
        var kept = string.Concat(Chars.Graphemes(lower).Where(c => Chars.IsLetter(c) || Chars.IsNumber(c)));
        return kept.Length == 0 ? lower : kept;
    }

    /// <summary>
    /// Re-anchors the commit point after a settle.
    ///
    /// A settle replaces the front of the hypothesis with the settle request's own text. If whisper
    /// split or merged a word there, the positional committed-word count no longer points at the end of
    /// what is on screen, and the next commit would repeat or skip words. This finds where the
    /// committed text ends in <paramref name="hypothesis"/> by content. <see cref="Committed"/> (the screen) is never changed.
    ///
    /// Returns true when it found where the committed text ends; false means try again with the
    /// next hypothesis (nothing should be committed until it returns true). <paramref name="force"/> accepts the
    /// best alignment even when it is not confirmed.
    /// </summary>
    public bool Rebase(string hypothesis, bool force = false)
    {
        var current = Tokenize(hypothesis);
        _previous = current;

        var c = Tokenize(Committed).Select(t => Norm(t.Word)).ToList();
        var h = current.Select(t => Norm(t.Word)).ToList();
        if (c.Count == 0) { _committedWords = 0; return true; }

        int p = 0;
        while (p < c.Count && p < h.Count && c[p] == h[p]) p++;
        if (p == c.Count) { _committedWords = p; return true; }

        // A bound on the work: a committed tail this long means something is badly off.
        if (c.Count - p > 400)
        {
            _committedWords = Math.Min(c.Count, h.Count);
            return force;
        }

        var cc = c.Skip(p).ToList();
        var hh = h.Skip(p).Take(Math.Max(0, Math.Min(h.Count, p + cc.Count + 40) - p)).ToList();
        int rows = cc.Count, cols = hh.Count;
        var d = new int[rows + 1, cols + 1];
        for (int i = 0; i <= rows; i++) d[i, 0] = i;
        for (int j = 0; j <= cols; j++) d[0, j] = j;
        for (int i = 1; i <= rows; i++)
        {
            for (int j = 1; j <= cols; j++)
            {
                int best = Math.Min(Math.Min(d[i - 1, j] + 1, d[i, j - 1] + 1), d[i - 1, j - 1] + (cc[i - 1] == hh[j - 1] ? 0 : 1));
                // "to morrow" -> "tomorrow"
                if (i >= 2 && cc[i - 2] + cc[i - 1] == hh[j - 1]) best = Math.Min(best, d[i - 2, j - 1]);
                // "anytime" -> "any time"
                if (j >= 2 && cc[i - 1] == hh[j - 2] + hh[j - 1]) best = Math.Min(best, d[i - 1, j - 2]);
                d[i, j] = best;
            }
        }

        bool Anchored(int j)
        {
            if (j < 1) return false;
            if (hh[j - 1] == cc[rows - 1]) return true;
            if (rows >= 2 && cc[rows - 2] + cc[rows - 1] == hh[j - 1]) return true;
            if (j >= 2 && cc[rows - 1] == hh[j - 2] + hh[j - 1]) return true;
            return false;
        }

        int minimum = int.MaxValue;
        for (int j = 0; j <= cols; j++) minimum = Math.Min(minimum, d[rows, j]);
        var tied = Enumerable.Range(0, cols + 1).Where(j => d[rows, j] == minimum).ToList();
        int pick = tied.FirstOrDefault(Anchored, -1);
        int chosen = pick >= 0 ? pick : tied[0];
        if (pick >= 0 || force)
        {
            _committedWords = p + chosen;
            return true;
        }
        return false;
    }

    /// <summary>Words and the whitespace before each; whitespace after the last word is dropped.</summary>
    public static List<Token> Tokenize(string text)
    {
        var tokens = new List<Token>();
        var leading = new StringBuilder();
        var word = new StringBuilder();
        foreach (var character in Chars.Graphemes(text))
        {
            if (Chars.IsWhitespace(character))
            {
                if (word.Length > 0)
                {
                    tokens.Add(new Token(leading.ToString(), word.ToString()));
                    word.Clear();
                    leading.Clear();
                }
                leading.Append(character);
            }
            else
            {
                word.Append(character);
            }
        }
        if (word.Length > 0) tokens.Add(new Token(leading.ToString(), word.ToString()));
        return tokens;
    }
}
