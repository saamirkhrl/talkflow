using System.Globalization;
using Xunit;

namespace Talkflow.Core.Tests;

/// <summary>StreamSelfTest.runActivityGridCases and runHomeInsightsCases, plus the sums HomePage.swift makes.</summary>
public class HomeTests : IDisposable
{
    readonly string _dir = Path.Combine(Path.GetTempPath(), "talkflow-home-tests-" + Guid.NewGuid().ToString("N"));

    public void Dispose()
    {
        if (Directory.Exists(_dir)) Directory.Delete(_dir, recursive: true);
    }

    // Saturday 28 Nov 2026, midday.
    static readonly DateTime Today = new(2026, 11, 28, 12, 0, 0);

    // MARK: - Activity grid

    [Fact]
    public void TwelveMonthsEndingThisMonth()
    {
        var months = ActivityGrid.Months(Today);
        Assert.Equal(12, months.Count);
        Assert.Equal(new DateTime(2025, 12, 1), months[0]);
        Assert.Equal(new DateTime(2026, 11, 1), months[^1]);
        Assert.Equal(363, ActivityGrid.DayCount(Today));
    }

    [Theory]
    [InlineData(840, 4, 24.13)]
    [InlineData(552, 3, 21.12)]
    [InlineData(300, 2, 17.33)]
    [InlineData(200, 2, 11.14)]
    [InlineData(2000, 4, 26)]
    public void BlocksFillTheWidth(double width, int perRow, double cell)
    {
        var got = ActivityGrid.BlocksPerRow(width);
        Assert.Equal(perRow, got.PerRow);
        Assert.True(Math.Abs(got.Cell - cell) <= 0.05, $"{got.Cell}");
    }

    [Theory]
    [InlineData(DayOfWeek.Sunday, 0)]
    [InlineData(DayOfWeek.Monday, 6)]
    public void AMonthBlockHasItsDaysFromTheRightWeekday(DayOfWeek firstDay, int column)
    {
        var slots = ActivityGrid.Slots(new DateTime(2026, 11, 1), firstDay);
        var days = slots.OfType<DateTime>().ToList();
        Assert.Equal(42, slots.Length);
        Assert.Equal(30, days.Count);
        // 1 Nov 2026 is a Sunday.
        Assert.Equal(column, Array.FindIndex(slots, s => s is not null));
        Assert.Equal(new DateTime(2026, 11, 1), days[0]);
        Assert.Equal(new DateTime(2026, 11, 30), days[^1]);
        Assert.Equal(29, ActivityGrid.Slots(new DateTime(2028, 2, 1), DayOfWeek.Sunday).OfType<DateTime>().Count());
    }

    [Fact]
    public void HeightIsRowsOfBlocksWithAGap()
    {
        var wide = ActivityGrid.BlocksPerRow(840);
        double rows3 = 3 * ActivityGrid.BlockHeight(wide.Cell) + 2 * ActivityGrid.BlockGap;
        Assert.True(Math.Abs(ActivityGrid.Height(840) - rows3) < 0.01);
    }

    [Fact]
    public void TheLevelsRule()
    {
        var year = ActivityGrid.Months(Today)
            .SelectMany(m => ActivityGrid.Slots(m, DayOfWeek.Sunday)).OfType<DateTime>()
            .Where(d => d <= Today.Date).ToList();
        Assert.Equal(363, year.Count);
        var empty = ActivityGrid.Levels(year, new Dictionary<DateTime, long>());
        Assert.Equal(year.Count, empty.Count);
        Assert.All(empty, level => Assert.Equal(0, level));
        var firstDay = ActivityGrid.Levels(year, new Dictionary<DateTime, long> { [Today.Date] = 40 });
        Assert.Equal(4, firstDay[^1]);
        Assert.All(firstDay.Take(firstDay.Count - 1), level => Assert.Equal(0, level));
        Assert.Equal(1, ActivityGrid.Level(1, 100));
        Assert.Equal(3, ActivityGrid.Level(51, 100));
        Assert.Equal(new[] { 0.35, 0.55, 0.78, 1.0 }, ActivityGrid.LevelOpacity);
    }

    [Fact]
    public void TheCalendarShowsEveryDayUpToTodayWithItsWords()
    {
        var days = Enumerable.Range(0, 363).Reverse().Select(ago => (Today.Date.AddDays(-ago), ago == 0 ? 40L : ago == 1 ? 10L : 0L));
        var shown = ActivityGrid.CalendarDays(days, Today, DayOfWeek.Sunday);
        Assert.Equal(363, shown.Count);
        Assert.Equal(new DateTime(2025, 12, 1), shown[0].Date);
        Assert.Equal(0, shown[0].Block);
        var last = shown[^1];
        Assert.Equal((Today.Date, 40L, 4, 11), (last.Date, last.Words, last.Level, last.Block));
        // 1 Nov 2026 is a Sunday, so 28 Nov (a Saturday) is the last column of the fourth week.
        Assert.Equal(3 * 7 + 6, last.Slot);
        Assert.Equal((10L, 1), (shown[^2].Words, shown[^2].Level));
    }

    [Fact]
    public void StatsGiveTheCalendarItsDays()
    {
        var stats = new StatsStore(Path.Combine(_dir, "stats.json"), () => Today);
        stats.RecordSession("one two three", 2);
        var days = stats.ChartDays();
        Assert.Equal(363, days.Count);
        Assert.Equal(new DateTime(2025, 12, 1), days[0].Date);
        Assert.Equal((Today.Date, 3L), days[^1]);
    }

    // MARK: - Insights

    static long? Usual(long[] words, long todayWords = 0, (int Ago, long Words)[]? extra = null)
    {
        var days = words.Select((w, i) => (Today.AddDays(-(i + 1)), w)).ToList();
        days.Add((Today, todayWords));
        foreach (var (ago, w) in extra ?? Array.Empty<(int, long)>()) days.Add((Today.AddDays(-ago), w));
        return HomeInsights.Usual(days, Today);
    }

    [Fact]
    public void UsualDay()
    {
        Assert.Equal(200, Usual(new long[] { 0, 0, 100, 200, 300 }));
        Assert.Equal(250, Usual(new long[] { 100, 200, 300, 400 }));
        Assert.Null(Usual(new long[] { 0, 0, 100, 200 }));
        Assert.Equal(20, Usual(new long[] { 10, 20, 30 }, todayWords: 5000));
        Assert.Null(Usual(new long[] { 100, 200 }, extra: new[] { (31, 900L) }));
        Assert.Equal(200, Usual(new long[] { 100, 200 }, extra: new[] { (30, 300L) }));
    }

    [Fact]
    public void TodayRatio()
    {
        Assert.Equal(0.25, HomeInsights.TodayRatio(50, 200));
        Assert.Equal(1.5, HomeInsights.TodayRatio(300, 200));
        Assert.Null(HomeInsights.TodayRatio(10, null));
        Assert.Null(HomeInsights.TodayRatio(10, 0));
    }

    [Fact]
    public void Milestone()
    {
        Assert.Null(HomeInsights.Milestone(0, 3));
        Assert.Equal("11,493 words to 125,000.", HomeInsights.Milestone(113_507, 0));
        Assert.Equal("That's about 1.3 novels.", HomeInsights.Milestone(113_507, 1));
        Assert.Equal("About 227 pages, typed for you.", HomeInsights.Milestone(113_507, 5));
        Assert.Equal("100 words to 1,000.", HomeInsights.Milestone(900, 0));
        Assert.Equal("About 2 pages, typed for you.", HomeInsights.Milestone(900, 1));
        Assert.Equal("That's about 1 novel.", HomeInsights.Milestone(90_000, 1));
        Assert.Equal("10,000 words to 100,000.", HomeInsights.Milestone(90_000, 0));
        Assert.Equal("600 words to 1,000.", HomeInsights.Milestone(400, 0));
        Assert.Equal("600 words to 1,000.", HomeInsights.Milestone(400, 7));
        // A day before 1970 still picks a line.
        Assert.NotNull(HomeInsights.Milestone(113_507, -4));
    }

    [Fact]
    public void GroupingAndDayNumber()
    {
        Assert.Equal("113,507", HomeInsights.Grouped(113_507));
        Assert.Equal("-1,000", HomeInsights.Grouped(-1000));
        Assert.Equal("999", HomeInsights.Grouped(999));
        Assert.Equal(0, HomeInsights.DayNumber(new DateTime(1970, 1, 1, 23, 0, 0)));
        Assert.Equal(20_785, HomeInsights.DayNumber(Today));
    }

    [Fact]
    public void WhatHomeSays()
    {
        var us = CultureInfo.GetCultureInfo("en-US");
        Assert.Equal(25, HomeInsights.Percent(0.25));
        Assert.Equal(150, HomeInsights.Percent(1.5));
        Assert.Equal("Usual day: 1,250 words", HomeInsights.UsualDayLine(1250));
        Assert.Equal("Your usual shows after a few days.", HomeInsights.NoUsualYet);
        Assert.Equal("day", HomeInsights.StreakUnit(1));
        Assert.Equal("days", HomeInsights.StreakUnit(0));
        Assert.Equal("Today, Nov 28: 1,204 words", HomeInsights.WordsLine(Today.Date, 1204, Today, us));
        Assert.Equal("Yesterday, Nov 27: 1 word", HomeInsights.WordsLine(Today.Date.AddDays(-1), 1, Today, us));
        Assert.Equal("Thu, Nov 26: 0 words", HomeInsights.WordsLine(Today.Date.AddDays(-2), 0, Today, us));
        Assert.Equal("Dec 2025", HomeInsights.MonthLabel(new DateTime(2025, 12, 1), true, us));
        Assert.Equal("Feb", HomeInsights.MonthLabel(new DateTime(2026, 2, 1), false, us));
        Assert.Equal(3, HomeInsights.BarHeight(0, 100));
        Assert.Equal(3, HomeInsights.BarHeight(1, 1000));
        Assert.Equal(60, HomeInsights.BarHeight(50, 100));
        Assert.Equal(new[] { ("14", "h"), ("39", "min") }, StatsStore.TimeSavedParts(879));
    }
}
