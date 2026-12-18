namespace Talkflow.Core;

/// <summary>
/// The Home page's year calendar (ActivityGrid.swift): the 12 months ending
/// with this one, a block per month with its days under the weekday columns,
/// so a day's place is a date you can read. Pure values, so the tests can
/// check it without drawing anything. Dates are local calendar days.
/// </summary>
public static class ActivityGrid
{
    /// <summary>Between month blocks, both directions.</summary>
    public const double BlockGap = 20;
    /// <summary>The gap between tiles, as a share of the tile.</summary>
    public const double GapRatio = 0.18;
    public const double MinCell = 16;
    public const double MaxCell = 26;
    public const double MonthLabelHeight = 20;
    /// <summary>The corner radius, as a share of the tile.</summary>
    public const double RadiusRatio = 0.2;
    /// <summary>The card's side padding.</summary>
    public const double CardPadding = 20;

    /// <summary>Brand opacity for levels 1...4; level 0 is a faint ink.</summary>
    public static readonly IReadOnlyList<double> LevelOpacity = new[] { 0.35, 0.55, 0.78, 1.0 };

    /// <summary>The first day of each of the 12 months ending with today's, oldest first.</summary>
    public static List<DateTime> Months(DateTime today)
    {
        var thisMonth = new DateTime(today.Year, today.Month, 1);
        return Enumerable.Range(0, 12).Reverse().Select(back => thisMonth.AddMonths(-back)).ToList();
    }

    /// <summary>
    /// How many days of data the calendar needs: the first day of the first
    /// month up to today, both included.
    /// </summary>
    public static int DayCount(DateTime today) => (today.Date - Months(today)[0]).Days + 1;

    /// <summary>How many blocks fit a row of <paramref name="width"/>, and the tile side that fills it.</summary>
    public static (int PerRow, double Cell) BlocksPerRow(double width)
    {
        double Cell(int k)
        {
            double blockW = (width - (k - 1) * BlockGap) / k;
            return blockW / (7 + 6 * GapRatio);
        }
        int perRow = new[] { 4, 3, 2 }.FirstOrDefault(k => Cell(k) >= MinCell, 2);
        return (perRow, Math.Min(Cell(perRow), MaxCell));
    }

    /// <summary>
    /// The 42 slots of a month's block (6 weeks of 7), starting on <paramref name="firstDay"/>:
    /// the month's days in place, null where the slot is another month's.
    /// </summary>
    public static DateTime?[] Slots(DateTime month, DayOfWeek firstDay)
    {
        var start = new DateTime(month.Year, month.Month, 1);
        int count = DateTime.DaysInMonth(start.Year, start.Month);
        int lead = ((int)start.DayOfWeek - (int)firstDay + 7) % 7;
        var slots = new DateTime?[42];
        for (int slot = 0; slot < 42; slot++)
        {
            int day = slot - lead;
            slots[slot] = day >= 0 && day < count ? start.AddDays(day) : null;
        }
        return slots;
    }

    public static double BlockWidth(double cell) => 7 * cell + 6 * cell * GapRatio;
    public static double BlockHeight(double cell) => MonthLabelHeight + 6 * cell + 5 * cell * GapRatio;

    /// <summary>The height the 12 blocks need at <paramref name="width"/>.</summary>
    public static double Height(double width)
    {
        var (perRow, cell) = BlocksPerRow(width);
        int rows = (12 + perRow - 1) / perRow;
        return rows * BlockHeight(cell) + (rows - 1) * BlockGap;
    }

    /// <summary>0 for no words, else four steps relative to the busiest day shown.</summary>
    public static int Level(long words, long peak)
    {
        if (words <= 0) return 0;
        double share = (double)words / Math.Max(peak, 1);
        return Math.Min(4, (int)Math.Ceiling(share * 4));
    }

    /// <summary>
    /// A level per day, in order. Days with no entry, including every day
    /// before the first use, are level 0. <paramref name="words"/> is keyed by the day's date (midnight).
    /// </summary>
    public static List<int> Levels(IReadOnlyList<DateTime> days, IReadOnlyDictionary<DateTime, long> words)
    {
        long peak = 1;
        foreach (var day in days) peak = Math.Max(peak, words.GetValueOrDefault(day));
        return days.Select(day => Level(words.GetValueOrDefault(day), peak)).ToList();
    }

    /// <summary>One drawn day: its block (month) and slot in it, and its level.</summary>
    public readonly record struct CalendarDay(int Block, int Slot, DateTime Date, long Words, int Level);

    /// <summary>
    /// What HomePage.swift's calendar draws: every day of the 12 months up to
    /// today, in order, with its words and level. <paramref name="days"/> is the
    /// stats' days (StatsStore.ChartDays); days after today are not shown.
    /// </summary>
    public static List<CalendarDay> CalendarDays(IEnumerable<(DateTime Date, long Words)> days, DateTime today, DayOfWeek firstDay)
    {
        var end = today.Date;
        var words = new Dictionary<DateTime, long>();
        foreach (var d in days) words[d.Date.Date] = words.GetValueOrDefault(d.Date.Date) + d.Words;
        var months = Months(today);
        var placed = new List<(int Block, int Slot, DateTime Date)>();
        for (int block = 0; block < months.Count; block++)
        {
            var slots = Slots(months[block], firstDay);
            for (int slot = 0; slot < slots.Length; slot++)
                if (slots[slot] is { } date && date <= end) placed.Add((block, slot, date));
        }
        var levels = Levels(placed.Select(p => p.Date).ToList(), words);
        return placed.Select((p, i) => new CalendarDay(p.Block, p.Slot, p.Date, words.GetValueOrDefault(p.Date), levels[i])).ToList();
    }
}
