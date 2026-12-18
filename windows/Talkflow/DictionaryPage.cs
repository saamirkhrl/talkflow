using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Talkflow.Core;
using Talkflow.Core.Text;

namespace Talkflow;

/// <summary>Dictionary (DictionaryPage.swift): the words talkflow is told to spell your way.</summary>
sealed partial class DashboardWindow
{
    /// <summary>What is typed in "Add a word" survives a rebuild of the page.</summary>
    string _wordDraft = "";
    bool _focusWordField;

    WordList.State WordState() => new(_app.Settings.LearnedWords, _app.Settings.DictionaryAddedWords);

    void SaveWords(WordList.State state)
    {
        _app.Settings.LearnedWords = state.Words.ToList();
        _app.Settings.DictionaryAddedWords = state.Added.ToList();
    }

    FrameworkElement BuildDictionary(bool scrolls)
    {
        var state = WordState();
        var content = VStack(24, PageTitle("Dictionary"), AddRow(), WordsCard(state));
        return Ui.Page(content, 760, scrolls);
    }

    UIElement AddRow()
    {
        var (host, box) = Ui.InputField("A name, product or term", 36);
        System.Windows.Automation.AutomationProperties.SetName(box, "Add a word");
        box.Text = _wordDraft;
        var add = Ui.PrimaryButton("Add", AddWord, 36);
        add.IsEnabled = WordList.Trimmed(_wordDraft) is not null;
        box.TextChanged += (_, _) =>
        {
            _wordDraft = box.Text;
            add.IsEnabled = WordList.Trimmed(_wordDraft) is not null;
        };
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            AddWord();
            e.Handled = true;
        };
        if (_focusWordField && !_snapshot)
        {
            _focusWordField = false;
            box.Loaded += (_, _) => box.Focus();
        }

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = VStack(6, Ui.Text("Add a word", 12, Ui.Muted), host);
        grid.Children.Add(left);
        add.VerticalAlignment = VerticalAlignment.Bottom;
        add.Margin = new Thickness(10, 0, 0, 0);
        Grid.SetColumn(add, 1);
        grid.Children.Add(add);
        return grid;
    }

    void AddWord()
    {
        if (WordList.Trimmed(_wordDraft) is null) return;
        SaveWords(WordList.Adding(_wordDraft, WordState()));
        _wordDraft = "";
        _focusWordField = true;
        RebuildPage();
    }

    void RemoveWord(string word)
    {
        SaveWords(WordList.Removing(word, WordState()));
        RebuildPage();
    }

    UIElement WordsCard(WordList.State state)
    {
        if (state.Words.Count == 0)
            return Ui.Card(Ui.Text("No words yet. Words you fix after a dictation show up here.", 14, Ui.Muted), new Thickness(18, 16, 18, 16));

        var rows = new StackPanel();
        foreach (var word in state.Words)
        {
            var label = new TextBlock { TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
            label.Inlines.Add(new System.Windows.Documents.Run(word) { FontSize = 14, FontWeight = FontWeights.Medium, Foreground = Ui.Ink });
            label.Inlines.Add(new System.Windows.Documents.Run("  ") { FontSize = 12 });
            label.Inlines.Add(new System.Windows.Documents.Run(WordList.Source(word, state)) { FontSize = 12, Foreground = Ui.Muted });
            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.Children.Add(label);
            var remove = Ui.IconButton("\uE711", $"Remove {word}", () => RemoveWord(word));
            Grid.SetColumn(remove, 1);
            grid.Children.Add(remove);
            rows.Children.Add(new Border { Child = grid, Padding = new Thickness(18, 4, 8, 4) });
            rows.Children.Add(Ui.RowDivider());
        }
        int n = state.Words.Count;
        string count = n == 1 ? "1 word" : $"{n.ToString("N0", CultureInfo.CurrentCulture)} words";
        if (n >= Vocabulary.Limit) count += ", the most talkflow keeps. Adding one removes the oldest.";
        rows.Children.Add(new Border { Child = Ui.Text(count, 12, Ui.Muted), Padding = new Thickness(18, 12, 18, 12) });
        return Ui.Card(rows);
    }
}
