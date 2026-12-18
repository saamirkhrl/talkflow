# End-to-end test of the installed Windows app, as a person would use it:
# install, start, hold Ctrl + Win while "speaking", let go, and check that the
# words were typed. Runs on a GitHub Windows runner (x64).
#
#   powershell -ExecutionPolicy Bypass -File windows\tests\e2e.ps1 `
#       -Installer dist\talkflow-windows-x64-setup.exe -Model ggml-tiny.en.bin -Wav jfk.wav -Out e2e-out
#
# A runner has no microphone, so the app plays the WAV in real time instead
# (TALKFLOW_TEST_AUDIO), and the shortcut is held with SendInput, which the
# app accepts only in this test (TALKFLOW_TEST_INJECTED_KEYS). See
# windows/Talkflow/TestHooks.cs.
#
# The dictations:
#   1. into Notepad (another app), letting go of Win first;
#      1b. hands-free: a double tap, the WAV "spoken" with the keys up, a tap
#          to finish; the text arrives and the pill goes;
#      1c. a tap just before a normal hold: the hold ends on release like any
#          other (hands-free goes on and off again), nothing keeps recording;
#   2. into talkflow's own setup window, the "Try it" box, letting go of Ctrl
#      first (talkflow reading and typing into its own window);
#   3. into Notepad again with "type while speaking" on;
#   4. with a microphone that never sends audio (see SilentHold);
#   5. with a microphone that sends nothing and then never finishes closing
#      (TALKFLOW_TEST_HANGING_MIC), followed by a normal dictation, which
#      must still arrive: one stuck device must not take the next hold down.
#   6. with a microphone that takes 700 ms to open and starts with 300 ms of
#      near-silence (TALKFLOW_TEST_SLOW_MIC): a 0.4 s hold must say the
#      microphone was still starting (not blame Sound settings, not reach the
#      engine), and a full dictation must show "Starting microphone...", lose
#      no words and trim the cold start.
#   7. a hold of near-silence (a WAV of +-1 sample values): the pill says
#      "Didn't catch that" and nothing reaches the engine.
#   8. a slow engine (TALKFLOW_TEST_SLOW_ENGINE) with the accurate final pass
#      on: the PC is called slow, live captions are off, the large model is
#      neither downloaded nor started, and a dictation still arrives.
#   9. the diagnostics zip has the speed, final-pass and hold-decision sections
#      and none of the dictated words.
# Each one checks that the text arrived, that talkflow's windows kept
# answering (a stuck UI thread does not answer WM_NULL), that the pill was on
# screen while the keys were held and gone afterwards, that no key was left
# held down, that letting go did not open Start, and that talkflow.log has no
# STALL line (UiWatchdog.cs).
#
# Written for Windows PowerShell 5.1, which has UI Automation built in.
param(
    [Parameter(Mandatory)] [string] $Installer,
    [Parameter(Mandatory)] [string] $Model,
    [Parameter(Mandatory)] [string] $Wav,
    [Parameter(Mandatory)] [string] $Out,
    [string] $Expect = 'ask not what your country'
)
$ErrorActionPreference = 'Stop'
$Out = [IO.Path]::GetFullPath($Out)
New-Item -ItemType Directory -Force $Out | Out-Null
Start-Transcript -Path (Join-Path $Out 'e2e.log') | Out-Null

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot 'E2eNative.cs') -ReferencedAssemblies System.Windows.Forms, System.Drawing
$UIA = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]

$app = Join-Path $env:LOCALAPPDATA 'Programs\talkflow'
$exe = Join-Path $app 'talkflow.exe'
$logs = Join-Path $env:LOCALAPPDATA 'talkflow\logs'
$appLog = Join-Path $logs 'talkflow.log'
$data = Join-Path $env:APPDATA 'talkflow'
$work = Join-Path $Out 'files'
New-Item -ItemType Directory -Force $work | Out-Null

$failures = New-Object System.Collections.Generic.List[string]
$script:notepadMisses = New-Object System.Collections.Generic.List[string]
$results = New-Object System.Collections.Generic.List[string]
function Say($text) { Write-Host ("[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $text) }
function Fail($text) { Say "FAIL: $text"; $failures.Add($text) }

function LogLines {
    if (Test-Path $appLog) { return @(Get-Content $appLog) } else { return @() }
}

# (The parameter is not called $condition: the scripts it runs use that name.)
function WaitFor([scriptblock] $until, [int] $seconds, [string] $what) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        if (& $until) { return $true }
        Start-Sleep -Milliseconds 250
    }
    Say "timed out after $seconds s waiting for $what"
    return $false
}

function Talkflow { Get-Process talkflow -ErrorAction SilentlyContinue | Select-Object -First 1 }

function StartTalkflow {
    $before = (LogLines | Where-Object { $_ -match 'speech engine ready|speech engine is not running' }).Count
    Start-Process -FilePath $exe -ArgumentList '--background' | Out-Null
    $ok = WaitFor { (LogLines | Where-Object { $_ -match 'speech engine ready|speech engine is not running' }).Count -gt $before } 180 'the speech engine'
    $line = LogLines | Where-Object { $_ -match 'speech engine ready|speech engine is not running' } | Select-Object -Last 1
    Say "talkflow: $line"
    if (-not $ok -or $line -notmatch 'speech engine ready') { throw "the speech engine did not start: $line" }
}

function StopTalkflow {
    Get-Process talkflow, whisper-server -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
}

# The text of the first edit control under a window: WM_GETTEXT first, which
# works for both Notepads, then UI Automation.
function ReadText($hwnd) {
    $direct = [E2e]::ChildText($hwnd)
    if ($null -ne $direct) { return $direct }
    $window = $UIA::FromHandle($hwnd)
    foreach ($type in [System.Windows.Automation.ControlType]::Document, [System.Windows.Automation.ControlType]::Edit) {
        $condition = New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, $type)
        $element = $window.FindFirst($Tree::Descendants, $condition)
        if ($null -eq $element) { continue }
        $pattern = $null
        if ($element.TryGetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern, [ref] $pattern)) {
            return $pattern.DocumentRange.GetText(-1)
        }
        if ($element.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref] $pattern)) {
            return $pattern.Current.Value
        }
    }
    return $null
}

# Windows 11 runners sometimes open a "Microsoft account" sign-in prompt
# (WWAHost) and then the Search flyout (SearchHost), before anything is
# pressed; either takes the foreground. The prompt is closed; shell flyouts
# (Search, Start) cannot be pushed behind with SetForegroundWindow, but close
# on Escape.
function CloseIntruders {
    $intruders = Get-Process WWAHost -ErrorAction SilentlyContinue
    if ($intruders) {
        Say "closing a sign-in prompt that holds the foreground (WWAHost, pid $($intruders.Id -join ', '))"
        $intruders | Stop-Process -Force
        Start-Sleep -Seconds 1
    }
    # The Arm runner can open a "WSL must be updated" prompt by itself, which
    # then takes the foreground in the middle of a dictation. It says "Press
    # ESC to cancel", so it gets Escape; killing wsl.exe instead left its
    # window up and Notepad then failed to open.
    for ($i = 0; $i -lt 3; $i++) {
        $prompt = [E2e]::FindWindow('wsl.exe')
        if ($prompt -eq [IntPtr]::Zero) { break }
        Say "cancelling a WSL prompt the runner opened: $([E2e]::Describe($prompt))"
        [void][E2e]::Focus($prompt)
        [void][E2e]::Press([E2e]::VK_ESCAPE, $false); [void][E2e]::Press([E2e]::VK_ESCAPE, $true)
        Start-Sleep -Seconds 2
    }
    for ($i = 0; $i -lt 5; $i++) {
        $front = [E2e]::GetForegroundWindow()
        $owner = Get-Process -Id ([E2e]::ProcessOf($front)) -ErrorAction SilentlyContinue
        if ($null -eq $owner -or $owner.ProcessName -notin 'SearchHost', 'SearchApp', 'StartMenuExperienceHost', 'ShellExperienceHost') { return }
        Say "closing a shell flyout that holds the foreground: $([E2e]::Describe($front))"
        [void][E2e]::Press([E2e]::VK_ESCAPE, $false); [void][E2e]::Press([E2e]::VK_ESCAPE, $true)
        Start-Sleep -Seconds 1
    }
}

function OverlayVisible($process) {
    foreach ($hwnd in [E2e]::VisibleWindows($process.Id)) {
        if ([E2e]::IsTopmostToolWindow($hwnd)) { return $true }
    }
    return $false
}

function OpenNotepad($name) {
    $file = Join-Path $work "$name.txt"
    Set-Content -Path $file -Value '' -NoNewline
    Start-Process notepad.exe -ArgumentList "`"$file`"" | Out-Null
    $script:hwnd = [IntPtr]::Zero
    if (-not (WaitFor { $script:hwnd = [E2e]::FindWindow($name); $script:hwnd -ne [IntPtr]::Zero } 30 "Notepad with $name")) {
        Write-Host "visible windows:"; Write-Host ([E2e]::ListWindows())
        Get-Process -Name notepad -ErrorAction SilentlyContinue | Format-Table Id, ProcessName, MainWindowTitle | Out-String | Write-Host
        throw "Notepad did not open $file"
    }
    Start-Sleep -Seconds 1
    return $script:hwnd
}

# Holds Ctrl + Win for the WAV's length, then lets go in the given order,
# watching talkflow the whole time. Then waits for the text to arrive.
# $intoNotepad: whether the text check is judged against the Notepad control
# at the end (see there) instead of failing at once.
# $expectLog / $rejectLog: patterns that must / must not match a talkflow.log
# line written during the dictation.
# $mode: 'hold' (press and hold); 'tap-then-hold' (a quick tap first, then the
# hold, inside the double-tap window); 'hands-free' (a double tap, the keys up
# while "speaking", then one tap to finish; $releaseFirst is not used).
function Dictate([string] $label, [IntPtr] $hwnd, [scriptblock] $read, [string] $releaseFirst, [bool] $intoNotepad = $false, [string[]] $expectLog = @(), [string[]] $rejectLog = @(), [string] $mode = 'hold') {
    Say "=== $label ==="
    CloseIntruders
    Write-Host "visible windows:"; Write-Host ([E2e]::ListWindows())
    $process = Talkflow
    if ($null -eq $process) { Fail "${label}: talkflow is not running"; return }
    if (-not [E2e]::Focus($hwnd)) {
        Say "could not bring $([E2e]::Describe($hwnd)) to the front; in front: $([E2e]::Describe([E2e]::GetForegroundWindow()))"
        CloseIntruders
        if (-not [E2e]::Focus($hwnd)) { Fail "${label}: could not bring the target window to the front"; return }
    }
    Say "foreground: $([E2e]::Describe([E2e]::GetForegroundWindow()))"
    $logStart = (LogLines).Count
    # A dictation is pasted with the user's clipboard saved and put back
    # (KeyboardWriter.Paste); this must survive it.
    $sentinel = "e2e clipboard $label $(Get-Random)"
    Set-Clipboard -Value $sentinel
    $holdSeconds = [Math]::Ceiling($script:wavSeconds) + 1.5
    $slowest = 0; $unanswered = 0; $overlaySeen = $false

    $keysUpWhileSpeaking = $false
    if ($mode -eq 'hands-free') {
        [E2e]::DoubleTapShortcut(80, 100)
        Say "double-tapped Ctrl + Win; keys up, hands-free for $holdSeconds s"
    } elseif ($mode -eq 'tap-then-hold') {
        [E2e]::TapThenPress(80, 100)
        Say "tapped Ctrl + Win, then holding it for $holdSeconds s"
    } else {
        [void][E2e]::Press([E2e]::VK_LCONTROL, $false)
        Start-Sleep -Milliseconds 60
        $sent = [E2e]::Press([E2e]::VK_LWIN, $false)
        Say "holding Ctrl + Win (SendInput accepted $sent) for $holdSeconds s"
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $shot = $false
    while ($watch.Elapsed.TotalSeconds -lt $holdSeconds) {
        $answer = [E2e]::SlowestAnswer($process.Id, 5000)
        if ($answer -eq -1) { $unanswered++ } elseif ($answer -gt $slowest) { $slowest = $answer }
        if (OverlayVisible $process) { $overlaySeen = $true }
        if ($mode -eq 'hands-free' -and -not ([E2e]::IsDown([E2e]::VK_LWIN) -or [E2e]::IsDown([E2e]::VK_LCONTROL))) { $keysUpWhileSpeaking = $true }
        if (-not $shot -and $watch.Elapsed.TotalSeconds -gt 4) {
            [E2e]::Screenshot((Join-Path $Out "$label-holding.png")); $shot = $true
        }
        Start-Sleep -Milliseconds 200
    }
    if ($mode -eq 'hands-free') {
        [E2e]::TapShortcut(80)
        Say "tapped Ctrl + Win to finish hands-free"
    } elseif ($releaseFirst -eq 'ctrl') {
        [void][E2e]::Press([E2e]::VK_LCONTROL, $true); Start-Sleep -Milliseconds 60; [void][E2e]::Press([E2e]::VK_LWIN, $true)
        Say "released ($releaseFirst first)"
    } else {
        [void][E2e]::Press([E2e]::VK_LWIN, $true); Start-Sleep -Milliseconds 60; [void][E2e]::Press([E2e]::VK_LCONTROL, $true)
        Say "released ($releaseFirst first)"
    }
    Start-Sleep -Milliseconds 800
    # Letting go of Win alone opens Start; talkflow must prevent that.
    $front = [E2e]::GetForegroundWindow()
    $startOpened = $front -ne $hwnd
    if ($startOpened) { Say "in front after release: $([E2e]::Describe($front))" }

    $script:text = $null
    $arrived = WaitFor {
        $answer = [E2e]::SlowestAnswer($process.Id, 5000)
        if ($answer -eq -1) { $script:unansweredAfter++ } elseif ($answer -gt $script:slowestAfter) { $script:slowestAfter = $answer }
        $script:text = & $read
        $script:text -match $Expect
    } 60 "the dictation in $label"
    Start-Sleep -Seconds 1
    $script:text = & $read
    [E2e]::Screenshot((Join-Path $Out "$label-after.png"))
    $overlayAfter = OverlayVisible $process
    if ($overlayAfter) { Start-Sleep -Seconds 5; $overlayAfter = OverlayVisible $process }

    $newLines = @(LogLines | Select-Object -Skip $logStart)
    # The release correction can still be writing (backspaces, then the
    # paste, then the restore), so give the clipboard a moment to come back.
    $script:clipboard = $null
    [void](WaitFor {
        $script:clipboard = Get-Clipboard -Raw
        if ($null -ne $script:clipboard) { $script:clipboard = $script:clipboard.TrimEnd() }
        $script:clipboard -eq $sentinel
    } 5 'the clipboard to be put back')
    $clipboard = $script:clipboard
    $copiedInstead = @($newLines | Where-Object { $_ -match 'copied to the clipboard' }).Count -gt 0
    $stalls = @($newLines | Where-Object { $_ -match 'STALL' })
    $stuck = @([E2e]::VK_LWIN, [E2e]::VK_LCONTROL) | Where-Object { [E2e]::IsDown($_) }

    Say "text now: [$($script:text)]"
    Say "foreground now: $([E2e]::Describe([E2e]::GetForegroundWindow()))"
    Write-Host "visible windows:"; Write-Host ([E2e]::ListWindows())
    Say "slowest window answer while holding: $slowest ms ($unanswered probes unanswered within 5 s); after: $($script:slowestAfter) ms ($($script:unansweredAfter) unanswered)"
    Say "pill seen while holding: $overlaySeen; still visible 5 s after: $overlayAfter"
    Say "clipboard after: [$clipboard] (expected [$sentinel])"
    Say "talkflow.log during this dictation:"
    $newLines | ForEach-Object { Write-Host "    $_" }

    if (-not $arrived) {
        if ($intoNotepad) { $script:notepadMisses.Add("${label}: the dictation never arrived (expected '$Expect')") }
        else { Fail "${label}: the dictation never arrived (expected '$Expect')" }
    }
    if ($unanswered -gt 0 -or $script:unansweredAfter -gt 0) { Fail "${label}: talkflow's windows stopped answering ($unanswered while holding, $($script:unansweredAfter) after)" }
    if ($stalls.Count -gt 0) { Fail "${label}: talkflow.log reports $($stalls.Count) UI stall line(s)" }
    if (-not $copiedInstead -and $clipboard -ne $sentinel) { Fail "${label}: the clipboard was not put back after the dictation: [$clipboard]" }
    if (-not $overlaySeen) { Fail "${label}: the pill was never on screen while the keys were held" }
    if ($mode -eq 'hands-free' -and -not $keysUpWhileSpeaking) { Fail "${label}: the keys were never up during the hands-free dictation" }
    if ($overlayAfter) { Fail "${label}: the pill was still on screen after the dictation" }
    if ($stuck) { Fail "${label}: keys still logically down after release: $($stuck -join ', ')" }
    if ($startOpened) { Fail "${label}: another window (the Start menu?) came to the front when the keys were released" }
    foreach ($pattern in $expectLog) {
        if (@($newLines | Where-Object { $_ -match $pattern }).Count -eq 0) { Fail "${label}: talkflow.log has no line matching '$pattern'" }
    }
    foreach ($pattern in $rejectLog) {
        if (@($newLines | Where-Object { $_ -match $pattern }).Count -gt 0) { Fail "${label}: talkflow.log has a line matching '$pattern'" }
    }
    $results.Add(("{0}: arrived={1} slowest-answer={2}ms/{3}ms stalls={4} pill={5}" -f $label, $arrived, $slowest, $script:slowestAfter, $stalls.Count, $overlaySeen))
}

# A hold that ends without a transcript: a microphone that opens but never
# sends a buffer (TALKFLOW_TEST_SILENT_MIC), as one real USB microphone did; a
# hold shorter than a slow microphone takes to open; a hold of near-silence.
# talkflow must say why in the pill, must not send an empty or silent
# recording to the engine (which answers HTTP 400, or takes seconds to hear
# nothing), and must type nothing. $finishPattern is what the hold's "finish:"
# line must say; $expectLog / $rejectLog are patterns for the lines of the hold.
function SilentHold([IntPtr] $hwnd, [scriptblock] $read, [string] $label = 'silent-mic', [int] $holdMs = 2500,
                    [string] $finishPattern = 'no audio from the microphone', [string[]] $expectLog = @(), [string[]] $rejectLog = @()) {
    Say "=== $label ==="
    CloseIntruders
    $process = Talkflow
    if ($null -eq $process) { Fail "${label}: talkflow is not running"; return }
    if (-not [E2e]::Focus($hwnd)) {
        CloseIntruders
        if (-not [E2e]::Focus($hwnd)) { Fail "${label}: could not bring the target window to the front"; return }
    }
    $before = & $read
    $logStart = (LogLines).Count
    [void][E2e]::Press([E2e]::VK_LCONTROL, $false)
    Start-Sleep -Milliseconds 60
    [void][E2e]::Press([E2e]::VK_LWIN, $false)
    Say "holding Ctrl + Win for $holdMs ms ($label)"
    Start-Sleep -Milliseconds $holdMs
    [void][E2e]::Press([E2e]::VK_LWIN, $true); Start-Sleep -Milliseconds 60; [void][E2e]::Press([E2e]::VK_LCONTROL, $true)
    $script:finish = $null
    [void](WaitFor {
        $script:finish = @(LogLines | Select-Object -Skip $logStart | Where-Object { $_ -match ' finish: ' }) | Select-Object -Last 1
        $null -ne $script:finish
    } 30 'the end of the hold in talkflow.log')
    Start-Sleep -Milliseconds 500
    $pill = OverlayVisible $process
    [E2e]::Screenshot((Join-Path $Out "$label-after.png"))
    $after = & $read
    $newLines = @(LogLines | Select-Object -Skip $logStart)
    $stuck = @([E2e]::VK_LWIN, [E2e]::VK_LCONTROL) | Where-Object { [E2e]::IsDown($_) }
    Say "pill on screen after letting go: $pill"
    Say "talkflow.log during this hold:"
    $newLines | ForEach-Object { Write-Host "    $_" }

    if ($null -eq $script:finish) { Fail "${label}: the hold never finished" }
    elseif ($script:finish -notmatch $finishPattern) { Fail "${label}: the hold did not end with '$finishPattern': $($script:finish)" }
    foreach ($pattern in $expectLog) {
        if (@($newLines | Where-Object { $_ -match $pattern }).Count -eq 0) { Fail "${label}: talkflow.log has no line matching '$pattern'" }
    }
    foreach ($pattern in $rejectLog) {
        if (@($newLines | Where-Object { $_ -match $pattern }).Count -gt 0) { Fail "${label}: talkflow.log has a line matching '$pattern'" }
    }
    if (@($newLines | Where-Object { $_ -match 'transcription server returned|transcribed ' }).Count -gt 0) { Fail "${label}: an empty recording was sent to the speech engine" }
    if (-not $pill) { Fail "${label}: the pill did not stay up to say what went wrong" }
    if ($after -ne $before) { Fail "${label}: the text changed from [$before] to [$after]" }
    if ($stuck) { Fail "${label}: keys still logically down after release: $($stuck -join ', ')" }
    $results.Add(("{0}: finish=[{1}] pill={2}" -f $label, $script:finish, $pill))
}

# A 16 kHz mono WAV of samples that are only -1, 0 and 1: what a microphone
# that is open but hears nothing delivers (RMS about 0.00002).
function NewQuietWav([string] $path, [double] $seconds) {
    $n = [int](16000 * $seconds)
    $stream = New-Object IO.MemoryStream
    $w = New-Object IO.BinaryWriter($stream)
    $w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + 2 * $n)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]16000); $w.Write([int]32000); $w.Write([int16]2); $w.Write([int16]16)
    $w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int](2 * $n))
    for ($i = 0; $i -lt $n; $i++) { $w.Write([int16](($i % 3) - 1)) }
    $w.Flush()
    [IO.File]::WriteAllBytes($path, $stream.ToArray())
}

# Waits until a line matching $pattern is in the log beyond line $from.
function WaitLog([string] $pattern, [int] $from, [int] $seconds) {
    return WaitFor { @(LogLines | Select-Object -Skip $from | Where-Object { $_ -match $pattern }).Count -gt 0 } $seconds "a log line matching '$pattern'"
}

try {
    Say ([E2e]::Session())
    Say "OS: $([Environment]::OSVersion.VersionString), $env:PROCESSOR_ARCHITECTURE, $([Environment]::ProcessorCount) logical processors"

    # The audio the app will "hear".
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path $Wav))
    $script:wavSeconds = ($bytes.Length - 44) / 32000.0
    Say ("test audio: {0} ({1:F1} s)" -f $Wav, $script:wavSeconds)

    Say "installing $Installer"
    $p = Start-Process -FilePath $Installer -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "installer exited with $($p.ExitCode)" }

    # Settings a person would have after setup. The accurate final pass is
    # off so the test does not download the 574 MB large model.
    New-Item -ItemType Directory -Force $data | Out-Null
    Set-Content -Path (Join-Path $data 'settings.json') -Value '{ "accurateFinalPass": false, "typeWhileSpeaking": false }'

    $env:TALKFLOW_TEST_AUDIO = (Resolve-Path $Wav).Path
    $env:TALKFLOW_TEST_INJECTED_KEYS = '1'
    $env:TALKFLOW_TEST_MODEL = (Resolve-Path $Model).Path
    $env:TALKFLOW_LOG_TRANSCRIPTS = '1' # the test's own recording, so the log may show it

    CloseIntruders
    StartTalkflow
    $script:slowestAfter = 0; $script:unansweredAfter = 0

    # 1. Notepad.
    $note1 = OpenNotepad 'pass1'
    Dictate 'notepad' $note1 { ReadText $note1 } 'win' $true

    # 1b. Hands-free: double tap, "speak" with the keys up, tap to finish.
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    $noteHf = OpenNotepad 'handsfree'
    Dictate 'hands-free' $noteHf { ReadText $noteHf } 'win' $true `
        @('discarded as an accidental tap', 'hands-free: on', 'hands-free: off') @('hold abandoned', 'hands-free: not started') 'hands-free'

    # 1c. A tap just before a normal hold: a long second press is a hold, and ends on release.
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    $noteTap = OpenNotepad 'tapthenhold'
    Dictate 'tap-then-hold' $noteTap { ReadText $noteTap } 'win' $true `
        @('discarded as an accidental tap', 'hands-free: on', 'hands-free: off') @('hold abandoned') 'tap-then-hold'

    # 2. talkflow's own setup window, the "Try it" box.
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    Start-Process -FilePath $exe -ArgumentList '--setup' | Out-Null
    $setup = [IntPtr]::Zero
    if (WaitFor { $script:setupHwnd = [E2e]::FindWindow('talkflow setup'); $script:setupHwnd -ne [IntPtr]::Zero } 20 'the setup window') {
        $setup = $script:setupHwnd
        [void][E2e]::Focus($setup)
        $condition = New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::Edit)
        $script:tryIt = $null
        [void](WaitFor { $script:tryIt = $UIA::FromHandle($setup).FindFirst($Tree::Descendants, $condition); $null -ne $script:tryIt -and $script:tryIt.Current.IsEnabled } 30 'the Try it box to be enabled')
        if ($null -eq $script:tryIt) { Fail 'try-it: no Try it box in the setup window' }
        else {
            $script:tryIt.SetFocus()
            Start-Sleep -Milliseconds 500
            Dictate 'try-it' $setup { $script:tryIt.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } 'ctrl'
        }
    } else {
        Fail 'try-it: talkflow.exe --setup did not open the setup window'
    }

    # 3. Type while speaking, into Notepad.
    StopTalkflow
    Set-Content -Path (Join-Path $data 'settings.json') -Value '{ "accurateFinalPass": false, "typeWhileSpeaking": true }'
    StartTalkflow
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    $note3 = OpenNotepad 'pass3'
    Dictate 'type-while-speaking' $note3 { ReadText $note3 } 'win' $true

    # 4. A microphone that never sends audio, into the same Notepad.
    StopTalkflow
    $env:TALKFLOW_TEST_SILENT_MIC = '1'
    StartTalkflow
    SilentHold $note3 { ReadText $note3 }
    $env:TALKFLOW_TEST_SILENT_MIC = $null

    # 5. A microphone that hangs on close, then a normal dictation.
    StopTalkflow
    $env:TALKFLOW_TEST_HANGING_MIC = '1'
    StartTalkflow
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    $note5 = OpenNotepad 'pass5'
    SilentHold $note5 { ReadText $note5 } 'hanging-mic'
    Dictate 'after-hanging-mic' $note5 { ReadText $note5 } 'win' $true
    $env:TALKFLOW_TEST_HANGING_MIC = $null

    # 6. A slow-opening microphone (700 ms, then 300 ms of near-silence).
    StopTalkflow
    $env:TALKFLOW_TEST_SLOW_MIC = '700'
    StartTalkflow
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    $note6 = OpenNotepad 'pass6'
    # A hold that ends while the microphone is still opening: the honest message, nothing sent to the engine.
    SilentHold $note6 { ReadText $note6 } 'cold-mic-short-hold' 400 'before the microphone was delivering' `
        @('pill: Hold the shortcut a moment longer, the microphone was still starting') @('Sound > Input', 'transcribed ')
    # A full dictation: the "starting" pill, the first words intact, the cold start trimmed.
    Dictate 'cold-mic' $note6 { ReadText $note6 } 'win' $true `
        @('pill: Starting microphone', 'microphone ready \d+ ms after the press', 'microphone opened in \d+ ms: test microphone', '(\d{3,}) ms of silence first') `
        @('Sound > Input')
    $coldLine = @(LogLines | Where-Object { $_ -match 'recording: .* (\d+) ms of silence first' }) | Select-Object -Last 1
    if ($coldLine -match '(\d+) ms of silence first' -and [int]$Matches[1] -lt 300) { Fail "cold-mic: only $($Matches[1]) ms of silence before the speech; the 300 ms cold start was not seen" }
    $env:TALKFLOW_TEST_SLOW_MIC = $null

    # 7. A hold of near-silence.
    StopTalkflow
    $quiet = Join-Path $work 'quiet.wav'
    NewQuietWav $quiet 3.5
    $loudWav = $env:TALKFLOW_TEST_AUDIO
    $env:TALKFLOW_TEST_AUDIO = $quiet
    StartTalkflow
    $note7 = OpenNotepad 'pass7'
    SilentHold $note7 { ReadText $note7 } 'near-silent-hold' 2500 'too quiet to be speech' `
        @("pill: Didn't catch that") @('Sound > Input', 'transcribed ', 'transcription server returned')
    $env:TALKFLOW_TEST_AUDIO = $loudWav

    # 8. A slow engine with the accurate final pass on: no 574 MB download on a PC that cannot use it.
    StopTalkflow
    Set-Content -Path (Join-Path $data 'settings.json') -Value '{ "accurateFinalPass": true, "typeWhileSpeaking": false }'
    $env:TALKFLOW_TEST_SLOW_ENGINE = '1500'
    $logFrom = (LogLines).Count
    StartTalkflow
    [void](WaitLog 'final-pass model: skipped' $logFrom 240)
    $startLines = @(LogLines | Select-Object -Skip $logFrom)
    $startLines | ForEach-Object { Write-Host "    $_" }
    if (@($startLines | Where-Object { $_ -match 'slow PC: small\.en needs .* live captions are off' }).Count -eq 0) { Fail 'slow-engine: the PC was not called slow, or live captions stayed on' }
    if (@($startLines | Where-Object { $_ -match 'final-pass model: skipped, small\.en needs .* not downloaded or started' }).Count -eq 0) { Fail 'slow-engine: the final-pass model was not skipped for a slow small.en' }
    if (@($startLines | Where-Object { $_ -match 'downloading the final-pass model|started large-v3-turbo server' }).Count -gt 0) { Fail 'slow-engine: the large model was downloaded or started on a PC that cannot use it' }
    $servers = @(Get-Process whisper-server -ErrorAction SilentlyContinue).Count
    Say "whisper-server processes: $servers"
    if ($servers -ne 1) { Fail "slow-engine: expected one whisper-server process (small.en), found $servers" }
    $script:slowestAfter = 0; $script:unansweredAfter = 0
    $note8 = OpenNotepad 'pass8'
    Dictate 'slow-engine' $note8 { ReadText $note8 } 'win' $true @(', 0 previews ') @('large-v3-turbo')

    # 9. The diagnostics zip: the new sections, and never the words.
    $diag = Start-Process -FilePath $exe -ArgumentList '--diagnostics' -Wait -PassThru
    $zipPath = (Get-Content (Join-Path $env:TEMP 'talkflow-diagnostics.txt') -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($diag.ExitCode -ne 0 -or -not $zipPath -or -not (Test-Path $zipPath)) { Fail "diagnostics: no zip was written (exit $($diag.ExitCode), path [$zipPath])" }
    else {
        $unzipped = Join-Path $work 'diagnostics'
        Expand-Archive -Path $zipPath -DestinationPath $unzipped -Force
        Copy-Item (Join-Path $unzipped 'report.txt') (Join-Path $Out 'diagnostics-report.txt') -Force
        $report = Get-Content (Join-Path $unzipped 'report.txt') -Raw
        foreach ($section in 'speed on this PC:', 'engine threads:', 'measured here', 'live captions:', 'final pass:', 'microphone stays open after a hold:', 'speech gate:', 'last decisions from talkflow.log:', 'microphones \(WASAPI\):') {
            if ($report -notmatch $section) { Fail "diagnostics: report.txt has no '$section'" }
        }
        foreach ($file in Get-ChildItem $unzipped -File) {
            if ((Get-Content $file.FullName -Raw) -match 'ask not what your country') { Fail "diagnostics: $($file.Name) contains dictated words" }
        }
        $results.Add('diagnostics: report.txt has the speed, final-pass and decision sections and no dictated words')
    }
    $env:TALKFLOW_TEST_SLOW_ENGINE = $null

    # Control, last (Windows 11 Notepad does not reopen quickly after being
    # closed, and opens files as tabs): the same kind of keystrokes talkflow
    # sends (Unicode, 16 per SendInput call), typed by this script with
    # talkflow stopped. If this comes out wrong, the app typed into is the cause.
    StopTalkflow
    $control = OpenNotepad 'control'
    if ([E2e]::Focus($control)) {
        # Not the test phrase, so this tab can never pass for a dictation.
        $sentence = 'The quick brown fox jumps over the lazy dog, then naps in the sun.'
        [E2e]::TypeUnicode($sentence, 16, 4)
        Start-Sleep -Seconds 1
        $typed = ReadText $control
        Say "control: typed [$sentence] with no talkflow; Notepad has [$typed]"
        $results.Add("control: $(if ($typed -eq $sentence) { 'Notepad received the keystrokes exactly' } else { 'Notepad changed the keystrokes: [' + $typed + ']' })")
        $script:controlGarbled = $typed -ne $sentence
    }
    # A Notepad pass whose text did not arrive fails, unless Notepad on this
    # machine also garbled the script's own keystrokes, with talkflow
    # stopped: then Notepad cannot tell anything about talkflow, and the
    # other checks of those passes (stalls, pill, keys, answers) still count.
    foreach ($miss in $script:notepadMisses) {
        if ($script:controlGarbled) { $results.Add("inconclusive, Notepad garbles keystrokes on this machine: $miss") }
        else { Fail $miss }
    }

}
catch {
    Fail "error: $($_.Exception.Message)"
    Say $_.ScriptStackTrace
    try { [E2e]::Screenshot((Join-Path $Out 'error.png')) } catch { }
}
finally {
    StopTalkflow
    Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force
    if (Test-Path $logs) { Copy-Item (Join-Path $logs '*') $Out -Force }
    Get-ChildItem $env:TEMP -Filter 'talkflow-*.txt' -ErrorAction SilentlyContinue | Copy-Item -Destination $Out -Force
    Say "=== summary ==="
    $results | ForEach-Object { Say $_ }
    if ($failures.Count -gt 0) {
        Say "$($failures.Count) failure(s):"
        $failures | ForEach-Object { Say "  - $_" }
    } else {
        Say 'all end-to-end checks passed'
    }
    Stop-Transcript | Out-Null
}
if ($failures.Count -gt 0) { exit 1 }
