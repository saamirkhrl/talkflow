using System.Text.Json.Nodes;
using Xunit;

namespace Talkflow.Core.Tests;

/// <summary>The shared settings the Mac added since Windows was last synced: doubleTapHandsFree, windowLook, dictionaryAddedWords.</summary>
public class SharedSettingsTests
{
    [Fact]
    public void TheHandsFreeAndWindowLookSettings()
    {
        var dir = Path.Combine(Path.GetTempPath(), "talkflow-handsfree-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var path = Path.Combine(dir, "settings.json");
            var settings = new SettingsStore(path);
            Assert.True(settings.DoubleTapHandsFree); // on by default, as on the Mac
            Assert.Null(settings.WindowLook); // follows the system until chosen

            settings.BackUp();
            var json = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
            Assert.True((bool)json["doubleTapHandsFree"]!);
            Assert.False(json.ContainsKey("windowLook")); // never written as a default, as on the Mac

            settings.DoubleTapHandsFree = false;
            settings.WindowLook = WindowLook.Dark;
            json = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
            Assert.False((bool)json["doubleTapHandsFree"]!);
            Assert.Equal("dark", (string)json["windowLook"]!);
            var reread = new SettingsStore(path);
            Assert.False(reread.DoubleTapHandsFree);
            Assert.Equal(WindowLook.Dark, reread.WindowLook);

            settings.WindowLook = WindowLook.Light;
            Assert.Equal("light", (string)JsonNode.Parse(File.ReadAllText(path))!["windowLook"]!);
            settings.WindowLook = null;
            Assert.False(JsonNode.Parse(File.ReadAllText(path))!.AsObject().ContainsKey("windowLook"));
            Assert.Null(new SettingsStore(path).WindowLook);

            // What the Mac writes: NSNumber bools as 0/1, and an unknown look follows the system.
            File.WriteAllText(path, """{ "doubleTapHandsFree" : 0, "windowLook" : "sepia", "meetingWidget" : true }""");
            reread = new SettingsStore(path);
            Assert.False(reread.DoubleTapHandsFree);
            Assert.Null(reread.WindowLook);
            reread.BackUp();
            json = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
            Assert.True((bool)json["meetingWidget"]!); // a Mac-only key survives untouched
            Assert.Equal("sepia", (string)json["windowLook"]!); // read as "system", never rewritten
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public void TheDictionaryAddedWords()
    {
        var dir = Path.Combine(Path.GetTempPath(), "talkflow-added-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var path = Path.Combine(dir, "settings.json");
            // As the Mac writes it: the added words are also learned words.
            File.WriteAllText(path, """{ "learnedWords" : ["Siobhan", "Kubernetes"], "dictionaryAddedWords" : ["Kubernetes"] }""");
            var settings = new SettingsStore(path);
            Assert.Equal(new[] { "Kubernetes" }, settings.DictionaryAddedWords);
            Assert.Equal(new[] { "Siobhan", "Kubernetes" }, settings.LearnedWords);

            settings.DictionaryAddedWords = new List<string> { "talkflow", "Kubernetes" };
            var reread = new SettingsStore(path);
            Assert.Equal(new[] { "talkflow", "Kubernetes" }, reread.DictionaryAddedWords);
            Assert.Equal(new[] { "Siobhan", "Kubernetes" }, reread.LearnedWords); // untouched

            // A fresh file gets an empty list, like learnedWords; a wrong type reads as empty.
            File.Delete(path);
            var fresh = new SettingsStore(path);
            Assert.Empty(fresh.DictionaryAddedWords);
            fresh.BackUp();
            Assert.Empty(JsonNode.Parse(File.ReadAllText(path))!["dictionaryAddedWords"]!.AsArray());
            File.WriteAllText(path, """{ "dictionaryAddedWords" : "oops" }""");
            Assert.Empty(new SettingsStore(path).DictionaryAddedWords);
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }
}
