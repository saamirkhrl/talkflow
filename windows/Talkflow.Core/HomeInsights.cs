using System.Globalization;

namespace Talkflow.Core;

/// <summary>
/// The words Home says about your numbers: a usual day, and a milestone line
/// (HomeInsights.swift), plus the small sums and labels HomePage.swift makes
/// from the stats. Pure values, so the tests can check them.
/// </summary>
public static class HomeInsights
{
    /// <summary>
    /// The median words of the days with words among the 30 calendar days
    /// before <paramref name="today"/> (today excluded); null with fewer than 3 such days.
    /// </summary>
    public static long? Usual(IEnumerable<(DateTime Date, long Words)> days, DateTime today)
    {
        var end = today.Date;
        var counts = days
            .Where(d => d.Words > 0)
            .Where(d => (end - d.Date.Date).Days is >= 1 and <= 30)
            .Select(d => d.Words)
            .OrderBy(w => w)
            .ToList();
        if (counts.Count < 3) return null;
        int mid = counts.Count / 2;
        return counts.Count % 2 == 1 ? counts[mid] : (counts[mid - 1] + counts[mid]) / 2;
    }

    /// <summary>Today against a usual day; null when there is no usual day to compare to.</summary>
    public static double? TodayRatio(long today, long? usual)
    {
        if (usual is not { } u || u == 0) return null;
        return (double)today / u;
    }

    /// <summary>
    /// One line under the total, picked by <paramref name="day"/> from what holds for <paramref name="total"/>:
    /// the next round number, a number of novels, a number of pages.
    /// </summary>
    public static string? Milestone(long total, long day)
    {
        if (total <= 0) return null;
        var candidates = new List<string>();
        long step = total < 10_000 ? 1_000 : total < 100_000 ? 10_000 : total < 1_000_000 ? 25_000 : 100_000;
        long next = (total / step + 1) * step;
        candidates.Add($"{Grouped(next - total)} words to {Grouped(next)}.");
        if (total >= 45_000)
        {
            double n = Math.Round((double)total / 90_000 * 10, MidpointRounding.AwayFromZero) / 10;
            if (n == 1)
            {
                candidates.Add("That's about 1 novel.");
            }
            else
            {
                var text = n.ToString("F1", CultureInfo.InvariantCulture);
                if (text.EndsWith(".0", StringComparison.Ordinal)) text = text[..^2];
                candidates.Add($"That's about {text} novels.");
            }
        }
        if (total >= 500)
        {
            long pages = (long)Math.Round((double)total / 500, MidpointRounding.AwayFromZero);
            candidates.Add($"About {Grouped(pages)} pages, typed for you.");
        }
        int count = candidates.Count;
        return candidates[(int)(((day % count) + count) % count)];
    }

    /// <summary>Days since 1970-01-01; stable within a day.</summary>
    public static long DayNumber(DateTime date) => (date.Date - new DateTime(1970, 1, 1)).Days;

    /// <summary>113507 -> "113,507", whatever the user's locale.</summary>
    public static string Grouped(long value)
    {
        var digits = Math.Abs(value).ToString(CultureInfo.InvariantCulture);
        var reversed = new System.Text.StringBuilder();
        for (int i = 0; i < digits.Length; i++)
        {
            if (i > 0 && i % 3 == 0) reversed.Append(',');
            reversed.Append(digits[digits.Length - 1 - i]);
        }
        var chars = reversed.ToString().ToCharArray();
        Array.Reverse(chars);
        return (value < 0 ? "-" : "") + new string(chars);
    }

    // MARK: - What HomePage.swift works out from the numbers

    /// <summary>The ring's label: today as a whole percent of a usual day.</summary>
    public static int Percent(double ratio) => (int)Math.Round(ratio * 100, MidpointRounding.AwayFromZero);

    /// <summary>Under the ring.</summary>
    public static string UsualDayLine(long usual) => $"Usual day: {Grouped(usual)} words";

    /// <summary>In place of the ring until there are enough days to know what usual is.</summary>
    public const string NoUsualYet = "Your usual shows after a few days.";

    /// <summary>The streak tile's unit.</summary>
    public static string StreakUnit(int streak) => streak == 1 ? "day" : "days";

    /// <summary>A bar of the last 30 days: at least 3 tall, else its share of the busiest day.</summary>
    public static double BarHeight(long words, long peak, double chartHeight = 120) =>
        words > 0 ? Math.Max(3, (double)words / Math.Max(peak, 1) * chartHeight) : 3;

    /// <summary>A day's tooltip: "Today, Oct 3: 1,204 words".</summary>
    public static string WordsLine(DateTime date, long count, DateTime today, CultureInfo? culture = null)
    {
        var c = culture ?? CultureInfo.CurrentCulture;
        return $"{DayName(date, today, c)}: {count.ToString("N0", c)} {(count == 1 ? "word" : "words")}";
    }

    /// <summary>"Today, Oct 3", "Yesterday, Oct 2", else "Thu, Oct 1".</summary>
    public static string DayName(DateTime date, DateTime today, CultureInfo? culture = null)
    {
        var c = culture ?? CultureInfo.CurrentCulture;
        var monthDay = date.ToString("MMM d", c);
        if (date.Date == today.Date) return $"Today, {monthDay}";
        if (date.Date == today.Date.AddDays(-1)) return $"Yesterday, {monthDay}";
        return date.ToString("ddd", c) + ", " + monthDay;
    }

    /// <summary>A month block's label: with the year on the first block and on January.</summary>
    public static string MonthLabel(DateTime month, bool withYear, CultureInfo? culture = null) =>
        month.ToString(withYear ? "MMM yyyy" : "MMM", culture ?? CultureInfo.CurrentCulture);
}
