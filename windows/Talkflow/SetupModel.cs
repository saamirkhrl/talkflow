using Talkflow.Core;

namespace Talkflow;

/// <summary>The setup flow's steps, in order (Onboarding.swift).</summary>
enum SetupStep { Welcome, Microphone, Engine, TryIt, Done }

enum DotMark { Done, Current, Pending }

enum TryItPhase { NoShortcut, Waiting, Listening, Writing, Success, NothingArrived, Hint }

/// <summary>The flow's decisions, free of WPF.</summary>
static class SetupSteps
{
    public const double AdvanceDelaySeconds = 0.7, HintAfter = 20, NothingAfter = 8;

    public static readonly SetupStep[] Dots = { SetupStep.Welcome, SetupStep.Microphone, SetupStep.TryIt, SetupStep.Done };

    public static SetupStep DotOf(SetupStep s) => s == SetupStep.Engine ? SetupStep.TryIt : s;

    public static bool IsDone(SetupStep s, bool micOk, bool engineReady) =>
        s == SetupStep.Microphone ? micOk : s == SetupStep.Engine ? engineReady : false;

    public static SetupStep NextNeeded(SetupStep after, bool micOk, bool engineReady)
    {
        var c = after == SetupStep.Done ? SetupStep.Done : after + 1;
        while (c < SetupStep.Done && IsDone(c, micOk, engineReady)) c++;
        return c;
    }

    public static SetupStep? PreviousShown(SetupStep before, bool micOk, bool engineReady, bool firstRun)
    {
        for (var c = before - 1; c >= SetupStep.Welcome; c--)
        {
            if (c == SetupStep.Welcome) return firstRun ? SetupStep.Welcome : null;
            if (!IsDone(c, micOk, engineReady)) return c;
        }
        return null;
    }

    public static SetupStep Initial(bool firstRun, bool micOk, bool engineReady) =>
        firstRun ? SetupStep.Welcome : !micOk ? SetupStep.Microphone : !engineReady ? SetupStep.Engine : SetupStep.TryIt;

    public static bool CanContinue(SetupStep s, bool micOk, bool engineReady) =>
        s == SetupStep.Microphone ? micOk : s == SetupStep.Engine ? engineReady : true;

    public static DotMark Mark(SetupStep dot, SetupStep current, bool micOk) =>
        dot == DotOf(current) ? DotMark.Current
        : dot == SetupStep.Microphone ? (micOk ? DotMark.Done : DotMark.Pending)
        : dot < DotOf(current) ? DotMark.Done : DotMark.Pending;

    public static bool Arrived(string? baseline, string practice)
    {
        if (baseline is null) return false;
        var now = practice.Trim();
        var before = baseline.Trim();
        return now.Length > 0 && now != before && now.Length > before.Length;
    }

    public static TryItPhase Phase(bool shortcutInstalled, bool keyDown, bool succeeded, bool pressed, double? sinceRelease, double sinceShown) =>
        !shortcutInstalled ? TryItPhase.NoShortcut
        : keyDown ? TryItPhase.Listening
        : succeeded ? TryItPhase.Success
        : pressed ? (sinceRelease is { } r && r >= NothingAfter ? TryItPhase.NothingArrived : TryItPhase.Writing)
        : sinceShown >= HintAfter ? TryItPhase.Hint : TryItPhase.Waiting;
}

/// <summary>Everything the setup window draws from the outside world; live and staged drawing share it.</summary>
sealed record SetupInputs(Microphone.State Mic, SpeechPhase Speech, long Written, long? Total, double? BytesPerSecond,
    string? DownloadError, string? EngineError, bool ShortcutInstalled);

/// <summary>The Try it step's moving parts, staged for a still image or read from the live window.</summary>
sealed record StagedTryIt(bool KeyDown, bool Pressed, double? SinceRelease, double SinceShown, bool Succeeded, string Practice);
