import AppKit
import Foundation
import CoreGraphics
import Security

/// `talkflowd --streamtest` - replays realistic whisper revision sequences
/// through the live path and proves the property the whole design rests on: a
/// live update can only ever append.
///
/// Pure logic. No microphone, no focus, no window - so unlike `--typetest` it can
/// run anywhere, including straight after a build. What it does not cover is the
/// event pipeline; `--typetest` owns that.
///
/// The sequences are raw whisper output, not rendered text, so every case runs
/// through the same `Dictation.render` the hotkey uses. A revision that only
/// appears after formatting - "water emoji" collapsing to a symbol, a spoken
/// "new paragraph" becoming a blank line, capitalisation moving when a sentence
/// ends - is exactly the kind that used to cause a rewrite, so testing against
/// pre-rendered strings would test the wrong thing.
enum StreamSelfTest {
    private static var failures = 0

    /// Each case is what whisper returned at each tick while the user spoke, and
    /// then what it returned for the complete recording on release.
    private struct Case {
        let name: String
        let ticks: [String]
        let onRelease: String
        /// Words that must never appear on screen while speaking. Not the final
        /// text - the point is what the user watches happen.
        var neverShownLive: [String] = []
    }

    private static let cases: [Case] = [
        Case(
            name: "the email that was flashing and mangling",
            ticks: [
                "Dear Sarah",
                "Dear Sarah, can you",
                "Dear Sarah, can you please review",
                "Dear Sarah, can you pleased review my pitch",
                "Dear Sarah, can you please review my pitch deck for the water",
                "Dear Sarah, can you please review my pitch deck for the waterbed willow",
                "Dear Sarah, can you please review my pitch deck for the waterbed willow fish. Thank you"
            ],
            onRelease: "Dear Sarah, can you please review my pitch deck for the waterbed willow fish. Thank you, sincerely, Samir.",
            // "pleased" was whisper's guess for one tick only; agreement must
            // never let a one-tick guess reach the screen.
            neverShownLive: ["pleased"]
        ),
        Case(
            name: "a word revised after it was first emitted (to -> two)",
            ticks: [
                "I need to",
                "I need two tickets",
                "I need two tickets for the",
                "I need two tickets for the show tonight",
                "I need two tickets for the show tonight."
            ],
            onRelease: "I need two tickets for the show tonight."
        ),
        Case(
            name: "a two-word emoji command split across ticks",
            ticks: [
                "Send me the",
                "Send me the water",
                "Send me the water emoji",
                "Send me the water emoji and the bridge",
                "Send me the water emoji and the bridge emoji"
            ],
            onRelease: "Send me the water emoji and the bridge emoji",
            // The first half of a command must not commit as a literal word
            // before the second half arrives.
            neverShownLive: ["water", "bridge", "emoji"]
        ),
        Case(
            name: "a spoken paragraph break mid-hold",
            ticks: [
                "Hi Sarah new paragraph can you",
                "Hi Sarah new paragraph can you review the deck",
                "Hi Sarah new paragraph can you review the deck and tell me",
                "Hi Sarah new paragraph can you review the deck and tell me what you think."
            ],
            onRelease: "Hi Sarah new paragraph can you review the deck and tell me what you think.",
            neverShownLive: ["paragraph"]
        ),
        Case(
            name: "whisper drops tail words and then recovers",
            ticks: [
                "The quick brown fox jumps over",
                "The quick brown fox jumps over the lazy dog",
                "The quick brown fox",
                "The quick brown fox jumps over the lazy dog again",
                "The quick brown fox jumps over the lazy dog again and again"
            ],
            onRelease: "The quick brown fox jumps over the lazy dog again and again."
        ),
        Case(
            name: "late punctuation shifting the tail",
            ticks: [
                "Let me know if that works",
                "Let me know if that works for you",
                "Let me know if that works for you, otherwise",
                "Let me know if that works for you. Otherwise I can move it"
            ],
            onRelease: "Let me know if that works for you. Otherwise I can move it."
        )
    ]

    static func run() -> Never {
        // Start clean, so a passing run can't be read out of a previous one's
        // leftovers.
        try? FileManager.default.removeItem(at: logURL)
        report("--- streamtest ---")
        for testCase in cases { runCase(testCase) }
        runWriteVerificationCases()
        runPlaceholderSegmentCases()
        runReleaseSplitCases()
        runEmailAndListCases()
        runSelfCorrectionCases()
        runCorrectionModelCases()
        runInsertOnceCases()
        runPasteRouteCases()
        runWritingStyleCases()
        runLanguageCases()
        runUpdaterCases()
        runHotkeyCases()
        runInstallCounterCases()
        runEngineCases()
        runOnboardingStepCases()
        runPermissionGrantCases()
        runOnboardingProgressCases()
        runEffortlessSetupCases()
        runOnboardingV2Cases()
        report("case: app location and the guide panel placement")
        OnboardingGuideChecks.run { check($0, $1, $2) }
        report("case: one-time GitHub star notification rule")
        StarNoticeChecks.run { check($0, $1, $2) }
        runActivityGridCases()
        runHomeInsightsCases()
        runOverlayCases()
        report("case: bounded live updates (long holds)")
        LongHoldChecks.run { check($0, $1, $2) }
        report("case: the live engine starts on demand and stops when idle")
        LiveEngineChecks.run { check($0, $1, $2) }
        report(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    /// How each rewrite is paced. No insert goes in as a paste any more: in
    /// Aside a posted Cmd+V never landed (issue #127). A multi-event insert into
    /// a browser is paced slowly instead, so a busy web editor cannot reorder it.
    private static func runPasteRouteCases() {
        report("case: browser inserts are slow keystrokes, never a paste")
        let long = "Okay, so the box is pushing down on the scale with the force of gravity."
        for (deleting, text, bundle, slow, name) in [
            (0, long, "com.google.Chrome", true, "Chrome, long insert"),
            (0, long, "com.brave.Browser", true, "Brave, long insert"),
            (0, long, "com.apple.Safari", true, "Safari, long insert"),
            (0, long, "at.studio.AsideBrowser", true, "Aside, long insert"),
            (0, "Okay, so the box", "at.studio.AsideBrowser", false, "Aside, one event (16 units)"),
            (0, "Okay, so the box ", "at.studio.AsideBrowser", true, "Aside, two events (17 units)"),
            (3, long, "com.google.Chrome", true, "Chrome, a rewrite that deletes"),
            (0, long, "com.googlecode.iterm2", false, "iTerm2, short burst stays fast"),
            (0, long, "com.tinyspeck.slackmacgap", false, "Slack, short burst stays fast"),
            (0, long, nil, false, "unknown app, short burst stays fast"),
            (0, String(repeating: long, count: 6), "com.googlecode.iterm2", true, "iTerm2, release-pass burst is slow"),
        ] as [(Int, String, String?, Bool, String)] {
            let events = deleting + LiveType.chunked(text).count
            let gap = LiveType.pacing(events: events, bundleID: bundle)
            check(gap == (slow ? LiveType.slowGap : LiveType.fastGap), "pacing: \(name)")
        }

        report("case: the release write waits while a shortcut key is still held")
        check(!LiveType.chordKeyHeld([]), "no keys -> write now")
        check(!LiveType.chordKeyHeld(.maskSecondaryFn), "Fn (the default shortcut) -> write now")
        check(!LiveType.chordKeyHeld(.maskAlphaShift), "Caps Lock -> write now")
        check(LiveType.chordKeyHeld(.maskCommand), "Command still down -> wait")
        check(LiveType.chordKeyHeld(.maskShift), "Shift still down -> wait")
        check(LiveType.chordKeyHeld([.maskShift, .maskCommand]), "Shift + Command still down -> wait")
        check(LiveType.chordKeyHeld([.maskControl, .maskSecondaryFn]), "Control with Fn -> wait")
        check(LiveType.chordKeyHeld(.maskAlternate), "Option still down -> wait")
    }

    /// The rule that decides whether an Accessibility write is believed.
    ///
    /// Discord accepts every AX call, returns success, and changes nothing. For
    /// as long as that return code was trusted, the text vanished and the
    /// keystroke path that Discord does accept never ran - the app looked
    /// completely dead there, and in Terminal, while working in Cursor. This is
    /// the rule that keeps that from coming back, so it is pinned here rather
    /// than left to a comment.
    private static func runWriteVerificationCases() {
        report("case: an AX write is only believed when it can be proved")

        check(FieldWriter.landed(caretAfter: 12, expectedCaret: 12, readback: nil, replacement: "hello"),
              "caret moved to the end of the insertion -> believed")
        check(!FieldWriter.landed(caretAfter: 7, expectedCaret: 12, readback: nil, replacement: "hello"),
              "caret did not move (this is Discord) -> refused")
        check(FieldWriter.landed(caretAfter: nil, expectedCaret: 12, readback: "hello", replacement: "hello"),
              "caret unreadable but the text reads back -> believed")
        check(!FieldWriter.landed(caretAfter: nil, expectedCaret: 12, readback: nil, replacement: "hello"),
              "no caret and no readback -> refused, because nothing was proved")
        check(!FieldWriter.landed(caretAfter: nil, expectedCaret: 12, readback: "hell", replacement: "hello"),
              "readback does not match what was written -> refused")
        check(FieldWriter.landed(caretAfter: 5, expectedCaret: 5, readback: nil, replacement: ""),
              "a pure deletion leaves the caret where the text was removed -> believed")

        // "Three t:" in Gmail. The readback said the text before the caret was
        // not what we had typed (an earlier live append had lost characters),
        // the keystroke fallback sent its 109 backspaces anyway, and they reached
        // five characters too far, into "things". A mismatch the field itself
        // reports is evidence, and it must stop a deleting keystroke rewrite.
        report("case: a keystroke rewrite never deletes text the field says is not ours")
        check(FieldWriter.compare(exactRange: "Three things first, talk", window: "x Three things first, talk", expected: "Three things first, talk") == .exact,
              "identical text -> exact")
        check(FieldWriter.compare(exactRange: "post\u{a0}your stuff", window: "post\u{a0}your stuff", expected: "post your stuff") == .equivalent,
              "Gmail's non-breaking space for a typed space -> equivalent, keystrokes may proceed")
        check(FieldWriter.compare(exactRange: "a,\nCan you", window: "Dear Sarah,\nCan you", expected: "Sarah,\n\nCan you") == .equivalent,
              "a blank line the field reports as one newline -> equivalent")
        check(FieldWriter.compare(exactRange: "ree things t, talk to 50", window: "Three things t, talk to 50", expected: "Three things first, talk to 50") == .different,
              "characters lost from what we typed -> different")
        check(FieldWriter.compare(exactRange: nil, window: nil, expected: "anything") == .unreadable,
              "a field that will not answer -> unreadable, which is not evidence")

        check(!FieldSync.keystrokesMayDelete(after: .notOurs("x")), "a field that says the text is not ours -> no backspaces")
        check(FieldSync.keystrokesMayDelete(after: .no("AX reported success but the field did not change")),
              "AX writes that do not land (Chrome) -> keystrokes as before")
        check(FieldSync.keystrokesMayDelete(after: .no("element does not accept AX text edits")),
              "an element that refuses AX edits (Terminal) -> keystrokes as before")

        let shape = FieldWriter.describeMismatch(expected: "Three things first, talk", onScreen: "Three t first, talk")
        check(!shape.contains("talk") && !shape.contains("Three"), "the mismatch log carries no words", shape)
        check(shape.contains("13 characters before the caret"), "the mismatch log says where the texts diverge", shape)
    }

    /// Long audio comes back from whisper-server as several segments, one per
    /// line, and a pause in the middle of a dictation is returned as a segment
    /// reading `[BLANK_AUDIO]`. The whole-transcript check cannot see it, so it
    /// was typed into the user's document verbatim.
    private static func runPlaceholderSegmentCases() {
        report("case: placeholder segments inside a real transcript")

        let cases: [(String, String, String)] = [
            ("a trailing blank segment on a long hold",
             "and that was the last thing I wanted to go over\n [BLANK_AUDIO]",
             "and that was the last thing I wanted to go over"),
            ("a blank segment between two real ones",
             "first part of what I said\n [BLANK_AUDIO]\n second part of what I said",
             "first part of what I said second part of what I said"),
            // This used to pin "\n" between the segments. A segment boundary is
            // where whisper's 30s window ended, not a paragraph the user asked
            // for: it put a hard line break mid-sentence in a Gmail dictation and
            // capitalised the word after it ("about your work\nWins, post").
            ("real multi-segment speech joins with a space",
             "the first segment of a long dictation\n and the second segment of it",
             "the first segment of a long dictation and the second segment of it"),
            // Measured from whisper-server: a 32s clip came back as
            // "...around the product.\n over the last year." The period is
            // whisper closing its window, not the user's sentence end.
            ("a period whisper put at a mid-sentence cut is dropped",
             "the community that formed around the product.\n over the last year.",
             "the community that formed around the product over the last year."),
            ("a real sentence end at a cut is kept",
             "that is all for today.\n Next week we start.",
             "that is all for today. Next week we start."),
            ("an abbreviation at a cut keeps its period",
             "I spoke to Dr.\n smith about it",
             "I spoke to Dr. smith about it"),
            ("a transcript that is nothing but a placeholder",
             "[BLANK_AUDIO]",
             "")
        ]

        for (name, raw, want) in cases {
            let got = Transcriber.joinSegments(raw)
            check(got == want, name, "got \(got.debugDescription), wanted \(want.debugDescription)")
        }

        // The rendered result is what actually reaches the field, so check the
        // whole chain and not just the strip.
        let rendered = Dictation.render(
            Transcriber.joinSegments("and that was the last thing I wanted to go over\n [BLANK_AUDIO]"),
            leadingSpace: "",
            structure: true
        )
        check(!rendered.contains("BLANK_AUDIO"),
              "no placeholder survives to the screen", rendered.debugDescription)

        let joined = Dictation.render(
            Transcriber.joinSegments("so post about your work\n wins, post about your losses"),
            leadingSpace: "",
            structure: true
        )
        check(joined == "So post about your work wins, post about your losses",
              "a segment cut neither breaks the line nor capitalises the next word", joined.debugDescription)

        // Filler "like" through the whole chain: the "um" goes first, then the comma-set "like".
        for (input, expected) in [
            ("Um, like, we need more time.", "We need more time."),
            ("it was, like, really good, and she likes Prameen", "It was really good, and she likes Prameen"),
            ("I would like a coffee.", "I would like a coffee."),
            // The tester's dictation: "um" and the bare filler "like"s go, the real ones stay.
            ("Um because like I'm seeing my transcript. It still has some likes in here. Things like that.",
             "Because I'm seeing my transcript. It still has some likes in here. Things like that."),
            ("Like if you double tap the button you can just like hold down or it's like a toggle.",
             "If you double tap the button you can just hold down or it's like a toggle."),
        ] {
            let out = Dictation.render(input, leadingSpace: "", structure: true)
            check(out == expected, "filler like end to end: \(input)", out.debugDescription)
        }
    }

    /// The flat email in Gmail: the greeting/sign-off break was only decided at
    /// release, and in a keystroke app that rewrite (-227 +235 = 246 events)
    /// exceeded `correctionEventBudget` and was refused, so the email stayed one
    /// paragraph. These replay a dictation word by word, the way the committer
    /// delivers it, and pin both halves of the fix: the live steps stay
    /// append-only, and what is left for the release pass fits the budget.
    private static func runEmailAndListCases() {
        report("case: emails and lists reach the screen formatted")

        let emails: [(name: String, raw: String, want: String, fitsBudget: Bool)] = [
            ("a grade email, greeting and sign-off",
             "Good morning, Mr. Johnson. I would like to ask you to update my grade in the grade book from a 97 to a 98 so my average will go to a 99. I would really appreciate it if you did that since this semester is about to end. Sincerely, Samira.",
             "Good morning, Mr. Johnson.\n\nI would like to ask you to update my grade in the grade book from a 97 to a 98 so my average will go to a 99. I would really appreciate it if you did that since this semester is about to end.\n\nSincerely, Samira.", true),
            ("an email whose body is a numbered list",
             "Good morning, Emily. The three things that I really like about talkflow is number one. It's free. Number two, it's available anywhere. And number three, it's completely open source under the MIT license. So you can use it whenever you want. Best, Samir.",
             "Good morning, Emily.\n\nThe three things that I really like about talkflow is:\n1. It's free.\n2. It's available anywhere.\n3. It's completely open source under the MIT license. So you can use it whenever you want.\n\nBest, Samir.", false) // list rewrite is ~195 events: delivered via Accessibility, refused over keystrokes until the budget is measured
        ]
        for email in emails {
            let words = email.raw.split(separator: " ").map(String.init)
            var screen = ""
            var liveAppendOnly = true
            for count in 1...words.count {
                let next = Dictation.render(words.prefix(count).joined(separator: " "), leadingSpace: "", structure: false)
                if FieldSync.edit(from: screen, to: next).deleting > 0 { liveAppendOnly = false }
                screen = next
            }
            check(liveAppendOnly, "\(email.name): every live step is an append")

            let final = Dictation.render(email.raw, leadingSpace: "", structure: true)
            check(final == email.want, "\(email.name): final text", final.debugDescription)

            let edit = FieldSync.edit(from: screen, to: final)
            check(Dictation.correctionIsAffordable(deleting: edit.deleting, inserting: edit.inserting, via: .accessibility),
                  "\(email.name): the release rewrite is deliverable via Accessibility")
            if email.fitsBudget {
                check(Dictation.correctionIsAffordable(deleting: edit.deleting, inserting: edit.inserting, via: .keystrokes("test")),
                      "\(email.name): the release rewrite fits the keystroke budget",
                  "-\(edit.deleting) +\(edit.inserting.count) = \(Dictation.eventCost(deleting: edit.deleting, inserting: edit.inserting)) events")
            }
        }

        let renders: [(String, String, String)] = [
            ("ordinal cues become a numbered list",
             "My grocery list is first, milk. Second, eggs. Third, bread.",
             "My grocery list is:\n1. Milk.\n2. Eggs.\n3. Bread."),
            // From Gmail: the third item was left inside the second.
            ("'third of all' continues a list",
             "Three things, first, talk to 50 customers. Second, build in public and third of all you could submit your product to Product Hunt.",
             "Three things:\n1. Talk to 50 customers.\n2. Build in public\n3. You could submit your product to Product Hunt."),
            ("a lone 'first of all' is prose",
             "First of all, thanks for coming to the meeting today.",
             "First of all, thanks for coming to the meeting today."),
            ("a single 'number one' is just a phrase",
             "I think talkflow is number one in my book.",
             "I think talkflow is number one in my book."),
            ("a greeting whisper wrote without a comma",
             "Good morning Emily. Three things I really like about it are fast. Thank you so much for using it. Best, Samir.",
             "Good morning Emily.\n\nThree things I really like about it are fast. Thank you so much for using it.\n\nBest, Samir."),
            ("a chat greeting with no name is not split",
             "Hey, what's up with the build today.",
             "Hey, what's up with the build today."),
            // The Gmail dictation: whisper put no comma or period before
            // "best", so the sign-off was never found.
            ("a sign-off with no punctuation before it, in an email",
             "Good morning Emily. Thank you so much again for using talkflow best Samira",
             "Good morning Emily.\n\nThank you so much again for using talkflow\n\nBest, Samira"),
            ("'the best option' is prose, not a sign-off",
             "Good morning Emily. I looked at all three vendors and this is the best option we have right now.",
             "Good morning Emily.\n\nI looked at all three vendors and this is the best option we have right now."),
            ("a chat message ending 'thanks Sam' is not an email",
             "Can you send me the file before the meeting today please thanks Sam",
             "Can you send me the file before the meeting today please thanks Sam"),
            ("without a greeting a bare closer stays in the sentence",
             "I asked everyone on the team who did the launch video best Sam",
             "I asked everyone on the team who did the launch video best Sam"),
            // Gmail showed "3 p.M." and "p.M. Where": the capitalisation pass
            // treated the period inside "p.m." as a sentence end.
            ("a.m. and p.m. keep their case",
             "Let's meet at 3 p.m. where we can talk, or at 9 a.m. if that works.",
             "Let's meet at 3 p.m. where we can talk, or at 9 a.m. if that works."),
            ("e.g. and i.e. are not sentence ends",
             "Bring snacks, e.g. chips, i.e. anything salty.",
             "Bring snacks, e.g. chips, i.e. anything salty."),
            ("a spoken period still starts a sentence",
             "that is all period see you tomorrow",
             "That is all. See you tomorrow"),
            ("a spoken new paragraph survives the sign-off pass",
             "Hi Sarah new paragraph can you review the deck and tell me what you think. Thanks, Samir.",
             "Hi Sarah\n\nCan you review the deck and tell me what you think.\n\nThanks, Samir.")
        ]
        for (name, raw, want) in renders {
            let got = Dictation.render(raw, leadingSpace: "", structure: true)
            check(got == want, name, got.debugDescription)
        }

        // whisper copies the prompt's style: a terse "Vocabulary: talkflow."
        // turned a punctuated clip into "hey can you check ... let me know".
        let prompt = Transcriber.vocabularyPrompt
        check(prompt.contains("talkflow"), "the whisper prompt names talkflow")
        check(Transcriber.prompt(forFullName: "Samir Kharel") == "I'm Samir, and I use talkflow, a dictation app.",
              "the whisper prompt names this Mac's user, for sign-offs")
        check(Transcriber.prompt(forFullName: "jo") == "I'm Jo, and I use talkflow, a dictation app.",
              "the user's first name is capitalised")
        check(Transcriber.prompt(forFullName: "") == "I use talkflow, a dictation app."
              && Transcriber.prompt(forFullName: "admin2") == "I use talkflow, a dictation app.",
              "no usable name: the sentence goes without one")
        check(prompt.first?.isUppercase == true && prompt.hasSuffix("."),
              "the whisper prompt is a cased, punctuated sentence", prompt.debugDescription)
        check(Transcriber.multipartBody(wav: Data(), boundary: "b", prompt: prompt).range(of: Data("name=\"prompt\"\r\n\r\n\(prompt)\r\n".utf8)) != nil,
              "the prompt is sent as its own form field")

        check(LiveType.isBrowser(bundleID: "com.google.Chrome"), "Chrome gets Shift+Return for line breaks")
        check(!LiveType.isBrowser(bundleID: "com.tinyspeck.slackmacgap"), "Slack keeps unicode newlines")
    }

    /// Spoken self-corrections, stutters and comma-set hedges are collapsed at
    /// release by `SelfCorrection`, which may only delete whole words. The
    /// negatives matter more than the positives: deleting a word the user
    /// meant is worse than leaving a false start in.
    private static func runSelfCorrectionCases() {
        report("case: self-corrections collapse, and nothing the user meant is deleted")

        let pure: [(String, String)] = [
            // corrections: marker plus a replacement of the same kind
            ("let's change that to Friday, wait no, Thursday", "let's change that to Thursday"),
            ("let's change that to Friday wait no Thursday", "let's change that to Thursday"),
            ("Meet at 2, no wait, 3.", "Meet at 3."),
            ("Meet at 2 pm, no wait, 3 pm.", "Meet at 3 pm."),
            ("Meet at 2. No wait, 3.", "Meet at 3."),
            ("Send it to Sarah, sorry, Sam.", "Send it to Sam."),
            ("We met on Monday, actually, Tuesday.", "We met on Tuesday."),
            ("Let's do it tomorrow, scratch that, let's do it Monday.", "Let's do it Monday."),
            ("We'll go. Scratch that, we'll stay.", "We'll stay."),
            ("I went home, I mean I went to the office.", "I went to the office."),
            // From a Gmail dictation: markers people chain, and a time said as
            // two numbers.
            ("Let's have a meeting on Thursday, wait actually Saturday at 3 p.m.",
             "Let's have a meeting on Saturday at 3 p.m."),
            ("Let's meet at 3 p.m. Wait actually no 7 30 p.m. where we can talk.",
             "Let's meet at 7 30 p.m. where we can talk."),
            ("Let's actually have a meeting on Thursday, wait actually Saturday at 3 p.m. Wait actually no 7 30 p.m. where we can talk about your product.",
             "Let's actually have a meeting on Saturday at 7 30 p.m. where we can talk about your product."),
            ("Meet at 2 30, no wait, 3.", "Meet at 3."),
            ("I'll be there Friday, wait, Saturday.", "I'll be there Saturday."),
            ("We meet Friday, actually no, Saturday.", "We meet Saturday."),
            // The replacement restates the sentence: "let's make that 4pm".
            ("Let's meet tomorrow at 7pm. Wait, actually let's make that 4pm.", "Let's meet tomorrow at 4pm."),
            ("Meet at 2, no wait, make that 3.", "Meet at 3."),
            ("Let's do Friday, wait no, let's do Thursday.", "Let's do Thursday."),
            // Times and numbers, every marker and lead-in people use.
            ("Let's meet at 7pm. Wait, make that 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm. Actually, 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm. Actually, let's make it 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm. Actually let's say 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm. Sorry, I meant 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm, I mean 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm, or rather 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm, correction, 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm. Wait, no, let's make that 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm. Oh wait, actually 4pm.", "Let's meet at 4pm."),
            ("Let's meet at 7pm, no wait, 4pm works better.", "Let's meet at 4pm works better."),
            ("The meeting is at three, no, four o'clock.", "The meeting is at three, no, four o'clock."),
            ("The meeting is at three, no wait, four o'clock.", "The meeting is at four o'clock."),
            ("It costs $20, no wait, $30.", "It costs $30."),
            ("Call me at 3:30, I mean 4:30.", "Call me at 4:30."),
            ("We need 50 units, sorry, 500 units.", "We need 500 units."),
            ("Let's meet at 7pm tomorrow. Wait, actually let's make that 4pm tomorrow.", "Let's meet at 4pm tomorrow."),
            // Compound replacements: the new value is several parts (day, "at",
            // time) and replaces the whole old phrase, not one token.
            ("Hey, let's meet tomorrow at 3pm. Actually, let's make that Tuesday at 2pm.", "Hey, let's meet Tuesday at 2pm."),
            ("Hey, let's meet tomorrow at 3pm actually, let's make that Tuesday at 2pm.", "Hey, let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm, wait no, Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm wait no Tuesday at 2pm", "Let's meet Tuesday at 2pm"),
            ("Let's meet tomorrow at 3pm. No wait, Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm. Oh wait, Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm, sorry, Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm, I mean Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm, or rather Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm. Correction, Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm. Make that Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm. Actually, let's say Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm. Sorry, I meant Tuesday at 2pm.", "Let's meet Tuesday at 2pm."),
            ("Let's meet tomorrow at 3pm. Actually, how about Tuesday at 2pm?", "Let's meet Tuesday at 2pm?"),
            ("Let's meet tomorrow at 3 p.m. Wait, Tuesday at 2 p.m.", "Let's meet Tuesday at 2 p.m."),
            ("The deadline is Monday the 5th, no wait, Tuesday the 6th.", "The deadline is Tuesday the 6th."),
            ("The deadline is Monday the 5th no wait Tuesday the 6th", "The deadline is Tuesday the 6th"),
            ("Let's meet at 3 in the park, no wait, at 4 in the park.", "Let's meet at 4 in the park."),
            ("Her birthday is June 3rd, sorry, July 3rd.", "Her birthday is July 3rd."),
            ("Her birthday is June 3rd, I mean July 4th.", "Her birthday is July 4th."),
            ("The flight leaves Friday at 6 am, wait no, Saturday at 7 am.", "The flight leaves Saturday at 7 am."),
            ("Send it to Sarah from sales, sorry, Tom from marketing.", "Send it to Tom from marketing."),
            ("Book a table for 4 at 7, actually, for 6 at 8.", "Book a table for 6 at 8."),
            // Every marker on a plain value, with and without commas.
            ("Call me at 5, wait, 6.", "Call me at 6."),
            ("Call me at 5 no wait 6", "Call me at 6"),
            ("Call me at 5 wait no 6", "Call me at 6"),
            ("Call me at 5. Oh wait, 6.", "Call me at 6."),
            ("Call me at 5. Sorry, 6.", "Call me at 6."),
            ("Call me at 5, or rather 6.", "Call me at 6."),
            ("Call me at 5. Correction, 6.", "Call me at 6."),
            ("Call me at 5, make that 6.", "Call me at 6."),
            ("Call me at 5, I mean 6.", "Call me at 6."),
            ("Call me at 5. Actually, it's 6.", "Call me at 6."),
            ("The budget is $500, wait no, $700.", "The budget is $700."),
            ("The budget is 500 dollars, sorry, 700 dollars.", "The budget is 700 dollars."),
            ("We grew 20%, I mean 25%.", "We grew 25%."),
            ("The meeting is on Wednesday. Wait, no, Thursday.", "The meeting is on Thursday."),
            ("The launch is in September, actually, October.", "The launch is in October."),
            ("Ask Priya, I mean Maria.", "Ask Maria."),
            ("We're flying to Denver, no wait, Boston.", "We're flying to Boston."),
            ("Meet me at Starbucks, sorry, Peet's.", "Meet me at Peet's."),
            // Plain words: only after an unmistakable marker, or "or rather".
            ("Bring the red folder, wait no, the blue folder.", "Bring the blue folder."),
            ("I'll take the train, no wait, the bus.", "I'll take the bus."),
            ("It was good, or rather great.", "It was great."),
            ("Meet me in the lobby, wait no, in the garden.", "Meet me in the garden."),
            // Chained twice, and two corrections in one dictation.
            ("Meet at 3, no wait, 4, no wait, 5.", "Meet at 5."),
            ("Let's do Monday, actually, Tuesday, no wait, Wednesday.", "Let's do Wednesday."),
            ("Meet at 3, wait, 4. Bring Tom, sorry, Sam.", "Meet at 4. Bring Sam."),
            ("Lunch on Friday, wait no, Thursday. Dinner at 7, I mean 8.", "Lunch on Thursday. Dinner at 8."),
            ("Fly out Monday at 9, no wait, Tuesday at 10, and back Friday, sorry, Saturday.",
             "Fly out Tuesday at 10, and back Saturday."),
            // Lowercase, unpunctuated speech-to-text.
            ("lets meet at 3 wait no 4", "lets meet at 4"),
            ("send it to sarah wait no john", "send it to sarah wait no john"),
            // Compound negatives: an answer, a list, a new thought.
            ("Is it Monday at 3? No, Tuesday at 4.", "Is it Monday at 3? No, Tuesday at 4."),
            ("I'm free Monday, actually Tuesday too.", "I'm free Monday, actually Tuesday too."),
            ("I'll pay 20 dollars, actually, 30 is fine.", "I'll pay 20 dollars, actually, 30 is fine."),
            ("I'll pay 20 dollars, no wait, 30 is fine.", "I'll pay 20 dollars, no wait, 30 is fine."),
            ("We met on Monday, sorry, Tuesday was busy.", "We met on Monday, sorry, Tuesday was busy."),
            ("I like Monday at 3, I mean it, Tuesday at 4 is worse.", "I like Monday at 3, I mean it, Tuesday at 4 is worse."),
            ("Call Sarah, actually Tom is out today.", "Call Sarah, actually Tom is out today."),
            ("It's the red one, I mean the one by the door.", "It's the red one, I mean the one by the door."),
            ("Sorry, I meant to call you at 5.", "Sorry, I meant to call you at 5."),
            ("Actually, let's make that work on Tuesday.", "Actually, let's make that work on Tuesday."),
            ("Make that happen by Friday.", "Make that happen by Friday."),
            ("Correction fluid is on the desk.", "Correction fluid is on the desk."),
            ("I'd rather go on Monday.", "I'd rather go on Monday."),
            ("Wait no longer than 5 minutes.", "Wait no longer than 5 minutes."),
            ("Sorry Tom, Sarah is out until Monday.", "Sorry Tom, Sarah is out until Monday."),
            ("It was good, I mean really good.", "It was good, I mean really good."),
            ("I'm sorry, Monday doesn't work.", "I'm sorry, Monday doesn't work."),
            ("No, Friday works.", "No, Friday works."),
            ("Oh wait, I forgot the keys.", "Oh wait, I forgot the keys."),
            ("Never mind, it's fine.", "Never mind, it's fine."),
            ("The train is red, no wait, it's the bus that's red.", "The train is red, no wait, it's the bus that's red."),
            ("I said Monday, actually.", "I said Monday, actually."),
            ("He scored 3, then 4, then 5.", "He scored 3, then 4, then 5."),
            ("Monday, Tuesday, or Wednesday all work.", "Monday, Tuesday, or Wednesday all work."),
            // A lead-in sets off a weak marker, but "actually make that" is
            // still not one; a changed plain word needs a full replacement.
            ("We could actually make that work by Friday.", "We could actually make that work by Friday."),
            ("I actually make it 5 times a week.", "I actually make it 5 times a week."),
            ("I'd actually say Monday at 3 works.", "I'd actually say Monday at 3 works."),
            ("Bring the red folder, wait no, the blue folder is better.", "Bring the red folder, wait no, the blue folder is better."),
            ("Bring the red folder wait no the blue folder", "Bring the red folder wait no the blue folder"),
            ("Pick the big red box, wait no, the small blue box.", "Pick the big red box, wait no, the small blue box."),
            // Days, months, names.
            ("Let's meet on Monday. Actually, let's make it Tuesday.", "Let's meet on Tuesday."),
            ("Let's meet Monday. Wait, I meant Tuesday.", "Let's meet Tuesday."),
            ("It is due on March 5th, no wait, March 6th.", "It is due on March 6th."),
            ("The party is in June, sorry, July.", "The party is in July."),
            ("Tell John, actually tell Mike.", "Tell Mike."),
            ("Send it to Sarah, no wait, send it to Sam.", "Send it to Sam."),
            ("Email Sarah, wait, I mean Sam, about the report.", "Email Sam, about the report."),
            ("Invite Priya, no wait, Priyanka.", "Invite Priyanka."),
            // Plain words, only after an unmistakable marker.
            ("I like cats, wait no, dogs.", "I like dogs."),
            // Unpunctuated, so "is" below could just as well be a swap: left alone.
            ("There is no wait, fine.", "There is no wait, fine."),
            ("He said yes, wait no, it\'s fine.", "He said yes, wait no, it\'s fine."),
            // New rules must not reach too far.
            ("I'll call at 5, actually it's raining, so no.", "I'll call at 5, actually it's raining, so no."),
            ("He told me to ignore that. Fine.", "He told me to ignore that. Fine."),
            ("Please strike that chord again.", "Please strike that chord again."),
            ("It is the 5th, I mean it, we are late.", "It is the 5th, I mean it, we are late."),
            ("Oh, that is great news.", "Oh, that is great news."),
            // Whole-clause retractions.
            ("Let's go to the park. Strike that. Let's go home.", "Let's go home."),
            ("Order pizza, scratch that, order sushi.", "Order sushi."),
            ("We should leave now, ignore that, we should wait.", "We should wait."),
            // "scratch that" after a filler word or without commas, and a value
            // swap that keeps the words around it.
            ("it'll be like 10 to 20, actually scratch that, it'll be like 10 to 30 seconds long and it's just going to be a short and punchy reel",
             "it'll be like 10 to 30 seconds long and it's just going to be a short and punchy reel"),
            ("it'll be like 10 to 20 actually scratch that it'll be like 10 to 30 seconds long",
             "it'll be like 10 to 30 seconds long"),
            ("It'll be like 10 to 20, actually, scratch that, it'll be like 10 to 30 seconds.",
             "It'll be like 10 to 30 seconds."),
            ("It'll be like 10 to 20, wait, scratch that, 10 to 30 seconds.",
             "It'll be like 10 to 30 seconds."),
            ("it's gonna be 4 p.m., scratch that, 5 p.m. that works", "it's gonna be 5 p.m. that works"),
            ("Let's meet at 4 p.m., scratch that, 5 p.m.", "Let's meet at 5 p.m."),
            ("Let's meet at 4 p.m. Scratch that. 5 p.m. works.", "Let's meet at 5 p.m. works."),
            ("Let's meet at 4 pm, scratch that, 5 pm works for me.", "Let's meet at 5 pm works for me."),
            ("It starts at 4, actually scratch that, 5.", "It starts at 5."),
            ("Meet on Friday, oh scratch that, Thursday.", "Meet on Thursday."),
            ("Okay scratch that, the budget is 20 dollars.", "Okay scratch that, the budget is 20 dollars."),
            ("Send it to Sarah, scratch that, send it to Sam.", "Send it to Sam."),
            ("I'll call him tomorrow, scratch that, I'll text him instead.", "I'll text him instead."),
            ("Buy milk. Actually scratch that. Buy eggs.", "Buy eggs."),
            ("Let's go to the park, actually scratch that, let's go home.", "Let's go home."),
            ("Let's go to the park, um, scratch that, let's go home.", "Let's go home."),
            ("First line.\nActually scratch that, second line.", "Second line."),
            ("Call Sam at 3, scratch that, scratch that, call Sam at 4.", "Call Sam at 4."),
            ("Pay 20 dollars, strike that, pay 30 dollars.", "Pay 30 dollars."),
            ("Ship it Monday, disregard that, ship it Friday.", "Ship it Friday."),
            ("Let's meet at 4, scratch that", "Let's meet at 4, scratch that"),
            ("We'll go at 6 am, scratch that, 7 am, and then eat.", "We'll go at 7 am, and then eat."),
            // "actually no not a short, <restart>": the negated phrase is skipped
            ("let's make the demo video 45 minutes and then we'll just add a short, actually no not a short, we'll just add a long youtube video",
             "let's make the demo video 45 minutes and then we'll just add a long youtube video"),
            ("We'll add a short, no wait not a short, we'll add a long video.", "We'll add a long video."),
            ("I want a red one, actually not a red one, I want a blue one.", "I want a blue one."),
            ("It is not a short, it is long.", "It is not a short, it is long."),
            ("I like it, actually not bad, I mean good.", "I like it, actually not bad, I mean good."),
            // not commands
            ("Please, scratch that itch.", "Please, scratch that itch."),
            ("You can scratch that itch later, actually.", "You can scratch that itch later, actually."),
            ("I need to scratch that itch.", "I need to scratch that itch."),
            ("Actually scratch that.", "Actually scratch that."),
            ("The cat will scratch that couch, probably.", "The cat will scratch that couch, probably."),
            ("He told me to strike that chord, actually.", "He told me to strike that chord, actually."),
            // stutters and restarts
            ("the the meeting is at noon", "the meeting is at noon"),
            ("The the meeting is at noon.", "The meeting is at noon."),
            ("I I think so.", "I think so."),
            ("we should we should go now", "we should go now"),
            // hedges, only where commas set them off
            ("Basically, we need more users.", "We need more users."),
            ("It was, you know, kind of weird.", "It was kind of weird."),
            ("That's the plan, I guess.", "That's the plan."),
            // "like" as filler goes only where commas set it off; the verb and the quote stay.
            ("It was, like, really good.", "It was really good."),
            ("Like, I think we should go.", "I think we should go."),
            ("So, like, the demo is ready.", "So the demo is ready."),
            ("She likes Prameen.", "She likes Prameen."),
            ("I like it.", "I like it."),
            ("I was like, no way.", "I was like, no way."),
            ("It looks like rain.", "It looks like rain."),
            ("It tastes like chicken, like.", "It tastes like chicken, like."),
            // Bare filler "like" (no commas): only where it opens a clause or sits before a bare verb.
            ("Like if you double tap the button it toggles.", "If you double tap the button it toggles."),
            ("Um because like I'm seeing my transcript.", "Um because I'm seeing my transcript."),
            ("and like we need to ship it today", "and we need to ship it today"),
            ("So like if you want to come, text me.", "So if you want to come, text me."),
            ("Okay, like when you open it the app crashes.", "Okay, when you open it the app crashes."),
            ("Like I need that.", "Like I need that."),
            ("You can just like hold down the key.", "You can just hold down the key."),
            ("You need to like press it twice.", "You need to press it twice."),
            ("but like it's not a big deal", "but it's not a big deal"),
            ("I'll like go there after lunch.", "I'll go there after lunch."),
            ("Like there's no way to turn it off.", "There's no way to turn it off."),
            // ...and every real "like" stays.
            ("Like I said, it's fine.", "Like I said, it's fine."),
            ("Like I care.", "Like I care."),
            ("Like I care about that.", "Like I care about that."),
            ("Like you do every morning, stretch first.", "Like you do every morning, stretch first."),
            ("and like I was saying, it works", "and like I was saying, it works"),
            ("Like that's going to happen.", "Like that's going to happen."),
            ("Like it or not, we ship Friday.", "Like it or not, we ship Friday."),
            ("Like most people, I use it daily.", "Like most people, I use it daily."),
            ("It's like a toggle.", "It's like a toggle."),
            ("Things like that.", "Things like that."),
            ("It looks like I'm late.", "It looks like I'm late."),
            ("It feels like we should wait.", "It feels like we should wait."),
            ("It seems like you're busy.", "It seems like you're busy."),
            ("I feel like if we wait it breaks.", "I feel like if we wait it breaks."),
            ("Would you like help with that?", "Would you like help with that?"),
            ("I would like to go home.", "I would like to go home."),
            ("I'd like to see it.", "I'd like to see it."),
            ("You can like the post later.", "You can like the post later."),
            ("You will like it.", "You will like it."),
            ("You're going to like this.", "You're going to like this."),
            ("I just like it.", "I just like it."),
            ("I just like going there.", "I just like going there."),
            ("Dogs like walks.", "Dogs like walks."),
            ("I hate it and like it at the same time.", "I hate it and like it at the same time."),
            ("Eat what you want and like what you eat.", "Eat what you want and like what you eat."),
            ("It'll take like 10 minutes.", "It'll take like 10 minutes."),
            ("I was like no way.", "I was like no way."),
            ("She is like her mother.", "She is like her mother."),
            ("Do it just like I showed you.", "Do it just like I showed you."),
            ("It works just like you would expect.", "It works just like you would expect."),
            ("People like you make it better.", "People like you make it better."),
            ("Kids like when you read to them.", "Kids like when you read to them."),
            ("I don't like when it rains.", "I don't like when it rains."),
            ("Tools like copy and paste help.", "Tools like copy and paste help."),
            ("Features like search are coming.", "Features like search are coming."),
            ("Not like I'd know.", "Not like I'd know."),
            ("They like it when we visit.", "They like it when we visit."),
            ("Like you know what I mean.", "You know what I mean."),
            ("Things like apples, like pears, are fine.", "Things like apples, like pears, are fine."),
            // negatives: must come back untouched
            ("No, I don't think so.", "No, I don't think so."),
            // An answer, not a correction: a lone "no" is never a marker.
            ("Is it Friday? No, Thursday.", "Is it Friday? No, Thursday."),
            ("I'll be there at 5, wait for me.", "I'll be there at 5, wait for me."),
            ("Wait, let me check.", "Wait, let me check."),
            ("I actually liked it.", "I actually liked it."),
            ("Is Friday or Thursday better?", "Is Friday or Thursday better?"),
            // Decided: emphasis, not a correction. Nothing precedes the
            // marker, so there is nothing for it to replace.
            ("no no no I love it", "no no no I love it"),
            ("I like both, I mean really both.", "I like both, I mean really both."),
            ("I'm sorry, Sarah, I can't make it.", "I'm sorry, Sarah, I can't make it."),
            ("I can't make it to Paris, sorry, Tom will go instead.", "I can't make it to Paris, sorry, Tom will go instead."),
            ("I'll pay 20, actually, 30 is fine.", "I'll pay 20, actually, 30 is fine."),
            ("There is no wait time on Friday.", "There is no wait time on Friday."),
            ("I know that that is true.", "I know that that is true."),
            ("I gave her her book.", "I gave her her book."),
            ("It was very very good.", "It was very very good."),
            ("I guess so.", "I guess so."),
            ("I kind of like it.", "I kind of like it."),
            ("You know the answer.", "You know the answer."),
            ("It was good, kind of.", "It was good, kind of."),
            ("Please scratch that itch.", "Please scratch that itch."),
            // Collapsing would need "three coffees", an insertion; "Order
            // three." would drop a word the user meant. Left alone.
            ("Order two coffees, make that three.", "Order two coffees, make that three."),
            ("I would like a coffee.", "I would like a coffee."),
            // Widened rules: plain swaps, sentence-start names, commands, restarts, false starts.
            ("Make the button blue, I mean green.", "Make the button green."),
            ("Put the logo on the left, sorry, the right.", "Put the logo on the right."),
            ("Use a dropdown, actually no, a toggle.", "Use a toggle."),
            ("Tell John. Wait, no. Mike.", "Tell Mike."),
            ("I want you to refactor the whole file. Actually, just refactor the render function.", "I want you to just refactor the render function."),
            ("Can you rewrite this in Rust? Actually, never mind, keep it in Swift.", "Keep it in Swift."),
            ("First fix the tests. Wait, no, first pull the latest changes.", "First pull the latest changes."),
            // Restart rule 3 leaves a new sentence that points back alone: deleting the old one loses what "him"/"it"/"there" means.
            ("Ask Tom. Wait, no, ask him tomorrow.", "Ask Tom. Wait, no, ask him tomorrow."),
            ("Move the meeting. Wait, no, move it to Friday.", "Move the meeting. Wait, no, move it to Friday."),
            ("Call Sarah. Wait, no, call her after lunch.", "Call Sarah. Wait, no, call her after lunch."),
            ("Ping the team. Actually, no, ping them on Slack.", "Ping the team. Actually, no, ping them on Slack."),
            ("Send the report to Tom. Wait, no, send it to Sarah.", "Send the report to Tom. Wait, no, send it to Sarah."),
            ("Book the flight. Wait, no, book that tomorrow.", "Book the flight. Wait, no, book that tomorrow."),
            ("Open the file. Wait, no, open this one.", "Open the file. Wait, no, open this one."),
            ("Check the logs. Wait, no, check those first.", "Check the logs. Wait, no, check those first."),
            ("Meet at the cafe. Wait, no, meet there at noon.", "Meet at the cafe. Wait, no, meet there at noon."),
            ("Ask Tom. Wait, no, ask Sarah to call him.", "Ask Tom. Wait, no, ask Sarah to call him."),
            ("Text Anna. Wait, no, text her husband.", "Text Anna. Wait, no, text her husband."),
            ("Book a table. Wait, no, book one for six.", "Book a table. Wait, no, book one for six."),
            ("Review the PR. Wait, no, review these later.", "Review the PR. Wait, no, review these later."),
            ("Ask Tom. Wait, no. Ask him tomorrow.", "Ask Tom. Wait, no. Ask him tomorrow."),
            ("Ask Tom to call. Wait, no, ask him to text.", "Ask Tom to call. Wait, no, ask him to text."),
            ("Call Tom and Sarah. Wait, no, call both tomorrow.", "Call Tom and Sarah. Wait, no, call both tomorrow."),
            ("Ask Tom. Wait, no, ask if he\u{2019}s free.", "Ask Tom. Wait, no, ask if he\u{2019}s free."),
            // Still corrected: nothing in the new sentence points back.
            ("Ask Tom. Wait, no, ask Sarah.", "Ask Sarah."),
            ("Tell Mike. Wait, no, tell Sarah instead.", "Tell Sarah instead."),
            ("Call Tom. Actually, no, call Sarah tomorrow.", "Call Sarah tomorrow."),
            ("Email the client. Wait, no, email the designer.", "Email the designer."),
            ("Move the meeting. Wait, no, move the call to Friday.", "Move the call to Friday."),
            ("Meet at the cafe. Wait, no, meet here.", "Meet here."),
            ("Ping the team. Actually, no, ping the whole company.", "Ping the whole company."),
            ("It works on Mac. Wait, no, it fails on Linux.", "It fails on Linux."),
            ("Delete the old migration. Wait, don't delete it, just rename it.", "Don't delete it, just rename it."),
            ("Can you make the, can you change the font size?", "Can you change the font size?"),
            ("Let's ship today, start over, let's ship tomorrow.", "Let's ship today, start over, let's ship tomorrow."),
            ("Turn left, I mean right.", "Turn right."),
            ("Make it bigger, sorry, smaller.", "Make it smaller."),
            ("I'll have the soup, actually, the salad.", "I'll have the salad."),
            ("Order the pasta, I meant the pizza.", "Order the pizza."),
            ("Tell John. Wait, no. Tell Mike.", "Tell Mike."),
            ("I'll go, wait no, I'll stay.", "I'll stay."),
            ("Delete it. Actually, don't delete it, archive it.", "Don't delete it, archive it."),
            ("Can you rewrite this in Rust? Never mind, keep it in Swift.", "Can you rewrite this in Rust? Never mind, keep it in Swift."),
            ("Make it blue, undo that, make it green.", "Make it blue, undo that, make it green."),
            ("So, can you make the, can you change the font size?", "So, can you change the font size?"),
            ("We should go, I mean soon.", "We should go, I mean soon."),
            ("Great job, I mean that.", "Great job, I mean that."),
            ("It's not red, I mean blue.", "It's not red, I mean blue."),
            ("Tell John. Sorry. Mike.", "Tell John. Sorry. Mike."),
            ("Ask John. Wait, no. Thanks.", "Ask John. Wait, no. Thanks."),
            ("I'm tired. Actually, I'm going to bed.", "I'm tired. Actually, I'm going to bed."),
            ("What are you looking at, what are you doing?", "What are you looking at, what are you doing?"),
            ("Look at the last commit, undo that, and rerun the tests.", "Look at the last commit, undo that, and rerun the tests."),
            ("If it fails, start over, then check the logs.", "If it fails, start over, then check the logs."),
            ("Oh, never mind, it's fine.", "Oh, never mind, it's fine."),
            ("Okay, actually never mind, it's fine.", "Okay, actually never mind, it's fine."),
            ("I'll call him, never mind.", "I'll call him, never mind."),
            ("It's raining, never mind, we'll go anyway.", "It's raining, never mind, we'll go anyway."),
            ("We need to start over from scratch.", "We need to start over from scratch."),
            ("Please delete that file.", "Please delete that file."),
            ("Thanks for the gift, sorry, the late reply.", "Thanks for the gift, sorry, the late reply."),
            ("Let's ship today, wait, start over, let's ship tomorrow.", "Let's ship tomorrow."),
            ("Delete the branch. Wait, don't delete it yet, we still need it.", "Don't delete it yet, we still need it."),
            ("Bring the charger. Wait, don't bring the charger, I have one.", "Don't bring the charger, I have one."),
            ("Review the PR. Actually, only review the tests.", "Only review the tests."),
            // Fix round 1: ordinary dictation the widened rules must leave alone.
            ("We have plan A, we have plan B.", "We have plan A, we have plan B."),
            ("Pick option A, pick option B, or skip both.", "Pick option A, pick option B, or skip both."),
            ("If it's type A, if it's type B, do nothing.", "If it's type A, if it's type B, do nothing."),
            ("I got an A, I got a B, and a C in chemistry.", "I got an A, I got a B, and a C in chemistry."),
            ("You can take route A, you can take route B.", "You can take route A, you can take route B."),
            ("Use vitamin A, use vitamin C too.", "Use vitamin A, use vitamin C too."),
            ("Fix bug A, fix bug B, then deploy.", "Fix bug A, fix bug B, then deploy."),
            ("we have plan a, we have plan b.", "we have plan a, we have plan b."),
            ("If it fails, start over, if it works, ship it.", "If it fails, start over, if it works, ship it."),
            ("If you get lost, start over, if you get stuck, call me.", "If you get lost, start over, if you get stuck, call me."),
            ("When you're done, delete that, when you're not, keep it.", "When you're done, delete that, when you're not, keep it."),
            ("Select the first row, delete that, select the next row.", "Select the first row, delete that, select the next row."),
            ("Go to line 5, delete that, go to line 10.", "Go to line 5, delete that, go to line 10."),
            ("Close the tab, undo that, close the window.", "Close the tab, undo that, close the window."),
            ("Make it blue, wait, undo that, make it green.", "Make it blue, wait, undo that, make it green."),
            ("Clear the board, start over, clear the scores.", "Clear the board, start over, clear the scores."),
            ("Read the intro, wait, start over, read the intro again.", "Read the intro, wait, start over, read the intro again."),
            ("Come in. Oh, never mind the mess, it's fine.", "Come in. Oh, never mind the mess, it's fine."),
            ("Thanks for coming. Oh, never mind the dog, he's friendly.", "Thanks for coming. Oh, never mind the dog, he's friendly."),
            ("We got the deal. So never mind the old plan, we're going ahead.", "We got the deal. So never mind the old plan, we're going ahead."),
            ("Oh dear, you lost your keys. Never mind, we'll find them.", "Oh dear, you lost your keys. Never mind, we'll find them."),
            ("You missed the bus? Never mind, there's another one at five.", "You missed the bus? Never mind, there's another one at five."),
            ("Where's my phone? Never mind, found it.", "Where's my phone? Never mind, found it."),
            ("If it rains, actually never mind, we'll go anyway.", "If it rains, actually never mind, we'll go anyway."),
            ("My phone died at Costco. Oh no. Typical.", "My phone died at Costco. Oh no. Typical."),
            ("He's moving to Berlin. Wait, no. Seriously?", "He's moving to Berlin. Wait, no. Seriously?"),
            ("I just got an email from Google. Oh no. Unbelievable.", "I just got an email from Google. Oh no. Unbelievable."),
            ("I bought it on Amazon. Oh, no. Brilliant.", "I bought it on Amazon. Oh, no. Brilliant."),
            ("Tell Ben. Oh no. Ugh.", "Tell Ben. Oh no. Ugh."),
            ("Grab lunch with Alex. Oh no. Rain, again.", "Grab lunch with Alex. Oh no. Rain, again."),
            ("Ask Tom. Wait, no. Honestly, ask anyone.", "Ask Tom. Wait, no. Honestly, ask anyone."),
            ("Email Sarah. No wait. Instead, call her.", "Email Sarah. No wait. Instead, call her."),
            ("Ping Dave. Wait, no. Also, ping Lisa.", "Ping Dave. Wait, no. Also, ping Lisa."),
            ("Thanks John. I mean. Wow.", "Thanks John. I mean. Wow."),
            ("Meet me at the cafe on Main Street. Wait, no. Starbucks.", "Meet me at the cafe on Main Street. Wait, no. Starbucks."),
            ("Go ahead and explore. Actually, don't go too far, stay close.", "Go ahead and explore. Actually, don't go too far, stay close."),
            ("Have fun. Actually, don't have too much fun! See you soon.", "Have fun. Actually, don't have too much fun! See you soon."),
            ("Take your time. Actually, don't take too long, we need it Friday.", "Take your time. Actually, don't take too long, we need it Friday."),
            ("Have a drink. Actually, don't have it too strong.", "Have a drink. Actually, don't have it too strong."),
            ("I fixed the parser. Actually, just the parser tests are left.", "I fixed the parser. Actually, just the parser tests are left."),
            ("Did you read the book? Actually, the movie.", "Did you read the book? Actually, the movie."),
            // Fix round 2: positive evidence only.
            ("Call Priya. Wait, no. Maria.", "Call Maria."),
            ("Should we email Tom? Actually, never mind, let's call him.", "Let's call him."),
            ("Please send the report. Actually, never mind, I'll do it.", "I'll do it."),
            ("Did you run the tests? Sorry, just run the tests and tell me.", "Did you run the tests? Sorry, just run the tests and tell me."),
            ("Have you checked the logs? Sorry, just checked the logs, all good.", "Have you checked the logs? Sorry, just checked the logs, all good."),
            ("Hi Tom. Wait no. Phew.", "Hi Tom. Wait no. Phew."),
            ("I sent it to Jake. Wait no. Meh.", "I sent it to Jake. Wait no. Meh."),
            ("Thanks Mike. Wait, no. Whoa.", "Thanks Mike. Wait, no. Whoa."),
            ("Text Sarah. Wait, wait. Nah.", "Text Sarah. Wait, wait. Nah."),
            ("Thanks, Kevin. Wait, no. Congrats.", "Thanks, Kevin. Wait, no. Congrats."),
            ("Love you, Mom. Wait, no. Cheers.", "Love you, Mom. Wait, no. Cheers."),
            ("Good night, Dad. Wait, no. Hmmm.", "Good night, Dad. Wait, no. Hmmm."),
            ("Bye Anna. No wait. Gotcha", "Bye Anna. No wait. Gotcha"),
            ("Ping Raj. Wait, no. Lunch.", "Ping Raj. Wait, no. Lunch."),
            ("Hi Tom. Wait, no. Mike.", "Hi Tom. Wait, no. Mike."),
            ("Hi team. Actually, never mind, the meeting is cancelled.", "Hi team. Actually, never mind, the meeting is cancelled."),
            ("Good morning. Wait, never mind, see you at noon.", "Good morning. Wait, never mind, see you at noon."),
            ("Congrats on the launch. Actually, never mind, call me.", "Congrats on the launch. Actually, never mind, call me."),
            ("Thanks for the help. Actually, never mind, I figured it out.", "Thanks for the help. Actually, never mind, I figured it out."),
            ("Thanks for the gift. Sorry, the delay.", "Thanks for the gift. Sorry, the delay."),
            ("Sorry for the wait. Sorry, the noise.", "Sorry for the wait. Sorry, the noise."),
            ("Say the word the, say the word an.", "Say the word the, say the word an."),
            ("Search for the, search for an, search for a.", "Search for the, search for an, search for a."),
            // A retraction, a hedge ("I think she said"), then part of the old sentence said again with one value changed.
            ("So the pitch went really well. Ms. Lee said that she would invest $3 million in it. Actually, no, I think she said she would invest $4 million, and we would give her 10% of the company.",
                 "So the pitch went really well. Ms. Lee said that she would invest $4 million, and we would give her 10% of the company."),
            ("The kickoff was fine. Ms. Lee said that she would invest $3 million. Actually, no. I think she said she would invest $4 million actually for 10% of the company.",
                 "The kickoff was fine. Ms. Lee said that she would invest $4 million for 10% of the company."),
            ("The review is on Monday. No wait, I think the review is on Tuesday.",
                 "The review is on Tuesday."),
            ("Ana said the budget is 50 thousand, sorry, I mean she said the budget is 60 thousand.",
                 "Ana said the budget is 60 thousand."),
            ("Omar said the shipment would arrive at 9. Scratch that, I think he said the shipment would arrive at 11, so plan for the afternoon.",
                 "Omar said the shipment would arrive at 11, so plan for the afternoon."),
            ("Kenji told us the rent is $2,000 a month. Wait, no, he told us the rent is $2,400 a month.",
                 "Kenji told us the rent is $2,400 a month."),
            ("We hired Daniel for the design work. Actually, no, I think we hired Carlos for the design work.",
                 "We hired Carlos for the design work."),
            ("The bus leaves at 6 on Friday. Wait, I think the bus leaves at 7 on Friday.",
                 "The bus leaves at 7 on Friday."),
            // ... and never when it could be a new thought, a contrast, a new subject, an answer or a negation.
            ("Actually, no one came to the meeting.", "Actually, no one came to the meeting."),
            ("We invited 20 people. Actually, no one came to the meeting.", "We invited 20 people. Actually, no one came to the meeting."),
            ("I think he said yes.", "I think he said yes."),
            ("He asked if we would pay 12 million. I think he said yes.", "He asked if we would pay 12 million. I think he said yes."),
            ("He offered 12 million. Actually, I think that is too low.", "He offered 12 million. Actually, I think that is too low."),
            ("He offered 12 million last year. Actually, I think he offered 15 million this year.", "He offered 12 million last year. Actually, I think he offered 15 million this year."),
            ("Tom will pay 12 million. Actually, no, I think Sarah will pay 15 million.", "Tom will pay 12 million. Actually, no, I think Sarah will pay 15 million."),
            ("Should we meet at 3? Actually, no, I think we should meet at 4.", "Should we meet at 3? Actually, no, I think we should meet at 4."),
            ("Lena said she would pay 12 dollars. Actually, no, I think she said she would not pay 15 dollars.", "Lena said she would pay 12 dollars. Actually, no, I think she said she would not pay 15 dollars."),
            ("He would pay 12 dollars. Actually, no, I think she said he would pay 15 dollars.", "He would pay 12 dollars. Actually, no, I think she said he would pay 15 dollars."),
            ("Mia will bring 3 chairs. Sorry, I think Mia will bring 4 chairs.", "Mia will bring 3 chairs. Sorry, I think Mia will bring 4 chairs."),
            ("Priya said she would pay 12 dollars. Actually, no, I think she said she would pay 12 dollars too.", "Priya said she would pay 12 dollars. Actually, no, I think she said she would pay 12 dollars too."),
            ("Sam said he would pay 10 dollars.\nActually, no, I think he said he would pay 20 dollars.", "Sam said he would pay 10 dollars.\nActually, no, I think he said he would pay 20 dollars.")
        ]
        for (raw, want) in pure {
            let got = SelfCorrection.apply(to: raw)
            check(got == want, "\(raw.debugDescription) -> \(want.debugDescription)", got.debugDescription)
        }

        // The real pipeline, on what whisper actually returned.
        let spoken = Dictation.render("it'll be like 10 to 20, actually scratch that, it'll be like 10 to 30 seconds long and it's just going to be a short and punchy reel",
                                      leadingSpace: "", structure: true)
        check(!spoken.lowercased().contains("scratch") && spoken.contains("10 to 30") && !spoken.contains("20"),
              "pipeline: a spoken 'scratch that' leaves only the corrected range", spoken.debugDescription)
        let spokenTime = Dictation.render("Let's meet at 4 p.m., scratch that, 5 p.m. that works.", leadingSpace: "", structure: true)
        check(!spokenTime.contains("4") && spokenTime.contains("5 p.m."),
              "pipeline: scratch that swaps 4 p.m. for 5 p.m.", spokenTime.debugDescription)

        // The real pipeline, casual style: the cue as its own sentence, "actually" again in the restatement.
        let hedged = Dictation.render("The kickoff was fine. Ms. Lee said that she would invest $3 million. Actually, no. I think she said she would invest $4 million actually for 10% of the company.",
                                      leadingSpace: "", structure: true, style: .casual)
        check(!hedged.contains("actually") && !hedged.contains("$3") && hedged.contains("she would invest $4 million for 10% of the company")
              && !SelfCorrection.hasMarker(in: hedged),
              "pipeline: a hedged restatement keeps only the corrected value", hedged.debugDescription)

        // The guard that makes corruption impossible by construction.
        check(SelfCorrection.isDeletionOnly(original: "meet at 2, no wait, 3", result: "meet at 3"),
              "guard: deleting words is accepted")
        check(!SelfCorrection.isDeletionOnly(original: "meet at 2", result: "meet at 3"),
              "guard: a changed word is refused")
        check(!SelfCorrection.isDeletionOnly(original: "meet at 2", result: "at meet 2"),
              "guard: reordered words are refused")
        check(!SelfCorrection.isDeletionOnly(original: "meet at 2", result: "meet me at 2"),
              "guard: an inserted word is refused")
        check(SelfCorrection.hasMarker(in: "It was good, I mean really good."),
              "hasMarker: a marker the rules left standing is seen")
        check(SelfCorrection.hasMarker(in: "Let's ship today, start over, let's ship tomorrow."),
              "hasMarker: a spoken command is seen")
        check(!SelfCorrection.hasMarker(in: "Make the button green."),
              "hasMarker: plain text has none")
        check(SelfCorrection.hasMarker(in: "Close the tab, undo that, close the window."),
              "hasMarker: an undo command is seen for the model step even though the rules leave it")
        check(!SelfCorrection.hasMarker(in: "Never mind, it's fine."),
              "hasMarker: a command with nothing before it is not one")

        // Through the real pipeline: live steps stay append-only (the live
        // render never applies corrections), the final text is corrected, and
        // the release pass reports what it costs.
        let dictations: [(name: String, raw: String, want: String)] = [
            ("a correction at the end of a short dictation",
             "Let's change the meeting to Friday, wait no, Thursday.",
             "Let's change the meeting to Thursday."),
            ("a compound correction typed into Notes",
             "Hey, let's meet tomorrow at 3pm. Actually, let's make that Tuesday at 2pm.",
             "Hey, let's meet Tuesday at 2pm."),
            ("two compound corrections in one hold",
             "Fly out Monday at 9, no wait, Tuesday at 10, and back Friday, sorry, Saturday.",
             "Fly out Tuesday at 10, and back Saturday."),
            ("a stutter in an email",
             "Hi Sarah, the the deck is ready for review. Thanks, Samir.",
             "Hi Sarah,\n\nThe deck is ready for review.\n\nThanks, Samir.")
        ]
        for dictation in dictations {
            let words = dictation.raw.split(separator: " ").map(String.init)
            var screen = ""
            var liveAppendOnly = true
            for count in 1...words.count {
                let next = Dictation.render(words.prefix(count).joined(separator: " "), leadingSpace: "", structure: false)
                if FieldSync.edit(from: screen, to: next).deleting > 0 { liveAppendOnly = false }
                screen = next
            }
            check(liveAppendOnly, "\(dictation.name): every live step is an append")
            let final = Dictation.render(dictation.raw, leadingSpace: "", structure: true)
            check(final == dictation.want, "\(dictation.name): final text", final.debugDescription)
            let verbatim = Dictation.render(dictation.raw, leadingSpace: "", structure: true, corrections: false)
            let plan = Dictation.correctionTarget(screen: screen, corrected: final, verbatim: verbatim, via: .keystrokes("test"))
            let edit = FieldSync.edit(from: screen, to: final)
            check(plan.target == final, "\(dictation.name): the release rewrite fits the keystroke budget",
                  "-\(edit.deleting) +\(edit.inserting.count) = \(Dictation.eventCost(deleting: edit.deleting, inserting: edit.inserting)) events")
            report("     release [-\(edit.deleting) +\(edit.inserting.count)] = \(Dictation.eventCost(deleting: edit.deleting, inserting: edit.inserting)) events")
        }

        // Nothing typed live yet (a short hold): the corrected text is a pure
        // append, so it goes straight in and the false start is never shown.
        let short = Dictation.render("Meet at 2, no wait, 3.", leadingSpace: "", structure: true)
        check(Dictation.correctionTarget(screen: "", corrected: short, verbatim: "Meet at 2, no wait, 3.", via: .keystrokes("test")).target == short,
              "a short hold types only the corrected text")

        // A correction early in a long dictation over keystrokes: the rewrite
        // is from the correction to the end, which is past the budget. It is
        // skipped, the rest of the release pass still runs, and no word on
        // screen is lost.
        let long = "Let's move the review to Friday, wait no, Thursday, and then we can go over the launch plan, the pricing page, the onboarding emails, the support docs and everything else the team has been working on for the last month so that nothing is left for the week after"
        let liveScreen = Dictation.render(long, leadingSpace: "", structure: false)
        let longVerbatim = Dictation.render(long, leadingSpace: "", structure: true, corrections: false)
        let longFinal = Dictation.render(long, leadingSpace: "", structure: true)
        check(longFinal.hasPrefix("Let's move the review to Thursday, and then"), "long: the final text is corrected", longFinal.debugDescription)
        let keys = Dictation.correctionTarget(screen: liveScreen, corrected: longFinal, verbatim: longVerbatim, via: .keystrokes("test"))
        check(keys.target != longFinal, "long: the early correction is refused over keystrokes")
        check(keys.note?.contains("self-correction") == true, "long: the log says a self-correction was skipped", keys.note ?? "no note")
        let ax = Dictation.correctionTarget(screen: liveScreen, corrected: longFinal, verbatim: longVerbatim, via: .accessibility)
        check(ax.target == longFinal, "long: the same correction is applied via Accessibility")

        // The held-back words are appended aligned to the uncorrected text.
        // Aligned to the corrected text, deleting "Friday, wait no," shifts the
        // word index by three and the append would drop words.
        let partial = Dictation.render("Let's move the review to Friday, wait no, Thursday, and then we", leadingSpace: "", structure: false)
        let appended = FieldSync.appendOnlyTarget(current: partial, final: longVerbatim) ?? partial
        check(appended == longVerbatim, "long: the append loses no words when the correction is refused", appended.debugDescription)
    }

    /// The guard around the model step for corrections the rules leave in. Pure:
    /// every reply here is made up, the model is never called. What matters is
    /// that a wrong or wandering reply is rejected, and that an accepted one is
    /// only ever a deletion.
    private static func runCorrectionModelCases() {
        report("case: the correction model step only deletes, inside tight bounds")

        let o = "We should host it on our own servers. Actually, you know what, the cloud is cheaper for now."
        let o2 = "Thanks for the notes. " + o
        let o4 = "Let's take the bus. Actually, we walk."
        let o5 = "Hi Sam,\n\nWe should host it on our own servers. Actually, the cloud is cheaper."
        let o6 = "I was going to write the tests first, actually, let me fix the bug."
        let o7 = "Thanks for the notes. " + o6
        let o8 = "Send it to the team. Actually, send it to the team lead."

        let indices = SelfCorrection.markerIndices(in: o)
        check(indices == [8], "marker index of the sentence-opening Actually", "\(indices)")
        for (label, text) in [("o", o), ("o2", o2), ("o4", o4), ("o5", o5), ("o6", o6), ("o7", o7), ("o8", o8)] {
            check(SelfCorrection.hasMarker(in: text), "hasMarker sees the marker in \(label)")
        }

        typealias V = CorrectionModel.Verdict
        let cases: [(String, CorrectionModel.Mode, String, String, V)] = [
            ("text: correction applied", .text, o, "The cloud is cheaper for now.", .applied("The cloud is cheaper for now.")),
            ("text: model's punctuation ignored", .text, o, "the cloud is cheaper for now", .applied("The cloud is cheaper for now.")),
            ("text: unchanged reply", .text, o, o, .unchanged),
            ("text: Reply prefix and quotes stripped", .text, o, "Reply: \"The cloud is cheaper for now.\"", .applied("The cloud is cheaper for now.")),
            ("text: rewritten word", .text, o, "The cloud is less expensive for now.", .rejected(.notSubsequence)),
            ("text: junk preamble", .text, o, "Sure! Here is the corrected text: The cloud is cheaper for now.", .rejected(.notSubsequence)),
            ("text: empty reply", .text, o, "", .rejected(.empty)),
            ("text: unrelated sentence deleted", .text, o2, o, .rejected(.noMarkerInRun)),
            ("text: deletes past the sentence before", .text, o2, "The cloud is cheaper for now.", .rejected(.outsideWindow)),
            ("text: only the marker dropped", .text, o, "We should host it on our own servers. You know what, the cloud is cheaper for now.", .rejected(.nothingBeforeMarker)),
            ("text: only two markers dropped", .text, "The report is due Thursday, sorry, I mean the draft is due Thursday.",
             "The report is due Thursday, the draft is due Thursday.", .rejected(.nothingBeforeMarker)),
            ("text: eats the replacement", .text, o, "for now.", .rejected(.deletesAfterMarker)),
            ("text: the replacement word deleted", .text, o4, "Walk.", .rejected(.deletesAfterMarker)),
            ("text: across a paragraph", .text, o5, "The cloud is cheaper.", .rejected(.crossesParagraph)),
            ("text: inside a paragraph", .text, o5, "Hi Sam,\n\nThe cloud is cheaper.", .applied("Hi Sam,\n\nThe cloud is cheaper.")),
            ("text: mid-sentence false start", .text, o6, "Let me fix the bug.", .applied("Let me fix the bug.")),
            ("text: not the sentence before a mid-sentence marker", .text, o7, "Let me fix the bug.", .rejected(.outsideWindow)),
            ("text: negation after the marker kept", .text, "Ship it Friday. Actually, do not ship it.", "Ship it.", .rejected(.deletesAfterMarker)),
            ("text: n't after the marker kept", .text, "Fire everyone. Sorry, don't fire anyone today.", "Fire anyone today.", .rejected(.deletesAfterMarker)),
            ("text: curly n't kept", .text, "Fire everyone. Sorry, don\u{2019}t fire anyone today.", "Fire anyone today.", .rejected(.deletesAfterMarker)),
            ("text: never after the marker kept", .text, "Call him today. Actually, never call him, email him.", "Call him, email him.", .rejected(.deletesAfterMarker)),
            ("text: a no that is not the marker kept", .text, "Invite Sam. Wait, Sam said no, invite Alex.", "Invite Alex.", .rejected(.deletesAfterMarker)),
            ("text: marker no deleted", .text, "Let's take the bus. Wait, no, the train is faster.", "The train is faster.", .applied("The train is faster.")),
            ("text: actually no deleted", .text, "I'll rewrite the parser, actually no, I'll patch it.", "I'll patch it.", .applied("I'll patch it.")),
            ("text: never mind deleted", .text, "Use Rust for the CLI. Actually, never mind, keep it in Swift.", "Keep it in Swift.", .applied("Keep it in Swift.")),
            ("text: nothing left after the fillers", .text, "Take the bus. Actually, no, um, you know, walk.", "Walk.", .rejected(.noReplacementLeft)),
            ("text: keeps the retracted verb", .text, "Approve it. Sorry, I meant reject it today.", "Approve it today.", .rejected(.deletesAfterMarker)),
            ("text: keeps the retracted verb, repeated object", .text, "Call Ana tomorrow. Sorry, I meant email Ana tomorrow.", "Call Ana tomorrow.", .rejected(.deletesAfterMarker)),
            ("text: a no that starts the clause is kept", .text, "Rewrite the module. Actually no changes are needed here.", "Changes are needed here.", .rejected(.deletesAfterMarker)),
            ("text: half the marker left", .text, "Approve it. Sorry, I meant reject it today.", "Approve I meant reject it today.", .rejected(.keepsMarker)),
            ("text: keeps the old half", .text, "Use Postgres. Actually, use SQLite instead.", "Use Postgres.", .rejected(.nothingBeforeMarker)),
            ("text: unpunctuated I mean runs into what is meant", .text, "Move it to Monday. Sorry, I mean move it to Tuesday.", "Move it to Tuesday.", .rejected(.deletesAfterMarker)),
            ("text: one content word after the marker deleted", .text, o, "Cloud is cheaper for now.", .rejected(.deletesAfterMarker)),
            ("text: whole post-marker clause deleted", .text, "Let's meet at noon. Actually, I can't make noon, let's do three.", "Let's do three.", .rejected(.deletesAfterMarker)),
            ("text: hedge after the marker kept", .text, "We could hire a contractor. Actually, I think a full-time hire is better.", "A full-time hire is better.", .rejected(.deletesAfterMarker)),
            ("text: unpunctuated you know is content", .text, "Use the red one. Actually, you know the answer already.", "The answer already.", .rejected(.deletesAfterMarker)),
            ("text: wait no running into a clause", .text, "Ship the beta. Wait, no users have signed up yet.", "Users have signed up yet.", .rejected(.deletesAfterMarker)),
            ("text: fillers after the marker deleted", .text, "Book the hotel. Actually, um, let me see, book the Airbnb.", "Book the Airbnb.", .applied("Book the Airbnb.")),
            ("text: actually no, comma, deleted", .text, "Add a checkbox. Actually no, a toggle is clearer.", "A toggle is clearer.", .applied("A toggle is clearer.")),
            ("text: no wait deleted", .text, "Meet at the cafe. No wait, the library is quieter.", "The library is quieter.", .applied("The library is quieter.")),
            ("text: negation before the marker may go", .text, "Don't ship it. Actually, ship it today.", "Ship it today.", .applied("Ship it today.")),
            ("text: delete that runs into its object", .text, "Keep the config. Actually, delete that file too.", "File too.", .rejected(.deletesAfterMarker)),
            ("text: never mind runs into its object", .text, "Ask Sam. Actually, never mind the tests, ship it.", "The tests, ship it.", .rejected(.deletesAfterMarker)),
            ("text: make that runs into its object", .text, "Use blue. Actually, make that change now.", "Change now.", .rejected(.deletesAfterMarker)),
            ("text: start over runs into its object", .text, "Fix the build. Actually, start over the migration from scratch.", "The migration from scratch.", .rejected(.deletesAfterMarker)),
            ("text: wait runs into its object", .text, "Should we merge? Actually, no. Wait for review.", "For review.", .rejected(.deletesAfterMarker)),
            ("text: I mean it is not an aside", .text, "Rewrite it. Actually, okay, I mean it, rewrite it.", "It, rewrite it.", .rejected(.deletesAfterMarker)),
            ("text: content between two markers kept", .text, "Let's ship Monday. Actually, let's ship Tuesday. Sorry, I know it's late.", "I know it's late.", .rejected(.deletesAfterMarker)),
            ("text: standing negation kept", .text, "Don't merge yet. Actually, the tests pass now.", "The tests pass now.", .rejected(.deletesNegation)),
            ("text: restated negated verb may go", .text, "Don't ship it. Actually, ship it.", "Ship it.", .applied("Ship it.")),
            ("text: punctuated I mean deleted", .text, "Move it to Monday. Sorry, I mean, move it to Tuesday.", "Move it to Tuesday.", .applied("Move it to Tuesday.")),
            ("text: make that, um, deleted", .text, "Use blue. Actually, make that, um, dark green.", "Dark green.", .applied("Dark green.")),
            ("text: wait no actually chain deleted", .text, "Use the checkbox. Wait, no, actually, use the toggle.", "Use the toggle.", .applied("Use the toggle.")),
            ("text: never restated may go", .text, "Never deploy on Fridays. Actually, deploy after the freeze.", "Deploy after the freeze.", .applied("Deploy after the freeze.")),
            ("text: negated verb not restated exactly", .text, "Don't ship it. Actually, shipping it is fine.", "Shipping it is fine.", .rejected(.deletesNegation)),
            ("text: negation with nothing after it", .text, "We should not. Actually, we should ship it.", "We should ship it.", .rejected(.deletesNegation)),
            ("text: a later correction does not excuse the middle", .text, "Book Friday. Actually, book Saturday. No wait, book Sunday.", "Book Sunday.", .rejected(.deletesAfterMarker)),
            ("text: you know what plus its object", .text, "Pick the blue one. Actually, you know what you want, pick it.", "What you want, pick it.", .rejected(.deletesAfterMarker)),
            ("span: correction applied", .span, o, "We should host it on our own servers. Actually, you know what,", .applied("The cloud is cheaper for now.")),
            ("span: NONE", .span, o, "NONE", .unchanged),
            ("span: none, lowercase", .span, o, "none.", .unchanged),
            ("span: not in the text", .span, o, "We should host it in the cloud.", .rejected(.spanNotFound)),
            ("span: twice in the text", .span, o8, "send it to the team", .rejected(.spanAmbiguous)),
            ("span: unrelated sentence", .span, o2, "Thanks for the notes.", .rejected(.noMarkerInRun)),
            ("span: quoted with prefix", .span, o, "Reply: \"We should host it on our own servers. Actually, you know what,\"", .applied("The cloud is cheaper for now.")),
            // The speech engine punctuates "you know what" as its own sentence; the next sentence is the replacement.
            ("text: you know what? then the replacement", .text, "Let's put it on the blog. Actually, you know what? The newsletter is better.", "The newsletter is better.", .applied("The newsletter is better.")),
            ("text: you know what! then the replacement", .text, "Let's put it on the blog. Actually, you know what! The newsletter is better.", "The newsletter is better.", .applied("The newsletter is better.")),
            ("text: you know what. then the replacement", .text, "Let's put it on the blog. Actually, you know what. The newsletter is better.", "The newsletter is better.", .applied("The newsletter is better.")),
            ("text: marker sentence then the next stays rejected (question)", .text, "Should we merge? Actually, no. Let's wait for review.", "Let's wait for review.", .rejected(.noReplacementLeft)),
            ("text: marker sentence then the next stays rejected (greeting)", .text, "Hi everyone. Sorry. I was late.", "I was late.", .rejected(.noReplacementLeft)),
            ("text: bare actually then the next stays rejected", .text, "We shipped the fix yesterday. Actually. It went out a day early.", "It went out a day early.", .rejected(.noReplacementLeft)),
            ("text: you know what? then one word stays rejected", .text, "Take the bus. Actually, you know what? Walk.", "Walk.", .rejected(.noReplacementLeft)),
            ("text: you know what? then a filler in the next sentence stays rejected", .text, "Let's put it on the blog. Actually, you know what? Okay, the newsletter is better.", "The newsletter is better.", .rejected(.noReplacementLeft)),
            ("text: you know what? negation deleted stays rejected", .text, "Don't merge yet. Actually, you know what? The tests pass now.", "The tests pass now.", .rejected(.deletesNegation)),
            ("text: you know what? negation restated", .text, "Don't ship it. Actually, you know what? Ship it today.", "Ship it today.", .applied("Ship it today.")),
            ("text: you know what? later sentence deleted stays rejected", .text, "Send it to Sam. Actually, you know what? I am tired. Go home.", "Go home.", .rejected(.deletesAfterMarker)),
            ("text: sorry then the next sentence, no crash", .text, "I can't join the call, sorry. I'll catch up from the notes.", "I'll catch up from the notes.", .rejected(.noReplacementLeft))
        ]
        for (label, mode, original, reply, expected) in cases {
            let got = CorrectionModel.evaluate(original: original, reply: reply, mode: mode)
            check(got == expected, label, "\(got)")
            if case .applied(let result) = got {
                check(SelfCorrection.isDeletionOnly(original: original, result: result), label + ": deletion only")
            }
        }

        check(CorrectionModel.Outcome.timedOut.logPhrase == "missed its budget", "log phrase: missed its budget")
        check(CorrectionModel.Outcome.verdict(.rejected(.outsideWindow)).logPhrase == "rejected by guard (outsideWindow)", "log phrase: rejected by guard")
        check(CorrectionModel.Outcome.verdict(.rejected(.deletesNegation)).logPhrase == "rejected by guard (deletesNegation)", "correction model: negation reject is logged")
        check(SelfCorrection.hasMarker(in: "Take the bus. Actually, no, um, you know, walk."), "precondition: marker in nothing left after the fillers")
        check(SelfCorrection.hasMarker(in: "Approve it. Sorry, I meant reject it today."), "precondition: marker in keeps the retracted verb")
        check(SelfCorrection.hasMarker(in: "Call Ana tomorrow. Sorry, I meant email Ana tomorrow."), "precondition: marker in keeps the retracted verb, repeated object")
        check(SelfCorrection.hasMarker(in: "Rewrite the module. Actually no changes are needed here."), "precondition: marker in a no that starts the clause is kept")
        check(SelfCorrection.hasMarker(in: "Approve it. Sorry, I meant reject it today."), "precondition: marker in half the marker left")
        check(SelfCorrection.hasMarker(in: "Use Postgres. Actually, use SQLite instead."), "precondition: marker in keeps the old half")
        check(SelfCorrection.hasMarker(in: "Move it to Monday. Sorry, I mean move it to Tuesday."), "precondition: marker in new version kept")
        check(SelfCorrection.hasMarker(in: "Let's meet at noon. Actually, I can't make noon, let's do three."), "precondition: marker in whole post-marker clause deleted")
        check(SelfCorrection.hasMarker(in: "We could hire a contractor. Actually, I think a full-time hire is better."), "precondition: marker in hedge after the marker kept")
        check(SelfCorrection.hasMarker(in: "Use the red one. Actually, you know the answer already."), "precondition: marker in unpunctuated you know is content")
        check(SelfCorrection.hasMarker(in: "Ship the beta. Wait, no users have signed up yet."), "precondition: marker in wait no running into a clause")
        check(SelfCorrection.hasMarker(in: "Book the hotel. Actually, um, let me see, book the Airbnb."), "precondition: marker in fillers after the marker deleted")
        check(SelfCorrection.hasMarker(in: "Add a checkbox. Actually no, a toggle is clearer."), "precondition: marker in actually no, comma, deleted")
        check(SelfCorrection.hasMarker(in: "Meet at the cafe. No wait, the library is quieter."), "precondition: marker in no wait deleted")
        check(SelfCorrection.hasMarker(in: "Don't ship it. Actually, ship it today."), "precondition: marker in negation before the marker may go")
        check(SelfCorrection.hasMarker(in: "Keep the config. Actually, delete that file too."), "precondition: marker in delete that runs into its object")
        check(SelfCorrection.hasMarker(in: "Ask Sam. Actually, never mind the tests, ship it."), "precondition: marker in never mind runs into its object")
        check(SelfCorrection.hasMarker(in: "Use blue. Actually, make that change now."), "precondition: marker in make that runs into its object")
        check(SelfCorrection.hasMarker(in: "Fix the build. Actually, start over the migration from scratch."), "precondition: marker in start over runs into its object")
        check(SelfCorrection.hasMarker(in: "Should we merge? Actually, no. Wait for review."), "precondition: marker in wait runs into its object")
        check(SelfCorrection.hasMarker(in: "Rewrite it. Actually, okay, I mean it, rewrite it."), "precondition: marker in I mean it is not an aside")
        check(SelfCorrection.hasMarker(in: "Let's ship Monday. Actually, let's ship Tuesday. Sorry, I know it's late."), "precondition: marker in content between two markers kept")
        check(SelfCorrection.hasMarker(in: "Don't merge yet. Actually, the tests pass now."), "precondition: marker in standing negation kept")
        check(SelfCorrection.hasMarker(in: "Don't ship it. Actually, ship it."), "precondition: marker in restated negated verb may go")
        check(SelfCorrection.hasMarker(in: "Move it to Monday. Sorry, I mean, move it to Tuesday."), "precondition: marker in punctuated I mean deleted")
        check(SelfCorrection.hasMarker(in: "Use blue. Actually, make that, um, dark green."), "precondition: marker in make that, um, deleted")
        check(SelfCorrection.hasMarker(in: "Use the checkbox. Wait, no, actually, use the toggle."), "precondition: marker in wait no actually chain deleted")
        check(SelfCorrection.hasMarker(in: "Never deploy on Fridays. Actually, deploy after the freeze."), "precondition: marker in never restated may go")
        check(SelfCorrection.hasMarker(in: "Don't ship it. Actually, shipping it is fine."), "precondition: marker in negated verb not restated exactly")
        check(SelfCorrection.hasMarker(in: "We should not. Actually, we should ship it."), "precondition: marker in negation with nothing after it")
        check(SelfCorrection.hasMarker(in: "Book Friday. Actually, book Saturday. No wait, book Sunday."), "precondition: marker in a later correction does not excuse the middle")
        check(SelfCorrection.hasMarker(in: "Pick the blue one. Actually, you know what you want, pick it."), "precondition: marker in you know what plus its object")
        for word in ["dont", "no", "neither", "nor", "nobody", "none", "nothing", "without", "hardly",
                     "don't", "don\u{2019}t", "cannot", "never", "not", "isn't", "wasnt"] {
            check(CorrectionModel.isNegation(SelfCorrection.Token(leading: "", word: word)), "negation: \(word)")
        }
        for word in ["know", "now", "note", "on", "nod", "one"] {
            check(!CorrectionModel.isNegation(SelfCorrection.Token(leading: "", word: word)), "not a negation: \(word)")
        }
        check(CorrectionModel.Outcome.verdict(.rejected(.deletesAfterMarker)).logPhrase == "rejected by guard (deletesAfterMarker)",
              "correction model: structural reject is logged")
    }

    /// The default mode: the caption shows the words while speaking, and the
    /// field is written once at release. Plus the rules that fit the text to
    /// where it lands, and the two that only ever take punctuation, casing and
    /// spellings from elsewhere.
    private static func runInsertOnceCases() {
        report("case: insert once at release, fitted to the field")

        // Nothing is on screen before release, so the corrected text - even
        // a correction at the very start of a long dictation, which the live
        // mode had to refuse over keystrokes - goes in as one pure insert.
        let long = "Let's move the review to Friday, wait no, Thursday, and then we can go over the launch plan, the pricing page, the onboarding emails, the support docs and everything else the team has been working on for the last month so that nothing is left for the week after"
        let final = Dictation.render(long, leadingSpace: "", structure: true)
        let insert = FieldSync.edit(from: "", to: final)
        check(insert.deleting == 0 && insert.inserting == final && final.hasPrefix("Let's move the review to Thursday,"),
              "insert-once: an early correction goes in with the rest, deleting nothing", final.debugDescription)

        // Caption: settled words solid, the rest dimmed; a revised word is
        // never shown as settled.
        let parts = Dictation.captionParts(committed: " Let's meet", rendered: " Let's meet at 3")
        check(parts.settled == "Let's meet" && parts.pending == " at 3", "caption: settled and pending split", "\(parts)")
        let revised = Dictation.captionParts(committed: " Let's meet to", rendered: " Let's meet two")
        check(revised.settled.isEmpty && revised.pending == "Let's meet two", "caption: a revised word is shown dimmed", "\(revised)")

        // Mid-sentence: lowercase the first word, unless it is I, an acronym
        // or a name.
        check(ScreenContext.continuesSentence(after: "Thanks for the notes and"), "context: no sentence end before the caret continues it")
        check(!ScreenContext.continuesSentence(after: "Thanks for the notes. "), "context: after a full stop starts fresh")
        check(!ScreenContext.continuesSentence(after: "Hi Sarah,\n"), "context: a new line starts fresh")
        check(!ScreenContext.continuesSentence(after: ""), "context: an empty field starts fresh")
        check(!ScreenContext.continuesSentence(after: nil), "context: an unreadable field starts fresh")
        let lowered: [(String, String)] = [
            (" Great work on the deck.", " great work on the deck."),
            (" I think so.", " I think so."),
            (" NASA called.", " NASA called."),
            (" Samantha said yes.", " Samantha said yes."),
            (" I'm in.", " I'm in.")
        ]
        for (raw, want) in lowered {
            let got = ScreenContext.lowercasingStart(raw, names: ["Samantha"])
            check(got == want, "context: lowercasing \(raw.debugDescription)", got.debugDescription)
        }

        // Chat apps: a one-sentence message drops its final period.
        let chats: [(String, String)] = [
            ("Sounds good, see you at 5.", "Sounds good, see you at 5"),
            ("See you at 3 p.m.", "See you at 3 p.m."),
            ("Are you coming?", "Are you coming?"),
            ("Thanks. See you soon.", "Thanks. See you soon."),
            ("Wait...", "Wait..."),
            ("Hi,\n\nSee you.", "Hi,\n\nSee you.")
        ]
        for (raw, want) in chats {
            let got = ScreenContext.chatStyled(raw)
            check(got == want, "chat: \(raw.debugDescription)", got.debugDescription)
        }
        check(ScreenContext.isChat(bundleID: "com.tinyspeck.slackmacgap") && !ScreenContext.isChat(bundleID: "com.apple.Notes"),
              "chat: Slack is a chat, Notes is not")

        // Prompt: names and learned words appended as a plain sentence.
        check(ScreenContext.prompt(names: [], learned: []) == Transcriber.vocabularyPrompt, "prompt: unchanged with no context")
        let prompt = ScreenContext.prompt(names: ["Siobhan", "Acme"], learned: ["Kubernetes", "siobhan"])
        check(prompt == Transcriber.vocabularyPrompt + " Names and words here: Siobhan, Acme, Kubernetes.",
              "prompt: names then learned words, without duplicates", prompt)
        let names = ScreenContext.names(in: ["Samantha Lee", "Inbox", "Re: launch plan with Priya Patel and the team"])
        check(names.contains("Samantha") && names.contains("Lee") && !names.contains("Inbox"),
              "names: a recipient chip counts, interface labels do not", "\(names)")

        // Lists whisper wrote without commas, and the sign-off comma: the
        // dictation from the screenshot.
        let screenshot = Dictation.render("Hey Samantha, thank you for getting back with me in the email. I guess three things that I need you to do is first pick up the water, second upload your resume to our app, and then third tell other people about our app. And let's also have a meeting tomorrow at 8 p.m. and have your resume ready by that time. Best Samir.", leadingSpace: "", structure: true)
        check(screenshot == "Hey Samantha,\n\nThank you for getting back with me in the email. I guess three things that I need you to do is:\n1. Pick up the water\n2. Upload your resume to our app\n3. Tell other people about our app. And let's also have a meeting tomorrow at 8 p.m. and have your resume ready by that time.\n\nBest, Samir.",
              "list: bare ordinals become a list, and the sign-off gets its comma", screenshot.debugDescription)
        let prose: [String] = [
            "At first I hated it, but the second time was great.",
            "Wait a second, the first thing is the budget.",
            "I came first and my sister came second.",
            "The first draft was fine and the second one was better.",
            "Thanks Sam."
        ]
        for text in prose {
            let got = Dictation.render(text, leadingSpace: "", structure: true)
            check(got == text, "list: prose stays prose: \(text.debugDescription)", got.debugDescription)
        }
        let bare = Dictation.render("I need three things. First pick up the water, second upload your resume, third tell people about our app.", leadingSpace: "", structure: true)
        check(bare == "I need three things.\n1. Pick up the water\n2. Upload your resume\n3. Tell people about our app.",
              "list: a comma-less chain after its own sentence", bare.debugDescription)
        check(StructurePolish.punctuateSignOff("Body.\n\nThanks Sarah") == "Body.\n\nThanks, Sarah", "sign-off: comma added")
        check(StructurePolish.punctuateSignOff("Body.\n\nBest, Samir.") == "Body.\n\nBest, Samir.", "sign-off: an existing comma stays")
        check(StructurePolish.punctuateSignOff("We should thank Sarah") == "We should thank Sarah", "sign-off: not a sign-off paragraph")

        // AI punctuation: only punctuation, casing and line breaks come from
        // the model. This is its real answer from a probe on this Mac, with
        // "is" changed to "are".
        let original = "I guess three things that I need you to do is first pick up the water, second upload your resume. Best Samir."
        let suggestion = "I guess three things that I need you to do are: first, pick up the water; second, upload your resume. Best, Samir."
        let merged = Polish.merge(original: original, suggestion: suggestion, names: ["Samir"])
        check(merged == "I guess three things that I need you to do is first, pick up the water; second, upload your resume. Best, Samir.",
              "polish: a changed word is ignored, punctuation is taken", merged.debugDescription)
        check(SelfCorrection.isDeletionOnly(original: original, result: merged) && SelfCorrection.isDeletionOnly(original: merged, result: original),
              "polish: the merge has exactly the original's words")
        let invented = Polish.merge(original: "meet at 3 tomorrow", suggestion: "Let's meet at 3 PM tomorrow!")
        check(invented == "meet at 3 tomorrow!", "polish: invented words are dropped", invented.debugDescription)
        let lowered2 = Polish.merge(original: "Thanks Samir and I will call", suggestion: "thanks samir, and i will call.", names: ["Samir"])
        check(lowered2 == "thanks Samir, and I will call.", "polish: names and I keep their capitals", lowered2.debugDescription)
        let broken = Polish.merge(original: "Hi Sarah, the deck is ready.", suggestion: "Hi Sarah,\n\nThe deck is ready.")
        check(broken == "Hi Sarah,\n\nThe deck is ready.", "polish: a line break between kept words is taken", broken.debugDescription)
        let empty = Polish.merge(original: "keep this", suggestion: "")
        check(empty == "keep this", "polish: an empty answer changes nothing")

        // Vocabulary: a fixed spelling between unchanged neighbours is
        // learned; a rewrite is not.
        let known: (String) -> Bool = { $0 != "Shivon" } // what NSSpellChecker answered on this Mac
        let learned = Vocabulary.fixes(inserted: "Thanks Shivon for the notes.", fieldText: "Thanks Siobhan for the notes.", isKnown: known)
        check(learned == ["Siobhan"], "vocabulary: a corrected name is learned", "\(learned)")
        let rewrite = Vocabulary.fixes(inserted: "Let's meet on Friday at noon.", fieldText: "Let's meet on Thursday at noon.", isKnown: known)
        check(rewrite.isEmpty, "vocabulary: a different word is not a spelling fix", "\(rewrite)")
        let untouched = Vocabulary.fixes(inserted: "Thanks Shivon for the notes.", fieldText: "Thanks Shivon for the notes.", isKnown: known)
        check(untouched.isEmpty, "vocabulary: nothing changed, nothing learned")
        check(Vocabulary.isKnownWord("Thursday") && !Vocabulary.isKnownWord("Shivon"), "vocabulary: the real spell checker agrees")
        check(Vocabulary.distance("kitten", "sitting") == 3 && Vocabulary.distance("", "abc") == 3, "vocabulary: edit distance")
    }

    /// The release pass deletes text the user can already see, then retypes it,
    /// and no write path can prove the retype arrived. When it does not, the
    /// field is left with the start of the dictation, a hole, and the tail -
    /// reported twice, from real use, with the survivor beginning mid-word.
    ///
    /// So the pass is split: the words the live path held back are appended (no
    /// deletion, nothing at risk), and only then is the correction attempted, and
    /// only while it is small enough to deliver. These pin both halves.
    private static func runReleaseSplitCases() {
        report("case: the release pass never risks words that are already on screen")

        let appends: [(String, String, String?)] = [
            ("adds the words held back while speaking",
             "I need two tickets", "I need two tickets for the show tonight."),
            ("keeps a word the live path got wrong rather than deleting it",
             "I need to tickets", "I need to tickets for the show tonight."),
            ("carries a paragraph break into the append",
             "Dear Sarah,", "Dear Sarah,\n\nCan you take a look"),
            ("nothing to add when the transcript has no new words",
             "the whole thing was already typed", nil),
            ("nothing to add when the final transcript is shorter",
             "more words on screen than in the transcript", nil)
        ]
        let finals = [
            "I need two tickets for the show tonight.",
            "I need two tickets for the show tonight.",
            "Dear Sarah,\n\nCan you take a look",
            "the whole thing was already typed",
            "fewer words"
        ]
        for (index, (name, current, want)) in appends.enumerated() {
            let got = FieldSync.appendOnlyTarget(current: current, final: finals[index])
            check(got == want, name, "got \(String(describing: got)), wanted \(String(describing: want))")
            if let got {
                let edit = FieldSync.edit(from: current, to: got)
                check(edit.deleting == 0, "  \u{21b3} the append deletes nothing", "\(edit.deleting) deleted")
            }
        }

        report("case: a correction is only attempted when it can be delivered")

        // The two rewrites that destroyed real dictations, from the app's log.
        check(!Dictation.correctionIsAffordable(deleting: 422, inserting: String(repeating: "x", count: 471),
                                                via: .keystrokes("no AX")),
              "-422 +471 by keystrokes is refused")
        check(!Dictation.correctionIsAffordable(deleting: 263, inserting: String(repeating: "x", count: 287),
                                                via: .keystrokes("no AX")),
              "-263 +287 by keystrokes is refused")
        // The everyday release pass, which has always worked and must keep working.
        check(Dictation.correctionIsAffordable(deleting: 31, inserting: String(repeating: "x", count: 37),
                                               via: .keystrokes("no AX")),
              "-31 +37 by keystrokes is allowed")
        // Accessibility is one atomic verified call - length is not the risk.
        check(Dictation.correctionIsAffordable(deleting: 422, inserting: String(repeating: "x", count: 471),
                                               via: .accessibility),
              "-422 +471 via accessibility is allowed, because it is verified")
    }

    /// Settings: Formal / Casual / all lowercase. Only case and the closing
    /// full stop may change - never a word.
    private static func runWritingStyleCases() {
        let text = "Hi Sarah. I'm sure I'll send it, and I think it's fine."
        check(WritingStyle.formal.apply(text) == text, "formal leaves the text alone")
        check(WritingStyle.lowercase.apply(text) == "hi sarah. i'm sure i'll send it, and i think it's fine.",
              "lowercase lowercases every letter", WritingStyle.lowercase.apply(text).debugDescription)
        check(WritingStyle.casual.apply(text) == "hi sarah. I'm sure I'll send it, and I think it's fine",
              "casual lowercases, keeps I, drops the closing full stop", WritingStyle.casual.apply(text).debugDescription)
        check(WritingStyle.casual.apply("Wait for it...") == "wait for it...", "casual keeps an ellipsis")
        check(WritingStyle.casual.apply("Is it in the inbox? Yes. ") == "is it in the inbox? yes ",
              "casual keeps trailing whitespace", WritingStyle.casual.apply("Is it in the inbox? Yes. ").debugDescription)
        check(WritingStyle.casual.apply("ice is nice") == "ice is nice", "casual does not touch i inside words")
        let german = "Hallo Markus, kannst du mir bis Freitag die Unterlagen schicken? Wir treffen uns im Büro."
        check(WritingStyle.casual.apply(german, english: false) == String(german.dropLast()),
              "casual keeps German capitals, drops the closing full stop", WritingStyle.casual.apply(german, english: false).debugDescription)
        check(WritingStyle.lowercase.apply(german, english: false) == german.lowercased(), "all lowercase still lowercases German")
        let germanRendered = Dictation.render("Wir treffen uns im Büro.", leadingSpace: "", structure: true, style: .casual, english: false)
        check(germanRendered == "Wir treffen uns im Büro", "render keeps German capitals in casual", germanRendered.debugDescription)
        let rendered = Dictation.render("can you check the deck period thanks", leadingSpace: " ", structure: true, style: .lowercase)
        check(rendered == " can you check the deck. thanks", "render applies the style after casing", rendered.debugDescription)
        for style in WritingStyle.allCases {
            let raw = "Dear Sarah, can you send the file. Thanks, Samir."
            let styled = style.apply(raw)
            check(SelfCorrection.tokenize(styled).map(\.norm) == SelfCorrection.tokenize(raw).map(\.norm),
                  "\(style.rawValue) keeps every word")
        }
    }

    /// Settings: English / Deutsch / Automatic. whisper-server is told the
    /// language (it translates into English otherwise), German gets its own
    /// prompt, the live engine moves to the multilingual model, and rules
    /// written for English stay off German text.
    private static func runLanguageCases() {
        report("case: the dictation language")
        check(DictationLanguage(rawValue: "de") == .german && DictationLanguage.german.whisperCode == "de"
              && DictationLanguage.automatic.whisperCode == "auto" && DictationLanguage.english.whisperCode == "en",
              "language: whisper's codes")
        check(!DictationLanguage.english.needsMultilingualModel && DictationLanguage.german.needsMultilingualModel
              && DictationLanguage.automatic.needsMultilingualModel, "language: only English keeps small.en")
        check(DictationLanguage.german.openAICode == "de" && DictationLanguage.english.openAICode == nil
              && DictationLanguage.automatic.openAICode == nil, "language: OpenAI is told German, detects the rest")
        check(DictationLanguage.speaking([.english]) == .english && DictationLanguage.speaking([.german]) == .german,
              "language: one ticked language is that language")
        check(DictationLanguage.speaking([.english, .german]) == .automatic, "language: both ticked detects which one")
        check(DictationLanguage.speaking([]) == .english, "language: none ticked falls back to English")
        check(DictationLanguage.automatic.spoken == [.english, .german] && DictationLanguage.english.spoken == [.english],
              "language: Automatic shows every language ticked, English only English")

        // The request: the language is its own form field.
        let body = Transcriber.multipartBody(wav: Data(), boundary: "b", prompt: "p", language: "de")
        check(body.range(of: Data("name=\"language\"\r\n\r\nde\r\n".utf8)) != nil, "language: sent as its own form field")
        check(Transcriber.multipartBody(wav: Data(), boundary: "b", prompt: "p").range(of: Data("name=\"language\"".utf8)) == nil,
              "language: no field when none is given")

        // The prompt, in German for German.
        check(Transcriber.prompt(forFullName: "Samir Kharel", language: .german) == "Ich bin Samir und nutze talkflow, eine Diktier-App.",
              "language: the German prompt names the user")
        check(Transcriber.prompt(forFullName: "", language: .german) == "Ich nutze talkflow, eine Diktier-App.",
              "language: the German prompt without a name")
        check(Transcriber.promptSentence(for: .english) == Transcriber.vocabularyPrompt, "language: English keeps its prompt")
        let german = ScreenContext.prompt(names: ["Markus"], learned: [], language: .german)
        check(german == Transcriber.germanVocabularyPrompt + " Namen und Wörter hier: Markus.", "language: names in the German prompt", german)

        // Rules: "um" is German, "ähm" is not a word; English keeps its list.
        let raw = "Wir treffen uns ähm um drei Uhr im Büro."
        let rendered = Dictation.render(raw, leadingSpace: "", structure: true, english: false)
        check(rendered == "Wir treffen uns um drei Uhr im Büro.", "language: German keeps um, drops ähm", rendered.debugDescription)
        check(Dictation.render("I think um we should go.", leadingSpace: "", structure: true) == "I think we should go.",
              "language: English still drops um")
        let doubled = "Das ist die Frau, die die Tür aufgemacht hat."
        check(Dictation.render(doubled, leadingSpace: "", structure: true, english: false) == doubled,
              "language: no English self-corrections on German (die die)")
        check(DictationLanguage.english.usesEnglishRules(for: raw) && !DictationLanguage.german.usesEnglishRules(for: "I think so."),
              "language: a fixed language decides the rules")
        check(!DictationLanguage.automatic.usesEnglishRules(for: "Kannst du mir bitte bis Freitag die Unterlagen schicken?")
              && DictationLanguage.automatic.usesEnglishRules(for: "Can you send me the files by Friday?"),
              "language: Automatic decides from the text")

        // AI punctuation may not lowercase German nouns.
        let merged = Polish.merge(original: "Die Unterlagen sind fertig", suggestion: "die unterlagen sind fertig.", keepCapitals: true)
        check(merged == "Die Unterlagen sind fertig.", "language: punctuation keeps German capitals", merged.debugDescription)

        // The live engine's model.
        check(SpeechEngine.multilingualModelDownloadURL.lastPathComponent == SpeechEngine.multilingualModelFileName,
              "language: the multilingual download is the file it is saved as")
        check(SpeechEngine.multilingualModelPath.deletingLastPathComponent() == SpeechEngine.modelPath.deletingLastPathComponent(),
              "language: the multilingual model sits next to small.en")
        let bundled = "/Applications/talkflow.app/Contents/Helpers/whisper-server"
        let english = SpeechEngine.modelPath.path, multi = SpeechEngine.multilingualModelPath.path, legacy = SpeechEngine.legacyModelPath.path
        let ours = [legacy, english, multi]
        check(SpeechEngine.relanguaged(SpeechEngine.agentArguments(binary: bundled, model: english), ours: ours, wanted: multi)
              == SpeechEngine.agentArguments(binary: bundled, model: multi), "language: the engine moves to the multilingual model")
        check(SpeechEngine.relanguaged(SpeechEngine.agentArguments(binary: bundled, model: multi), ours: ours, wanted: english)
              == SpeechEngine.agentArguments(binary: bundled, model: english), "language: and back to small.en")
        check(SpeechEngine.relanguaged(SpeechEngine.agentArguments(binary: bundled, model: multi), ours: ours, wanted: multi) == nil,
              "language: an engine already on the right model is left alone")
        check(SpeechEngine.relanguaged([bundled, "-m", "/custom/model.bin"], ours: ours, wanted: multi) == nil,
              "language: a model someone chose is left alone")
    }

    /// Which whisper-server runs, and what happens to a LaunchAgent set up
    /// before the engine shipped inside the app. Pure: the file checks are
    /// passed in, and the only file touched is a plist in the temp folder.
    private static func runEngineCases() {
        report("case: the bundled speech engine")
        let bundled = "/Applications/talkflow.app/Contents/Helpers/whisper-server"
        let arm = "/opt/homebrew/bin/whisper-server", intel = "/usr/local/bin/whisper-server"
        func on(_ paths: String...) -> (String) -> Bool { { paths.contains($0) } }

        // Path resolution: bundled first, then Homebrew, Apple Silicon before Intel.
        check(SpeechEngine.resolveServerBinary(bundled: bundled, isExecutable: on(bundled, arm, intel)) == bundled,
              "engine: the bundled server wins over Homebrew's")
        check(SpeechEngine.resolveServerBinary(bundled: bundled, isExecutable: on(arm, intel)) == arm,
              "engine: a missing bundled server falls back to /opt/homebrew")
        check(SpeechEngine.resolveServerBinary(bundled: bundled, isExecutable: on(intel)) == intel,
              "engine: then to /usr/local")
        check(SpeechEngine.resolveServerBinary(bundled: nil, isExecutable: on(arm)) == arm,
              "engine: a bare dev build uses Homebrew's")
        check(SpeechEngine.resolveServerBinary(bundled: bundled, isExecutable: on()) == nil,
              "engine: nothing installed -> none")
        check(SpeechEngine.bundledServerSubpath == "Contents/Helpers/whisper-server",
              "engine: the app looks where release.sh puts it")

        check(SpeechEngine.isHomebrewPath(arm) && SpeechEngine.isHomebrewPath(intel)
              && SpeechEngine.isHomebrewPath("/opt/homebrew/Cellar/whisper-cpp/1.7.5/bin/whisper-server"),
              "engine: Homebrew paths are recognized, Cellar included")
        check(!SpeechEngine.isHomebrewPath(bundled) && !SpeechEngine.isHomebrewPath("/opt/homebrewx/whisper-server"),
              "engine: the bundled path is not Homebrew's")

        // The plist the app writes.
        let model = SpeechEngine.modelPath.path
        let arguments = SpeechEngine.agentArguments(binary: bundled)
        check(arguments == [bundled, "-m", model, "--host", "127.0.0.1", "--port", "8178", "-nt"],
              "agent: runs the bundled server on the model, localhost, port 8178", "\(arguments)")
        let fresh = SpeechEngine.agentPlist(binary: bundled)
        check(fresh["Label"] as? String == SpeechEngine.agentLabel && fresh["RunAtLoad"] as? Bool == false
              && fresh["KeepAlive"] as? Bool == false && (fresh["StandardOutPath"] as? String)?.hasSuffix("whisper-server.log") == true,
              "agent: label, started on demand, not kept alive, logged")

        // What happens to an existing plist.
        let all = on(bundled, arm, intel)
        func plist(_ program: String, extra: [String] = ["-m", "/custom/model.bin", "--port", "9000"]) -> [String: Any] {
            ["Label": SpeechEngine.agentLabel, "ProgramArguments": [program] + extra, "KeepAlive": true]
        }
        check(SpeechEngine.agentPlan(existing: nil, bundled: bundled, isExecutable: all) == .create,
              "migrate: no plist -> create")
        check(SpeechEngine.agentPlan(existing: plist(arm), bundled: bundled, isExecutable: all) == .repoint(from: arm),
              "migrate: Homebrew (Apple Silicon) -> rewrite to the bundled server")
        check(SpeechEngine.agentPlan(existing: plist(intel), bundled: bundled, isExecutable: all) == .repoint(from: intel),
              "migrate: Homebrew (Intel) -> rewrite")
        check(SpeechEngine.agentPlan(existing: plist(arm), bundled: bundled, isExecutable: on(bundled)) == .repoint(from: arm),
              "migrate: Homebrew's server already uninstalled -> rewrite")
        check(SpeechEngine.agentPlan(existing: plist(bundled), bundled: bundled, isExecutable: all) == .keep("it already runs the bundled engine"),
              "migrate: already bundled -> leave")
        let moved = "/Users/x/Downloads/talkflow.app/Contents/Helpers/whisper-server"
        check(SpeechEngine.agentPlan(existing: plist(moved), bundled: bundled, isExecutable: all) == .repoint(from: moved),
              "migrate: an app that moved (old path gone) -> rewrite")
        func kept(_ plan: SpeechEngine.AgentPlan) -> Bool {
            if case .keep = plan { return true }
            return false
        }
        let custom = "/Users/x/bin/whisper-server"
        check(kept(SpeechEngine.agentPlan(existing: plist(custom), bundled: bundled, isExecutable: on(bundled, custom))),
              "migrate: a custom server that still exists -> leave")
        check(kept(SpeechEngine.agentPlan(existing: plist(arm), bundled: nil, isExecutable: all)),
              "migrate: a copy without a bundled server leaves Homebrew's in place")
        check(kept(SpeechEngine.agentPlan(existing: plist(arm), bundled: bundled, isExecutable: on(arm))),
              "migrate: a bundled path with nothing there -> leave Homebrew's")
        let translocated = "/private/var/folders/ab/T/AppTranslocation/1234/d/talkflow.app/Contents/Helpers/whisper-server"
        check(kept(SpeechEngine.agentPlan(existing: plist(arm), bundled: translocated, isExecutable: on(translocated, arm))),
              "migrate: a translocated copy does not replace a working Homebrew server")
        check(SpeechEngine.agentPlan(existing: plist(arm), bundled: translocated, isExecutable: on(translocated)) == .repoint(from: arm),
              "migrate: ...but does replace one that is gone")
        check(SpeechEngine.agentPlan(existing: ["Label": "x", "Program": arm, "ProgramArguments": ["whisper-server"]],
                                     bundled: bundled, isExecutable: all) == .repoint(from: arm),
              "migrate: a Program key naming Homebrew's server -> rewrite")
        check(SpeechEngine.agentPlan(existing: ["Label": "x"], bundled: bundled, isExecutable: all) == .repoint(from: ""),
              "migrate: no program at all -> rewrite")

        // The rewrite changes the program only, and running it again changes nothing.
        let old = plist(arm)
        let new = SpeechEngine.repointed(old, to: bundled)
        check(new["ProgramArguments"] as? [String] == [bundled, "-m", "/custom/model.bin", "--port", "9000"],
              "migrate: only the program changes; the model and port stay", "\(new["ProgramArguments"] ?? "nil")")
        check(new["Label"] as? String == SpeechEngine.agentLabel && new["KeepAlive"] as? Bool == true,
              "migrate: the other keys stay")
        check(SpeechEngine.agentPlan(existing: new, bundled: bundled, isExecutable: all) == .keep("it already runs the bundled engine"),
              "migrate: a second run leaves it alone")
        let fromProgram = SpeechEngine.repointed(["Label": "x", "Program": arm, "ProgramArguments": ["whisper-server", "-nt"]], to: bundled)
        check(fromProgram["Program"] == nil && fromProgram["ProgramArguments"] as? [String] == [bundled, "-nt"],
              "migrate: a Program key is dropped for ProgramArguments")
        check(SpeechEngine.repointed(["Label": "x"], to: bundled)["ProgramArguments"] as? [String] == arguments,
              "migrate: no arguments -> the standard ones")

        // Moving from the full-precision model to the quantized one.
        let oldModel = SpeechEngine.legacyModelPath.path
        check(SpeechEngine.modelFileName == "ggml-small.en-q5_1.bin" && SpeechEngine.legacyModelFileName == "ggml-small.en.bin",
              "model: the live engine is small.en q5_1, replacing the f16 file")
        check(SpeechEngine.modelDownloadURL.lastPathComponent == SpeechEngine.modelFileName,
              "model: the download is the file it is saved as")
        check(SpeechEngine.legacyModelPath.deletingLastPathComponent() == SpeechEngine.modelPath.deletingLastPathComponent(),
              "model: the old file sits next to the new one")
        let onLegacy = SpeechEngine.agentArguments(binary: bundled, model: oldModel)
        check(SpeechEngine.remodeled(onLegacy, from: oldModel, to: model) == arguments,
              "model: an agent on the old model moves to the new one, nothing else changes",
              "\(SpeechEngine.remodeled(onLegacy, from: oldModel, to: model) ?? [])")
        check(SpeechEngine.remodeled(arguments, from: oldModel, to: model) == nil,
              "model: an agent already on the new model is left alone")
        check(SpeechEngine.remodeled([bundled, "-m", "/custom/model.bin", "-nt"], from: oldModel, to: model) == nil,
              "model: a model someone chose is left alone")
        check(SpeechEngine.remodeled([bundled, "--model", oldModel], from: oldModel, to: model) == [bundled, "--model", model],
              "model: --model is recognized too")
        check(SpeechEngine.remodeled([bundled, "-m"], from: oldModel, to: model) == nil,
              "model: a -m with nothing after it is left alone")

        // Through a real plist file, as the app reads and writes it.
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("talkflow-agent-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: file) }
        func roundTrip(_ dict: [String: Any]) -> [String: Any]? {
            guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0),
                  (try? data.write(to: file, options: .atomic)) != nil,
                  let back = try? Data(contentsOf: file) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: back, format: nil)) as? [String: Any]
        }
        let legacy = roundTrip(["Label": SpeechEngine.agentLabel, "ProgramArguments": SpeechEngine.agentArguments(binary: arm),
                                "RunAtLoad": true, "KeepAlive": true])
        check(legacy.map { SpeechEngine.agentPlan(existing: $0, bundled: bundled, isExecutable: all) } == .repoint(from: arm),
              "migrate: a plist file from a Homebrew setup reads back as rewrite")
        let migrated = legacy.flatMap { roundTrip(SpeechEngine.repointed($0, to: bundled)) }
        check(migrated?["ProgramArguments"] as? [String] == SpeechEngine.agentArguments(binary: bundled),
              "migrate: the rewritten file runs the bundled server with the same arguments")
        check(migrated.map { SpeechEngine.agentPlan(existing: $0, bundled: bundled, isExecutable: all) } == .keep("it already runs the bundled engine"),
              "migrate: the rewritten file is left alone next time")

        // Uninstall leaves Homebrew alone.
        let titles = Uninstaller.steps().map(\.title)
        check(!titles.contains { $0.lowercased().hasPrefix("uninstall") }, "uninstall: no Homebrew package is uninstalled", "\(titles)")
        check(titles.contains { $0.contains(SpeechEngine.agentPlistURL.path) } && titles.contains { $0.contains("speech models") },
              "uninstall: the agent and the models are still removed")
    }

    /// Setup keeps its step when the window comes back after a grant, moves
    /// on by itself when the pending grant lands, and resumes after a relaunch.
    private static func runOnboardingStepCases() {
        report("case: setup keeps its step and moves on when a grant lands")
        typealias G = PermissionGrants
        let none = G(microphone: false, accessibility: false, systemAudio: false)
        let mic = G(microphone: true, accessibility: false, systemAudio: false)
        let micAX = G(microphone: true, accessibility: true, systemAudio: false)
        let all = G(microphone: true, accessibility: true, systemAudio: true)

        // The pure rule.
        for step in OnboardingStep.allCases {
            for grants in [none, mic, micAX, all] {
                check(OnboardingFlow.stepAfterRefresh(current: step, before: grants, now: grants) == step,
                      "flow: nothing changed keeps \(step) (grants \(grants.microphone)/\(grants.accessibility)/\(grants.systemAudio))")
            }
        }
        check(OnboardingFlow.stepAfterRefresh(current: .microphone, before: none, now: mic) == .accessibility,
              "flow: the microphone grant moves on to Accessibility")
        check(OnboardingFlow.stepAfterRefresh(current: .accessibility, before: mic, now: micAX) == .engine,
              "flow: the Accessibility grant moves on to the engine")
        check(OnboardingFlow.stepAfterRefresh(current: .microphone, before: mic, now: micAX) == .microphone,
              "flow: a grant for another step does not move this one")
        check(OnboardingFlow.stepAfterRefresh(current: .welcome, before: none, now: all) == .welcome,
              "flow: the welcome page never moves by itself")
        check(OnboardingFlow.stepAfterRefresh(current: .accessibility, before: micAX, now: mic) == .accessibility,
              "flow: a lost grant does not move the step")

        check(OnboardingFlow.initialStep(completed: false, saved: nil, grants: none, engineInstalled: false) == .welcome,
              "flow: a first run opens on the welcome page, where the languages are")
        check(OnboardingFlow.initialStep(completed: false, saved: .welcome, grants: mic, engineInstalled: false) == .welcome,
              "flow: a first run saved on the welcome page opens there again")
        check(OnboardingFlow.initialStep(completed: false, saved: .accessibility, grants: mic, engineInstalled: false) == .accessibility,
              "flow: an interrupted first run resumes on its step")
        check(OnboardingFlow.initialStep(completed: false, saved: OnboardingStep.restored(3), grants: all, engineInstalled: false) == .engine,
              "flow: an interrupted first run moves past a grant that landed during the relaunch")
        check(OnboardingFlow.initialStep(completed: false, saved: OnboardingStep.restored(3), grants: mic, engineInstalled: false) == .accessibility,
              "flow: an interrupted first run goes back to a grant that was lost")
        check(OnboardingFlow.initialStep(completed: true, saved: nil, grants: mic, engineInstalled: true) == .accessibility,
              "flow: a finished setup reopens on what is missing")

        // The model, with fake permissions, as the window drives it.
        let fake = FakeSystem()
        let defaults = EphemeralDefaults()
        let environment = fake.environment(defaults: defaults)
        let model = OnboardingModel(startHotkey: { true }, environment: environment)
        var raised = 0
        model.bringToFront = { raised += 1 }
        model.begin()
        check(model.step == .welcome, "model: a first run opens on the welcome page", "\(model.step)")
        check(model.firstRun, "model: a first run says so")
        check(model.previousStep == nil, "model: nothing before the welcome page")
        model.goNext()
        check(model.step == .microphone, "model: Get started goes to the microphone", "\(model.step)")
        check(model.previousStep == .welcome, "model: Back from the microphone goes to the welcome page")
        fake.mic = .granted
        model.refresh(announce: true)
        check(model.step == .accessibility, "model: the microphone grant moves on by itself", "\(model.step)")
        check(raised == 1, "model: a grant brings the window forward", "\(raised)")
        model.refresh(announce: true)
        model.begin() // what showing the window again does (menu bar, or a grant raising it)
        check(model.step == .accessibility, "model: showing the window again keeps the step", "\(model.step)")
        fake.ax = true
        model.refresh(announce: true)
        model.begin()
        check(model.step == .engine, "model: back from System Settings, the Accessibility step is done, not the first page", "\(model.step)")
        model.stop()

        // macOS relaunches the app after the grant; an older build had saved the
        // dropped Input Monitoring step (3) as its progress.
        fake.im = true
        defaults.set(3, forKey: Onboarding.progressKey)
        check(Onboarding.wasInterrupted(defaults: defaults), "model: an unfinished first run opens again on launch")
        let relaunched = OnboardingModel(startHotkey: { true }, environment: environment)
        relaunched.begin()
        check(relaunched.step == .engine, "model: after a relaunch setup resumes past the granted step", "\(relaunched.step)")
        relaunched.stop()
        // What finish() records (not called here: it changes the login item).
        defaults.set(true, forKey: Onboarding.completedKey)
        check(!Onboarding.wasInterrupted(defaults: defaults), "model: a finished setup does not reopen on launch")
    }

    /// A grant made to an older (ad-hoc signed) build: told apart from a
    /// missing one, explained, and fixed with a tccutil reset of talkflow's
    /// own entry only.
    private static func runPermissionGrantCases() {
        report("case: a grant made to an older build is found and can be reset")
        let a = "cdhash H\"aaaa\"", b = "cdhash H\"bbbb\""
        check(GrantStatus.classify(trusted: true, grantedTo: a, current: b, userSaysOn: true, backFromSettings: true) == .granted,
              "stale: a trusted permission is granted, whatever else is known")
        check(GrantStatus.classify(trusted: false, grantedTo: nil, current: b, userSaysOn: false, backFromSettings: false) == .missing,
              "stale: never granted is missing")
        check(GrantStatus.classify(trusted: false, grantedTo: b, current: b, userSaysOn: false, backFromSettings: false) == .missing,
              "stale: switched off for this same build is missing, not stale")
        check(GrantStatus.classify(trusted: false, grantedTo: a, current: b, userSaysOn: false, backFromSettings: false) == .stale(.appChanged),
              "stale: granted to a build with another signature is stale")
        check(GrantStatus.classify(trusted: false, grantedTo: a, current: nil, userSaysOn: false, backFromSettings: false) == .missing,
              "stale: an unreadable signature is not guessed at")
        check(GrantStatus.classify(trusted: false, grantedTo: nil, current: b, userSaysOn: true, backFromSettings: false) == .stale(.userSaysOn),
              "stale: the user saying it is on is believed")
        check(GrantStatus.classify(trusted: false, grantedTo: nil, current: b, userSaysOn: false, backFromSettings: true) == .stale(.backFromSettings),
              "stale: back from System Settings and still not applying")

        // tccutil: only ever this app's own entry.
        check(Permissions.tccResetArguments(.accessibility, bundleID: "com.samir.talkflow") == ["reset", "Accessibility", "com.samir.talkflow"],
              "tccutil: Accessibility for talkflow")
        check(Permissions.tccResetArguments(.inputMonitoring, bundleID: "com.samir.talkflow") == ["reset", "ListenEvent", "com.samir.talkflow"],
              "tccutil: Input Monitoring is ListenEvent")
        check(Permissions.tccResetArguments(.microphone, bundleID: "com.samir.talkflow") == ["reset", "Microphone", "com.samir.talkflow"],
              "tccutil: Microphone")
        check(Permissions.tccResetArguments(.accessibility, bundleID: "com.samir.talkflow.test") == ["reset", "Accessibility", "com.samir.talkflow.test"],
              "tccutil: a test copy resets its own identifier")
        for bad in [nil, "", "talkflowd", " com.samir.talkflow", "com.samir.talkflow;rm", "com.samir talkflow", ".com.samir", "com.samir.", "All", "com.sam\u{0131}r.talkflow"] as [String?] {
            check(Permissions.tccResetArguments(.accessibility, bundleID: bad) == nil,
                  "tccutil: no reset without a plain bundle id (\(String(describing: bad))), which would reset every app")
        }
        check(Permissions.Service.allCases.allSatisfy { $0.rawValue != "All" }, "tccutil: no service resets everything")
        for service in Permissions.Service.allCases {
            let args = Permissions.tccResetArguments(service, bundleID: "com.samir.talkflow") ?? []
            check(args.count == 3 && args.last == "com.samir.talkflow", "tccutil: \(service.rawValue) always names the bundle id")
        }

        check(!Onboarding.opensOnLaunch(allGranted: true, engineInstalled: true, interrupted: false, forced: false),
              "launch: an update whose grants still apply does not open setup")
        check(Onboarding.opensOnLaunch(allGranted: false, engineInstalled: true, interrupted: false, forced: false),
              "launch: a grant that no longer applies opens setup")

        let help = Onboarding.staleHelp(.accessibility, .appChanged)
        check(help.fix.contains("- button") && help.fix.contains("+"), "help: the hand fix says remove with - and add with +")
        check(!Onboarding.staleHelp(.microphone, .appChanged).fix.contains("- button"), "help: the microphone list has no - button, so it says off and on")
        let allHelp = Permissions.Service.allCases.flatMap { service in
            [StaleReason.appChanged, .userSaysOn, .backFromSettings].map { Onboarding.staleHelp(service, $0) }
        }
        check(allHelp.allSatisfy { ($0.why + $0.fix).allSatisfy(\.isASCII) }, "help: plain ASCII")

        // An update: the old build had everything; the new one is signed differently.
        let fake = FakeSystem()
        let defaults = EphemeralDefaults()
        fake.mic = .granted; fake.ax = true; fake.im = true
        fake.requirement = a
        let before = OnboardingModel(startHotkey: { true }, environment: fake.environment(defaults: defaults))
        before.begin()
        before.stop()
        check(defaults.object(forKey: Onboarding.completedKey) == nil, "update: setup was closed without pressing finish")

        fake.requirement = b
        fake.ax = false; fake.im = false
        let after = OnboardingModel(startHotkey: { false }, environment: fake.environment(defaults: defaults))
        after.begin()
        check(after.step == .accessibility, "update: setup opens on the step that needs attention, not the first page", "\(after.step)")
        check(after.status(.accessibility) == .stale(.appChanged), "update: Accessibility is explained as stale", "\(after.status(.accessibility))")
        check(after.status(.inputMonitoring) == .stale(.appChanged), "update: Input Monitoring is explained as stale")
        check(after.status(.microphone) == .granted, "update: a grant that still applies is fine")

        after.resetAndAskAgain(.accessibility)
        check(fake.resets == [.accessibility], "reset: only Accessibility is reset", "\(fake.resets)")
        check(after.status(.accessibility) == .missing, "reset: afterwards it is simply missing", "\(after.status(.accessibility))")
        check(fake.requests.last == .accessibility, "reset: macOS is asked again")
        check(after.status(.inputMonitoring) == .stale(.appChanged), "reset: the other permission is left alone")
        fake.ax = true
        after.refresh(announce: true)
        check(after.step == .engine, "reset: the new grant moves setup on", "\(after.step)")

        fake.resetSucceeds = false
        after.resetAndAskAgain(.inputMonitoring)
        check(after.resetFailed == .inputMonitoring, "reset: a failed reset is reported")
        check(after.status(.inputMonitoring).isStale, "reset: and the fix stays on screen")
        after.stop()

        fake.requirement = a
        fake.ax = true; fake.im = true
        fake.engineInstalled = true
        let fine = OnboardingModel(startHotkey: { true }, environment: fake.environment(defaults: defaults))
        fine.begin()
        check(fine.step == .tryIt, "update: with every grant applying, Setup opens on the Try it page, not the first", "\(fine.step)")
        fine.stop()

        // A first run: Allow, System Settings, back without it applying.
        let fresh = FakeSystem()
        let freshDefaults = EphemeralDefaults()
        fresh.mic = .granted
        let model = OnboardingModel(startHotkey: { false }, environment: fresh.environment(defaults: freshDefaults))
        model.begin()
        check(model.step == .accessibility, "first run: a Mac that already granted the microphone starts on what is missing", "\(model.step)")
        model.allow(.accessibility)
        check(fresh.settingsOpened == [.accessibility] && fresh.requests.isEmpty, "allow: the click opens System Settings with the guide beside it")
        model.allow(.accessibility)
        check(fresh.settingsOpened == [.accessibility, .accessibility], "allow: a later click opens System Settings again, so it always does something")
        check(model.status(.accessibility) == .missing, "allow: not stale while the user is still in System Settings")
        model.appBecameActive(awayFor: 1)
        check(model.status(.accessibility) == .missing, "back: a moment away (macOS's own prompt) is not a visit to System Settings")
        model.appBecameActive(awayFor: 20)
        check(model.status(.accessibility) == .stale(.backFromSettings), "back: still not applying after System Settings shows the fix")
        check(model.step == .accessibility, "back: and keeps the step")
        fresh.ax = true
        model.refresh(announce: true)
        check(model.status(.accessibility) == .granted && model.backFromSettings.isEmpty, "back: a grant that lands clears it")
        check(model.step == .engine, "back: and moves on", "\(model.step)")
        model.reportAlreadyOn(.inputMonitoring)
        check(model.status(.inputMonitoring) == .stale(.userSaysOn), "already on: the user's word shows the fix")
        model.stop()

        // The microphone: not asked yet means the prompt will record this build.
        fresh.mic = .notDetermined
        fresh.requirement = b
        PermissionHistory(defaults: freshDefaults).record(.microphone, granted: true, requirement: a)
        let micModel = OnboardingModel(startHotkey: { false }, environment: fresh.environment(defaults: freshDefaults))
        check(micModel.status(.microphone) == .missing, "microphone: not yet asked is missing, the prompt fixes it")
        fresh.mic = .denied
        micModel.refresh(announce: false)
        check(micModel.status(.microphone) == .stale(.appChanged), "microphone: denied after an update is stale")
    }

    /// The setup step dots and live "waiting" state.
    private static func runOnboardingProgressCases() {
        report("case: the setup step dots show each step's live state")
        typealias F = OnboardingFlow
        check(F.mark(.accessibility, current: .microphone, status: .stale(.appChanged), engineDone: false) == .attention,
              "progress: a stale permission asks for attention even when not on screen")
        check(F.mark(.accessibility, current: .accessibility, status: .stale(.backFromSettings), engineDone: false) == .attention,
              "progress: and on screen")
        check(F.mark(.microphone, current: .microphone, status: .missing, engineDone: false) == .current,
              "progress: the step on screen is current")
        check(F.mark(.microphone, current: .engine, status: .granted, engineDone: false) == .done,
              "progress: a granted permission is done")
        check(F.mark(.accessibility, current: .welcome, status: .missing, engineDone: false) == .pending,
              "progress: a missing permission is pending")
        check(F.mark(.engine, current: .tryIt, status: nil, engineDone: true) == .done, "progress: a working engine is done")
        check(F.mark(.engine, current: .accessibility, status: nil, engineDone: false) == .pending, "progress: a missing engine is pending")
        check(F.mark(.tryIt, current: .engine, status: nil, engineDone: true) == .pending, "progress: the Try it page is pending until reached")

        let fake = FakeSystem()
        fake.mic = .granted
        let model = OnboardingModel(startHotkey: { false }, environment: fake.environment(defaults: EphemeralDefaults()))
        model.begin()
        check(!model.isWaiting(.accessibility), "waiting: not before Allow")
        model.allow(.accessibility)
        check(model.isWaiting(.accessibility), "waiting: after Allow, until the grant lands")
        check(model.mark(.accessibility) == .current, "waiting: still the current step")
        fake.ax = true
        model.refresh(announce: true)
        check(!model.isWaiting(.accessibility), "waiting: cleared when the grant lands")
        check(model.mark(.accessibility) == .done, "waiting: and the step shows done", "\(model.mark(.accessibility))")
        model.stop()
    }

    /// The engine gets ready in the background while the permissions are
    /// done, finished steps are skipped, and the Try it page notices when
    /// dictated words arrive.
    private static func runEffortlessSetupCases() {
        report("case: setup gets the engine ready in the background and skips what is done")
        typealias F = OnboardingFlow
        typealias G = PermissionGrants
        let none = G(microphone: false, accessibility: false)
        let mic = G(microphone: true, accessibility: false)
        let all = G(microphone: true, accessibility: true, systemAudio: true)

        // The pure rules.
        check(F.startsEngineByItself(responding: false, programPresent: true), "engine: not answering, program here: starts without a click")
        check(!F.startsEngineByItself(responding: true, programPresent: true), "engine: already answering: nothing to start")
        check(!F.startsEngineByItself(responding: false, programPresent: false), "engine: no program: waits for a click (installing needs consent)")
        check(F.nextNeeded(after: .accessibility, grants: all, engineReady: true) == .tryIt, "skip: a ready engine's step is skipped")
        check(F.nextNeeded(after: .accessibility, grants: all, engineReady: false) == .engine, "skip: an engine still getting ready is shown")
        check(F.nextNeeded(after: .welcome, grants: mic) == .accessibility, "skip: Get started skips a microphone already allowed")
        check(F.nextNeeded(after: .welcome, grants: all, engineReady: true) == .tryIt, "skip: with everything done, Get started goes straight to Try it")
        check(F.stepAfterRefresh(current: .accessibility, before: mic, now: all, engineReady: true) == .tryIt,
              "skip: the last grant goes straight to Try it when the engine is ready")
        check(F.stepAfterEngine(current: .engine, ready: true, grants: all) == .tryIt, "engine: ready on its own step moves on by itself")
        check(F.stepAfterEngine(current: .accessibility, ready: true, grants: mic) == .accessibility, "engine: ready during a permission step leaves the step alone")
        check(F.stepAfterEngine(current: .engine, ready: false, grants: all) == .engine, "engine: a failure stays on its step")
        check(F.previousShown(before: .engine, grants: all, engineReady: false, returning: true) == nil, "back: nothing to go back to for a returning user")
        check(F.previousShown(before: .engine, grants: all, engineReady: false, returning: false) == .welcome, "back: a first run goes back to the welcome page")
        check(F.previousShown(before: .tryIt, grants: all, engineReady: false, returning: true) == .engine, "back: from Try it to an engine still getting ready")
        check(F.previousShown(before: .tryIt, grants: mic, engineReady: true, returning: true) == .accessibility, "back: skips done steps to the one still needed")
        check(F.previousShown(before: .microphone, grants: none, engineReady: false, returning: false) == .welcome, "back: the first step goes to the welcome page")
        check(F.previousShown(before: .welcome, grants: none, engineReady: false, returning: false) == nil, "back: none on the welcome page")

        check(OnboardingMotion.duration(reduceMotion: true) == 0, "motion: none with Reduce Motion on")
        check(OnboardingMotion.animation(reduceMotion: true) == nil, "motion: no animation with Reduce Motion on")
        check((0.15...0.3).contains(OnboardingMotion.duration(reduceMotion: false)), "motion: short otherwise",
              "\(OnboardingMotion.duration(reduceMotion: false))")

        var estimate = DownloadEstimate()
        check(estimate.secondsLeft() == nil, "estimate: nothing before the download starts")
        estimate.add(0.30, at: 0)
        check(estimate.secondsLeft() == nil, "estimate: one reading is not a speed")
        var early = estimate
        early.add(0.31, at: 1)
        check(early.secondsLeft() == nil, "estimate: not after a single second")
        estimate.add(0.42, at: 30)
        let left = estimate.secondsLeft() ?? -1
        check(abs(left - 145) < 1, "estimate: 12 points in 30 s leaves 58 points, about 145 s", "\(left)")
        check(DownloadEstimate.describe(left) == "About 2 minutes left", "estimate: said in minutes", DownloadEstimate.describe(left) ?? "nil")
        check(DownloadEstimate.describe(30) == "Less than a minute left", "estimate: under a minute")
        check(DownloadEstimate.describe(70) == "About a minute left", "estimate: about a minute")
        check(DownloadEstimate.describe(7200) == "Over an hour left", "estimate: very slow")
        check(DownloadEstimate.describe(nil) == nil, "estimate: unknown says nothing")
        estimate.add(0.05, at: 31)
        check(estimate.secondsLeft() == nil, "estimate: a download that started over measures again")
        var stalled = DownloadEstimate()
        stalled.add(0.5, at: 0)
        stalled.add(0.5, at: 10)
        check(stalled.secondsLeft() == nil, "estimate: no progress, no made-up time")
        var window = DownloadEstimate()
        window.add(0.0, at: 0)
        window.add(0.1, at: 100)
        window.add(0.2, at: 105)
        window.add(0.3, at: 110)
        let recent = window.secondsLeft() ?? -1
        // 0.2 in the last 10 s: 0.7 left is 35 s (the slow start alone would say 700).
        check(abs(recent - 35) < 1, "estimate: measured on the last seconds, not the slow start", "\(recent)")

        check(!TryIt.arrived(baseline: nil, practice: "Hello"), "try it: typing without Fn is not a dictation")
        check(TryIt.arrived(baseline: "", practice: "Hello"), "try it: words after Fn arrived")
        check(!TryIt.arrived(baseline: "", practice: " \n"), "try it: blank is not words")
        check(!TryIt.arrived(baseline: "Hi", practice: "Hi "), "try it: nothing new")
        check(TryIt.arrived(baseline: "Hi.", practice: "Hi. How are you?"), "try it: new words after earlier ones")
        check(!TryIt.arrived(baseline: "Hello there", practice: "Hello"), "try it: deleting is not arriving")
        func phase(restart: Bool = false, running: Bool = true, down: Bool = false, succeeded: Bool = false,
                   pressed: Bool = false, released: TimeInterval? = nil, shown: TimeInterval = 0) -> TryIt.Phase {
            TryIt.phase(needsRestart: restart, hotkeyRunning: running, fnDown: down, succeeded: succeeded,
                        pressedFn: pressed, sinceRelease: released, sinceShown: shown)
        }
        check(phase(restart: true, running: false) == .restart, "try it: a restart comes first")
        check(phase(running: false) == .starting, "try it: waits for the Fn listener")
        check(phase() == .waiting, "try it: ready when you are")
        check(phase(down: true, pressed: true) == .listening, "try it: Fn held is listening")
        check(phase(down: true, succeeded: true, pressed: true) == .listening, "try it: holding Fn again listens again")
        check(phase(pressed: true, released: 1) == .writing, "try it: just let go is writing")
        check(phase(succeeded: true, pressed: true, released: 1) == .success, "try it: words arrived is success")
        check(phase(pressed: true, released: TryIt.nothingAfter + 1) == .nothingArrived, "try it: nothing after a while says so")
        check(phase(shown: TryIt.hintAfter + 1) == .hint, "try it: nothing tried for a while shows the hint")
        check(phase(shown: TryIt.hintAfter - 5) == .waiting, "try it: no hint too early")

        let guide = Onboarding.switchOn(.accessibility, appName: "talkflow")
        check(guide.place.hasSuffix("Accessibility") && guide.action == "Switch on talkflow", "guide: says where and what to switch on",
              "\(guide.place) / \(guide.action)")
        check(Onboarding.switchOn(.microphone, appName: "talkflow test").action == "Switch on talkflow test", "guide: uses the name System Settings shows")
        check(Permissions.Service.allCases.allSatisfy { service in
            let text = Onboarding.switchOn(service, appName: "talkflow")
            return (text.place + text.action).allSatisfy(\.isASCII)
        }, "guide: plain ASCII")

        // The model: the download starts as setup opens, and only once.
        let fake = FakeSystem()
        let model = OnboardingModel(startHotkey: { true }, environment: fake.environment(defaults: EphemeralDefaults()))
        model.begin()
        check(model.step == .welcome, "background: setup still opens on the welcome page", "\(model.step)")
        check(fake.engineSetups.count == 1, "background: the engine setup starts as setup opens", "\(fake.engineSetups.count)")
        check(model.engineBusy, "background: and is under way")
        model.begin()
        model.startEngineIfNeeded()
        model.runEngineSetup()
        model.stop()
        model.begin()
        check(fake.engineSetups.count == 1 && fake.engineChecks == 1, "background: never a second download, whatever asks for one",
              "setups \(fake.engineSetups.count), checks \(fake.engineChecks)")
        model.goNext()
        check(model.step == .microphone, "background: the permissions go on meanwhile", "\(model.step)")
        model.engineChanged(.working(EngineSetup.downloadingMessage, 0.0), at: 0)
        model.engineChanged(.working(EngineSetup.downloadingMessage, 0.3), at: 10)
        check(model.engineFraction == 0.3 && model.mark(.engine) == .pending, "background: its progress shows while the step is pending")
        check(model.downloadTimeLeft == "Less than a minute left", "background: with an estimate", model.downloadTimeLeft ?? "nil")
        model.stop() // the window closes
        model.engineChanged(.ready)
        check(model.engine == .ready && !model.engineBusy, "background: closing setup does not stop it")
        model.begin()
        check(model.step == .microphone && fake.engineSetups.count == 1, "background: reopened, nothing starts again", "\(model.step)")
        fake.mic = .granted
        model.refresh(announce: true)
        check(model.step == .accessibility, "background: the microphone grant moves on", "\(model.step)")
        fake.ax = true; fake.im = true
        model.refresh(announce: true)
        check(model.step == .tryIt, "skip: the engine was ready, so the last grant goes straight to Try it", "\(model.step)")
        check(model.mark(.engine) == .done, "skip: and the engine shows done")
        model.stop()

        // A failure: one Try again starts it once more.
        let failing = FakeSystem()
        let retry = OnboardingModel(startHotkey: { true }, environment: failing.environment(defaults: EphemeralDefaults()))
        retry.begin()
        failing.engineSetups.last?(.failed("The download stopped: The network connection was lost."))
        check(!retry.engineBusy && retry.engine.isFinished, "failure: the setup stops and says so")
        retry.runEngineSetup()
        retry.runEngineSetup()
        check(failing.engineSetups.count == 2, "failure: Try again starts it once more, not twice", "\(failing.engineSetups.count)")
        retry.stop()

        // On the engine step itself: ready moves on by itself.
        let onStep = FakeSystem()
        onStep.mic = .granted; onStep.ax = true; onStep.im = true
        let onStepDefaults = EphemeralDefaults()
        onStepDefaults.set(true, forKey: Onboarding.completedKey)
        let engineStep = OnboardingModel(startHotkey: { true }, environment: onStep.environment(defaults: onStepDefaults))
        engineStep.begin()
        check(engineStep.step == .engine && onStep.engineSetups.count == 1, "engine step: opens on it, already working", "\(engineStep.step)")
        onStep.engineSetups.last?(.working("Starting the speech engine...", nil))
        check(engineStep.step == .engine && engineStep.engineFraction == nil, "engine step: starting has no percentage")
        onStep.engineSetups.last?(.ready)
        check(engineStep.step == .tryIt, "engine step: moves on when the engine is ready", "\(engineStep.step)")
        engineStep.stop()

        // Already answering: nothing to download, and nothing shown for it.
        let alive = FakeSystem()
        alive.engineAlive = true
        alive.mic = .granted; alive.ax = true; alive.im = true
        let ready = OnboardingModel(startHotkey: { true }, environment: alive.environment(defaults: EphemeralDefaults()))
        ready.begin()
        check(ready.engine == .ready && alive.engineSetups.isEmpty, "alive: a running engine is not set up again")
        check(ready.step == .tryIt, "alive: a Mac with everything done opens straight on Try it, no welcome page", "\(ready.step)")
        check(ready.previousStep == nil, "alive: and has nothing to go back to")
        ready.stop()

        // No program (a build without one): waits for the button.
        let bare = FakeSystem()
        bare.programPresent = false
        let waiting = OnboardingModel(startHotkey: { true }, environment: bare.environment(defaults: EphemeralDefaults()))
        waiting.begin()
        check(waiting.engine == .needsSetup && bare.engineSetups.isEmpty, "no program: nothing is installed without a click")
        waiting.runEngineSetup()
        check(bare.engineSetups.count == 1, "no program: the button starts it")
        waiting.stop()

        // A returning user only sees what is missing.
        let back = FakeSystem()
        let backDefaults = EphemeralDefaults()
        backDefaults.set(true, forKey: Onboarding.completedKey)
        let returning = OnboardingModel(startHotkey: { true }, environment: back.environment(defaults: backDefaults))
        returning.begin()
        check(returning.step == .microphone, "returning: opens on what is missing", "\(returning.step)")
        check(!returning.firstRun, "returning: not shown as a first run")
        check(returning.previousStep == nil, "returning: no Back to the welcome page")
        returning.stop()

        // Try it: success only when dictated words arrive.
        let tryFake = FakeSystem()
        tryFake.engineAlive = true
        tryFake.engineInstalled = true
        tryFake.mic = .granted; tryFake.ax = true; tryFake.im = true
        let tryDefaults = EphemeralDefaults()
        tryDefaults.set(true, forKey: Onboarding.completedKey)
        let tryIt = OnboardingModel(startHotkey: { true }, environment: tryFake.environment(defaults: tryDefaults))
        tryIt.begin()
        check(tryIt.step == .tryIt && tryIt.hotkeyRunning, "try it: opens on the Try it page with Fn listening", "\(tryIt.step)")
        check(tryIt.tryItPhase(at: Date()) == .waiting, "try it: ready when you are")
        tryIt.practice = "typed by hand"
        check(tryIt.tryItPhase(at: Date()) == .waiting, "try it: typing by hand is not a success")
        tryIt.fnChanged(down: true)
        check(tryIt.tryItPhase(at: Date()) == .listening, "try it: Fn held shows listening")
        tryIt.practice = "typed by hand Hello there"
        check(tryIt.tryItPhase(at: Date()) == .listening, "try it: still listening while Fn is held")
        tryIt.fnChanged(down: false)
        check(tryIt.tryItPhase(at: Date()) == .success, "try it: let go with new words is a success")
        tryIt.practice = ""
        check(tryIt.tryItPhase(at: Date()) == .success, "try it: and it stays a success")
        tryIt.stop()

        let quiet = OnboardingModel(startHotkey: { true }, environment: tryFake.environment(defaults: tryDefaults))
        quiet.begin()
        quiet.fnChanged(down: true)
        quiet.fnChanged(down: false)
        check(quiet.tryItPhase(at: Date()) == .writing, "try it: just let go, writing")
        check(quiet.tryItPhase(at: Date().addingTimeInterval(TryIt.nothingAfter + 1)) == .nothingArrived, "try it: nothing arrived says so")
        check(quiet.tryItPhase(at: Date().addingTimeInterval(1)) != .success, "try it: no words, no success")
        quiet.stop()

        let motionFake = FakeSystem()
        motionFake.reduceMotion = true
        let still = OnboardingModel(startHotkey: { true }, environment: motionFake.environment(defaults: EphemeralDefaults()))
        check(still.reduceMotion, "motion: setup follows the Reduce Motion setting")
    }

    /// Stands in for macOS in the setup checks: permission states, prompts,
    /// System Settings and tccutil are all recorded here instead of touched.
    private final class FakeSystem {
        var mic = Permissions.MicrophoneStatus.notDetermined
        var ax = false
        var im = false
        var engineInstalled = false
        var requirement: String? = "cdhash H\"aaaa\""
        var asked: Set<Permissions.Service> = []
        var requests: [Permissions.Service] = []
        var settingsOpened: [Permissions.Pane] = []
        var resets: [Permissions.Service] = []
        var resetSucceeds = true
        /// The engine: whether it answers, whether its program is here, and
        /// each setup started (its report callback, to drive by hand).
        var engineAlive = false
        var programPresent = true
        var engineChecks = 0
        var engineSetups: [(EngineState) -> Void] = []
        var reduceMotion = false
        var audio = SystemAudioStatus.unknown
        var audioRequests = 0
        var notesSupported = true
        var appLocation = AppLocation.fine
        var guideOutcome = GuideOutcome.shown
        var guides: [GuideRequest] = []
        var guideHides = 0

        func environment(defaults: UserDefaults) -> OnboardingEnvironment {
            OnboardingEnvironment(
                microphone: { self.mic }, accessibility: { self.ax }, inputMonitoring: { self.im },
                engineInstalled: { self.engineInstalled }, defaults: defaults, advanceDelay: 0,
                designatedRequirement: requirement,
                asked: { self.asked.contains($0) },
                request: { service, done in self.requests.append(service); self.asked.insert(service); done() },
                openSettings: { self.settingsOpened.append($0) },
                resetGrant: { service, done in self.resets.append(service); done(self.resetSucceeds) },
                staleGrace: 0,
                fnKeyHasSystemAction: { false },
                engineResponding: { done in self.engineChecks += 1; done(self.engineAlive) },
                engineProgramPresent: { self.programPresent },
                setUpEngine: { report in self.engineSetups.append(report) },
                reduceMotion: { self.reduceMotion },
                appName: "talkflow",
                systemAudio: { self.audio },
                requestSystemAudio: { done in self.audioRequests += 1; done() },
                notesSupported: notesSupported,
                appLocation: appLocation,
                showGuide: { request, done in self.guides.append(request); done(self.guideOutcome) },
                hideGuide: { self.guideHides += 1 })
        }
    }

    /// Onboarding v2: the new step order, notes step, guide panel and move
    /// screen, on the pure rules and on the model with fakes only.
    private static func runOnboardingV2Cases() {
        report("case: setup v2 steps, meeting notes, guide and move to Applications")
        typealias F = OnboardingFlow
        typealias G = PermissionGrants
        let none = G(microphone: false, accessibility: false, systemAudio: false)
        let mic = G(microphone: true, accessibility: false, systemAudio: false)
        let micAX = G(microphone: true, accessibility: true, systemAudio: false)
        let all = G(microphone: true, accessibility: true, systemAudio: true)

        // Order and resume.
        check(OnboardingStep.allCases == [.welcome, .microphone, .accessibility, .engine, .tryIt, .meetingNotes, .done], "v2 order: the steps in flow order")
        check(OnboardingStep.welcome.next == .microphone && OnboardingStep.accessibility.next == .engine && OnboardingStep.done.next == nil,
              "v2 order: next skips the dropped raw value")
        check(OnboardingStep.welcome.previous == nil && OnboardingStep.engine.previous == .accessibility, "v2 order: previous skips the dropped raw value")
        let restored = (-1...8).map { OnboardingStep.restored($0) }
        check(restored == [nil, .welcome, .microphone, .accessibility, .accessibility, .engine, .tryIt, .meetingNotes, .done, nil],
              "v2 order: saved progress maps to a step, the old Input Monitoring save to Accessibility", "\(restored)")
        check(F.steps(notesSupported: false) == [.welcome, .microphone, .accessibility, .engine, .tryIt, .done], "v2 order: no meeting notes step when unsupported")
        check(F.steps(notesSupported: true) == OnboardingStep.allCases, "v2 order: every step when supported")
        check(!F.offersNotes(supported: false, skipped: false, granted: false), "v2 notes: not offered when unsupported")
        check(F.offersNotes(supported: true, skipped: false, granted: false), "v2 notes: offered when supported")
        check(!F.offersNotes(supported: true, skipped: true, granted: false), "v2 notes: not offered once skipped")
        check(!F.offersNotes(supported: true, skipped: false, granted: true), "v2 notes: not offered once granted")

        // Flow.
        check(F.nextNeeded(after: .welcome, grants: none) == .microphone, "v2 flow: Get started goes to the microphone")
        check(F.nextNeeded(after: .welcome, grants: micAX, engineReady: true) == .tryIt, "v2 flow: with the basics done, Get started goes to Try it")
        check(F.nextNeeded(after: .accessibility, grants: micAX, engineReady: false) == .engine, "v2 flow: Accessibility goes to the engine")
        check(F.nextNeeded(after: .tryIt, grants: micAX, engineReady: true, offerNotes: true) == .meetingNotes, "v2 flow: Try it goes to meeting notes")
        check(F.nextNeeded(after: .tryIt, grants: micAX, engineReady: true, offerNotes: false) == .done, "v2 flow: Try it skips meeting notes when not offered")
        check(F.nextNeeded(after: .tryIt, grants: all, engineReady: true, offerNotes: true) == .done, "v2 flow: Try it skips meeting notes when allowed")
        check(F.nextNeeded(after: .meetingNotes, grants: micAX) == .done, "v2 flow: meeting notes goes to the last page")
        check(F.nextNeeded(after: .done, grants: micAX) == .done, "v2 flow: nothing after the last page")
        for step in OnboardingStep.allCases {
            for grants in [none, mic, micAX, all] {
                check(F.stepAfterRefresh(current: step, before: grants, now: grants) == step, "v2 flow: nothing changed keeps \(step)")
            }
        }
        check(F.stepAfterRefresh(current: .microphone, before: none, now: mic) == .accessibility, "v2 flow: the microphone grant moves to Accessibility")
        check(F.stepAfterRefresh(current: .accessibility, before: mic, now: micAX, engineReady: true) == .tryIt, "v2 flow: Accessibility with a ready engine goes to Try it")
        check(F.stepAfterRefresh(current: .accessibility, before: mic, now: micAX, engineReady: false) == .engine, "v2 flow: Accessibility without an engine goes to the engine")
        check(F.stepAfterRefresh(current: .meetingNotes, before: micAX, now: all) == .done, "v2 flow: the system audio grant moves to the last page")
        check(F.stepAfterRefresh(current: .tryIt, before: micAX, now: all) == .tryIt, "v2 flow: Try it never moves by itself")
        check(F.previousShown(before: .done, grants: micAX, engineReady: true, returning: false, offerNotes: true) == .meetingNotes, "v2 back: from the last page to meeting notes")
        check(F.previousShown(before: .done, grants: micAX, engineReady: true, returning: false, offerNotes: false) == .tryIt, "v2 back: meeting notes skipped when not offered")
        check(F.previousShown(before: .done, grants: all, engineReady: true, returning: false, offerNotes: true) == .tryIt, "v2 back: meeting notes skipped when allowed")
        check(F.previousShown(before: .tryIt, grants: micAX, engineReady: true, returning: false) == .welcome, "v2 back: a first run goes back to the welcome page")
        check(F.previousShown(before: .tryIt, grants: micAX, engineReady: true, returning: true) == nil, "v2 back: a returning user has nowhere to go")
        check(F.previousShown(before: .tryIt, grants: mic, engineReady: true, returning: true) == .accessibility, "v2 back: to the permission still needed")
        check(F.previousShown(before: .tryIt, grants: micAX, engineReady: false, returning: true) == .engine, "v2 back: to an engine still getting ready")
        check(F.previousShown(before: .microphone, grants: none, engineReady: false, returning: false) == .welcome
              && F.previousShown(before: .welcome, grants: none, engineReady: false, returning: false) == nil, "v2 back: the first step goes to welcome, welcome has none")
        check(F.initialStep(completed: false, saved: nil, grants: none, engineInstalled: false) == .welcome, "v2 start: a first run opens on welcome")
        check(F.initialStep(completed: false, saved: .accessibility, grants: mic, engineInstalled: false) == .accessibility, "v2 start: resumes on its step")
        check(F.initialStep(completed: false, saved: OnboardingStep.restored(3), grants: micAX, engineInstalled: false) == .engine,
              "v2 start: the old Input Monitoring save resumes past the granted step")
        check(F.initialStep(completed: false, saved: .accessibility, grants: none, engineInstalled: false) == .microphone, "v2 start: goes back to a lost grant")
        check(F.initialStep(completed: true, saved: nil, grants: micAX, engineInstalled: true) == .tryIt, "v2 start: a finished setup with nothing missing opens on Try it")
        check(F.initialStep(completed: true, saved: nil, grants: mic, engineInstalled: true) == .accessibility, "v2 start: a finished setup opens on what is missing")
        check(F.firstMissing(all, engineInstalled: true) == nil && F.firstMissing(micAX, engineInstalled: true) == nil
              && F.firstMissing(mic, engineInstalled: true) == .accessibility, "v2 start: system audio is never required")
        let interrupted = { (progress: Int?, completed: Bool) -> Bool in
            let defaults = EphemeralDefaults()
            if let progress { defaults.set(progress, forKey: Onboarding.progressKey) }
            if completed { defaults.set(true, forKey: Onboarding.completedKey) }
            return Onboarding.wasInterrupted(defaults: defaults)
        }
        check(interrupted(2, false) && interrupted(3, false), "v2 launch: an unfinished Accessibility save opens setup again")
        check(!interrupted(0, false) && !interrupted(5, false) && !interrupted(6, false) && !interrupted(7, false),
              "v2 launch: welcome, Try it, meeting notes and the last page do not")
        check(!interrupted(2, true), "v2 launch: a finished setup does not")

        // The model.
        // 42. A first run, with the guide.
        let first = FakeSystem()
        let firstModel = OnboardingModel(startHotkey: { true }, environment: first.environment(defaults: EphemeralDefaults()))
        firstModel.begin()
        check(firstModel.step == .welcome, "v2 model: a first run opens on welcome", "\(firstModel.step)")
        firstModel.goNext()
        check(firstModel.step == .microphone, "v2 model: Get started goes to the microphone", "\(firstModel.step)")
        first.mic = .granted
        firstModel.refresh(announce: true)
        check(firstModel.step == .accessibility, "v2 model: the microphone grant moves on", "\(firstModel.step)")
        firstModel.allow(.accessibility)
        check(first.settingsOpened == [.accessibility], "v2 model: Allow opens the Accessibility pane", "\(first.settingsOpened)")
        check(first.guides.last == GuideRequest(target: .accessibility, mode: .drag), "v2 model: with the drag guide", "\(first.guides)")
        check(!first.requests.contains(.accessibility), "v2 model: macOS's own prompt is not used")
        check(firstModel.guideShown == [.accessibility] && firstModel.isWaiting(.accessibility), "v2 model: the guide is shown and setup waits")
        first.ax = true
        firstModel.refresh(announce: true)
        check(first.guideHides == 1 && firstModel.guideShown.isEmpty, "v2 model: the grant hides the guide", "\(first.guideHides)")
        check(firstModel.step == .engine, "v2 model: and moves on to the engine", "\(firstModel.step)")
        firstModel.stop()

        // 43. The panel could not find System Settings.
        let lost = FakeSystem()
        lost.guideOutcome = .notFound
        lost.mic = .granted
        let lostModel = OnboardingModel(startHotkey: { true }, environment: lost.environment(defaults: EphemeralDefaults()))
        lostModel.begin()
        lostModel.allow(.accessibility)
        check(lost.requests == [.accessibility], "v2 fallback: macOS's own prompt is used", "\(lost.requests)")
        check(lostModel.guideFailed == [.accessibility] && lostModel.guideShown.isEmpty, "v2 fallback: the page shows the old flow")
        lostModel.stop()

        // 44, 45. The microphone.
        let micFresh = FakeSystem()
        let micFreshModel = OnboardingModel(startHotkey: { true }, environment: micFresh.environment(defaults: EphemeralDefaults()))
        micFreshModel.begin()
        micFreshModel.allow(.microphone)
        check(micFresh.requests == [.microphone] && micFresh.guides.isEmpty, "v2 microphone: not asked yet shows macOS's prompt, no guide")
        micFreshModel.stop()
        let micDenied = FakeSystem()
        micDenied.mic = .denied
        let micDeniedModel = OnboardingModel(startHotkey: { true }, environment: micDenied.environment(defaults: EphemeralDefaults()))
        micDeniedModel.begin()
        micDeniedModel.allow(.microphone)
        check(micDenied.settingsOpened == [.microphone], "v2 microphone: denied opens the pane", "\(micDenied.settingsOpened)")
        check(micDenied.guides.last == GuideRequest(target: .microphone, mode: .switchOn), "v2 microphone: with the switch-on guide", "\(micDenied.guides)")
        micDeniedModel.stop()

        // 46. Meeting notes offered, then skipped.
        func notesFake() -> FakeSystem {
            let fake = FakeSystem()
            fake.mic = .granted; fake.ax = true; fake.im = true
            fake.engineAlive = true; fake.engineInstalled = true
            return fake
        }
        let offered = notesFake()
        let offeredDefaults = EphemeralDefaults()
        let offeredModel = OnboardingModel(startHotkey: { true }, environment: offered.environment(defaults: offeredDefaults))
        offeredModel.begin()
        check(offeredModel.step == .tryIt, "v2 notes: setup with the basics done opens on Try it", "\(offeredModel.step)")
        offeredModel.goNext()
        check(offeredModel.step == .meetingNotes, "v2 notes: Continue goes to meeting notes", "\(offeredModel.step)")
        check(!offeredModel.canContinue, "v2 notes: and cannot continue before asking")
        offeredModel.skipNotes()
        check(offeredModel.step == .done, "v2 notes: Skip goes to the last page", "\(offeredModel.step)")
        check(offeredDefaults.bool(forKey: Onboarding.notesSkippedKey), "v2 notes: and is remembered")
        offeredModel.stop()
        let skipped = OnboardingModel(startHotkey: { true }, environment: offered.environment(defaults: offeredDefaults))
        skipped.begin()
        check(skipped.step == .tryIt, "v2 notes: a second setup opens on Try it", "\(skipped.step)")
        skipped.goNext()
        check(skipped.step == .done, "v2 notes: and does not offer meeting notes again", "\(skipped.step)")
        skipped.stop()

        // 47. Allowing.
        let allowing = notesFake()
        let allowingModel = OnboardingModel(startHotkey: { true }, environment: allowing.environment(defaults: EphemeralDefaults()))
        allowingModel.begin()
        allowingModel.goNext()
        check(allowingModel.step == .meetingNotes, "v2 allow: at meeting notes", "\(allowingModel.step)")
        allowingModel.allowSystemAudio()
        check(allowing.audioRequests == 1 && allowingModel.systemAudioAsked, "v2 allow: Allow asks once")
        allowing.audio = .granted
        allowingModel.refresh(announce: true)
        check(allowingModel.step == .done, "v2 allow: the grant moves to the last page", "\(allowingModel.step)")
        allowingModel.stop()

        // 48. Denied.
        let denied = notesFake()
        denied.audio = .denied
        let deniedModel = OnboardingModel(startHotkey: { true }, environment: denied.environment(defaults: EphemeralDefaults()))
        deniedModel.begin()
        deniedModel.goNext()
        deniedModel.allowSystemAudio()
        check(denied.settingsOpened.last == .systemAudio, "v2 denied: opens the System Audio pane", "\(denied.settingsOpened)")
        check(denied.guides.last == GuideRequest(target: .systemAudio, mode: .switchOn), "v2 denied: with the switch-on guide", "\(denied.guides)")
        check(denied.audioRequests == 0, "v2 denied: macOS is not asked again")
        deniedModel.stop()

        // 49. Cannot tell after asking.
        let unknown = notesFake()
        let unknownModel = OnboardingModel(startHotkey: { true }, environment: unknown.environment(defaults: EphemeralDefaults()))
        unknownModel.begin()
        unknownModel.goNext()
        unknownModel.allowSystemAudio()
        check(unknown.audio == .unknown && unknownModel.canContinue, "v2 unknown: after asking, when it cannot be read, Continue is open")
        unknownModel.stop()

        // 50. macOS before 14.2.
        let old = notesFake()
        old.notesSupported = false
        let oldModel = OnboardingModel(startHotkey: { true }, environment: old.environment(defaults: EphemeralDefaults()))
        oldModel.begin()
        check(oldModel.step == .tryIt && !oldModel.notesSupported, "v2 old macOS: opens on Try it", "\(oldModel.step)")
        oldModel.goNext()
        check(oldModel.step == .done, "v2 old macOS: no meeting notes step", "\(oldModel.step)")
        oldModel.stop()

        // 51. Going back hides the guide.
        // (At the microphone step: once the microphone is granted the Mac counts as
        // returning, and Back from Accessibility then has nowhere to go.)
        let back = FakeSystem()
        back.mic = .denied
        let backModel = OnboardingModel(startHotkey: { true }, environment: back.environment(defaults: EphemeralDefaults()))
        backModel.begin()
        backModel.goNext()
        backModel.allow(.microphone)
        check(backModel.step == .microphone && backModel.guideShown == [.microphone], "v2 back: at the microphone with the guide shown", "\(backModel.step)")
        backModel.goBack()
        check(backModel.step == .welcome && back.guideHides == 1 && backModel.guideShown.isEmpty, "v2 back: going back hides the guide", "\(back.guideHides)")
        backModel.stop()

        // 52. Move to Applications.
        let moving = FakeSystem()
        moving.appLocation = .diskImage
        moving.mic = .granted
        let movingModel = OnboardingModel(startHotkey: { true }, environment: moving.environment(defaults: EphemeralDefaults()))
        check(movingModel.needsMove, "v2 move: a copy on the disk image needs the move")
        movingModel.begin()
        movingModel.allow(.accessibility)
        check(moving.settingsOpened.isEmpty && moving.guides.isEmpty, "v2 move: Allow does nothing meanwhile")
        movingModel.stop()
        let settled = FakeSystem()
        check(!OnboardingModel(startHotkey: { true }, environment: settled.environment(defaults: EphemeralDefaults())).needsMove, "v2 move: a copy in place does not")

        // 53. The old Input Monitoring save resumes.
        let resume = FakeSystem()
        resume.mic = .granted; resume.ax = true
        let resumeDefaults = EphemeralDefaults()
        resumeDefaults.set(3, forKey: Onboarding.progressKey)
        let resumeModel = OnboardingModel(startHotkey: { true }, environment: resume.environment(defaults: resumeDefaults))
        resumeModel.begin()
        check(resumeModel.step == .engine, "v2 resume: an old Input Monitoring save resumes on the engine", "\(resumeModel.step)")
        resumeModel.stop()

        // 54. Reaching Try it finishes setup.
        let reach = notesFake()
        let reachDefaults = EphemeralDefaults()
        reachDefaults.set(2, forKey: Onboarding.progressKey)
        let reachModel = OnboardingModel(startHotkey: { true }, environment: reach.environment(defaults: reachDefaults))
        reachModel.begin()
        check(reachModel.step == .tryIt, "v2 done: opens on Try it", "\(reachModel.step)")
        check(reachDefaults.bool(forKey: Onboarding.completedKey) && reachDefaults.object(forKey: Onboarding.progressKey) == nil,
              "v2 done: reaching Try it marks setup completed and drops the saved progress")
        reachModel.stop()
    }

    /// The shortcut: names, recording, storage, and the listener's decisions
    /// fed flagsChanged/keyDown by hand (no event tap is created).
    private static func runHotkeyCases() {
        typealias Key = HotkeySpec.Key
        let controlOption = HotkeySpec(groups: [Key.leftControl.family, Key.leftOption.family])
        check(HotkeySpec.fn.name == "Fn" && HotkeySpec.fn.phrase == "the Fn key", "hotkey: Fn is named Fn")
        check(controlOption.name == "Control + Option", "hotkey: a two-key shortcut names both families", controlOption.name)
        check(HotkeySpec(groups: [[.rightOption]]).name == "Right Option", "hotkey: a one-sided key keeps its side")
        check(HotkeySpec.fromRecorded([.rightOption]) == HotkeySpec(groups: [[.rightOption]]), "hotkey: Right Option alone stays right-only")
        check(HotkeySpec.fromRecorded([.leftCommand]) == HotkeySpec(groups: [Key.leftCommand.family]), "hotkey: Left Command alone means either Command")
        check(HotkeySpec.fromRecorded([.leftOption, .rightControl]) == controlOption, "hotkey: a recorded pair is ordered Control, Option")
        check(HotkeySpec.fromRecorded([]) == nil, "hotkey: nothing recorded is no shortcut")
        check(HotkeySpec(stored: controlOption.stored) == controlOption, "hotkey: stored keycodes round-trip")
        check(HotkeySpec(stored: [[58, 999]]) == nil && HotkeySpec(stored: []) == nil, "hotkey: unknown keycodes are rejected")
        check(controlOption.isSatisfied(by: [.rightControl, .leftOption]), "hotkey: either side satisfies a family")
        check(!controlOption.isSatisfied(by: [.leftControl, .leftOption, .leftCommand]), "hotkey: an extra modifier is someone else's shortcut")

        func flags(_ keys: Key...) -> CGEventFlags {
            var raw: UInt64 = 0
            for key in keys {
                raw |= key.familyMask.rawValue
                raw |= key.deviceMask ?? 0
            }
            return CGEventFlags(rawValue: raw)
        }
        var events: [String] = []
        let monitor = HotkeyMonitor(spec: HotkeySpec(groups: [[.rightOption]]), followsPreferences: false)
        monitor.onStart = { events.append("start") }
        monitor.onStop = { events.append("stop") }
        monitor.onInterrupt = { events.append("interrupt") }
        // These checks press keys back to back with the real clock; double tap is checked on its own below.
        monitor.doubleTapEnabled = { false }

        monitor.flagsChanged(keycode: 58, flags: flags(.leftOption))
        monitor.flagsChanged(keycode: 58, flags: flags())
        check(events.isEmpty, "hotkey: the other Option does not start Right Option", "\(events)")
        monitor.flagsChanged(keycode: 61, flags: flags(.rightOption))
        monitor.flagsChanged(keycode: 61, flags: flags())
        check(events == ["start", "stop"], "hotkey: Right Option down and up starts and stops", "\(events)")

        events = []
        monitor.flagsChanged(keycode: 61, flags: flags(.rightOption))
        monitor.keyDown(keycode: 0, isRepeat: false)
        monitor.flagsChanged(keycode: 61, flags: flags())
        check(events == ["start", "interrupt"], "hotkey: another key while held interrupts, and the release is quiet", "\(events)")

        events = []
        monitor.flagsChanged(keycode: 55, flags: flags(.leftCommand))
        monitor.flagsChanged(keycode: 61, flags: flags(.leftCommand, .rightOption))
        monitor.flagsChanged(keycode: 61, flags: flags(.leftCommand))
        monitor.flagsChanged(keycode: 55, flags: flags())
        check(events.isEmpty, "hotkey: Command then Right Option is not a dictation", "\(events)")

        events = []
        monitor.flagsChanged(keycode: 61, flags: flags(.rightOption))
        monitor.flagsChanged(keycode: 56, flags: flags(.rightOption, .leftShift))
        check(events == ["start", "interrupt"], "hotkey: another modifier while held interrupts", "\(events)")
        monitor.flagsChanged(keycode: 56, flags: flags(.rightOption))
        monitor.flagsChanged(keycode: 61, flags: flags())

        events = []
        var recorded: HotkeySpec??
        monitor.record { recorded = .some($0) }
        monitor.flagsChanged(keycode: 59, flags: flags(.leftControl))
        monitor.flagsChanged(keycode: 58, flags: flags(.leftControl, .leftOption))
        monitor.flagsChanged(keycode: 59, flags: flags(.leftOption))
        check(recorded == nil, "hotkey: recording waits until every key is up")
        monitor.flagsChanged(keycode: 58, flags: flags())
        check(recorded == .some(controlOption) && events.isEmpty, "hotkey: recording Control + Option, without dictating", "\(String(describing: recorded)) \(events)")
        recorded = nil
        monitor.record { recorded = .some($0) }
        monitor.keyDown(keycode: HotkeyMonitor.escapeKeycode, isRepeat: false)
        check(recorded == .some(nil) && !monitor.isRecording, "hotkey: Esc cancels recording")

        monitor.spec = .fn
        events = []
        monitor.flagsChanged(keycode: 63, flags: .maskSecondaryFn)
        monitor.flagsChanged(keycode: 63, flags: [])
        check(events == ["start", "stop"], "hotkey: Fn still works as before", "\(events)")

        // The tap was disabled mid-hold and the key-up never arrived.
        events = []
        monitor.flagsChanged(keycode: 63, flags: .maskSecondaryFn)
        monitor.resync(flags: .maskSecondaryFn)
        check(events == ["start"], "hotkey: a resync while the key is still down keeps the hold", "\(events)")
        monitor.resync(flags: [])
        check(events == ["start", "stop"], "hotkey: a resync after a missed key-up ends the hold", "\(events)")
        monitor.flagsChanged(keycode: 63, flags: [])
        check(events == ["start", "stop"], "hotkey: the late key-up after a resync is quiet", "\(events)")

        monitor.spec = HotkeySpec(groups: [Key.leftShift.family, Key.leftCommand.family])
        events = []
        monitor.flagsChanged(keycode: 56, flags: flags(.leftShift))
        monitor.flagsChanged(keycode: 55, flags: flags(.leftShift, .leftCommand))
        monitor.resync(flags: flags(.leftShift))
        check(events == ["start", "stop"], "hotkey: a resync ends Shift + Command once Command is up", "\(events)")
        monitor.resync(flags: flags())
        events = []
        monitor.resync(flags: flags(.leftShift, .leftCommand))
        check(events.isEmpty, "hotkey: a resync never starts a dictation", "\(events)")

        // Double tap: hands-free dictation, on a fake clock.
        let tapper = HotkeyMonitor(spec: .fn, followsPreferences: false)
        var clock = Date(timeIntervalSince1970: 1000)
        tapper.now = { clock }
        tapper.doubleTapEnabled = { true }
        var tapEvents: [String] = []
        tapper.onStart = { tapEvents.append("start") }
        tapper.onStop = { tapEvents.append("stop") }
        tapper.onInterrupt = { tapEvents.append("interrupt") }
        tapper.onHandsFreeChange = { tapEvents.append($0 ? "handsfree" : "handsfree-off") }
        func fn(_ down: Bool, after seconds: TimeInterval) {
            clock = clock.addingTimeInterval(seconds)
            tapper.flagsChanged(keycode: 63, flags: down ? .maskSecondaryFn : [])
        }
        fn(true, after: 0); fn(false, after: 0.1); fn(true, after: 0.2)
        check(tapEvents == ["start", "stop", "start", "handsfree"] && tapper.handsFree, "doubletap: two quick taps start hands-free", "\(tapEvents)")
        fn(false, after: 0.1)
        check(tapEvents.count == 4 && tapper.handsFree, "doubletap: letting go keeps hands-free going", "\(tapEvents)")
        tapper.keyDown(keycode: 0, isRepeat: false)
        check(tapEvents.count == 4 && tapper.handsFree, "doubletap: typing does not end hands-free", "\(tapEvents)")
        fn(true, after: 5)
        check(tapEvents.suffix(2) == ["handsfree-off", "stop"] && !tapper.handsFree, "doubletap: the next press finishes it", "\(tapEvents)")
        fn(false, after: 0.1)
        check(tapEvents.count == 6, "doubletap: the finishing press's release is quiet", "\(tapEvents)")

        // An accidental tap just before a normal hold: the hold ends on release
        // like any other, with hands-free on and off again in between.
        tapEvents = []
        fn(true, after: 5); fn(false, after: 0.1); fn(true, after: 0.2); fn(false, after: 1.0)
        check(!tapper.handsFree && tapEvents.filter { $0 == "stop" }.count == 2
                && tapEvents == ["start", "stop", "start", "handsfree", "handsfree-off", "stop"],
              "doubletap: a long second press is a normal hold", "\(tapEvents)")
        fn(true, after: 5); fn(false, after: 1.0)
        check(tapEvents.suffix(2) == ["start", "stop"] && !tapper.handsFree, "doubletap: and leaves nothing behind", "\(tapEvents)")

        // A quick second press still locks; the next press ends it as before.
        tapEvents = []
        fn(true, after: 5); fn(false, after: 0.1); fn(true, after: 0.2); fn(false, after: 0.1)
        check(tapper.handsFree && tapEvents == ["start", "stop", "start", "handsfree"],
              "doubletap: a short second press keeps hands-free", "\(tapEvents)")
        fn(true, after: 3)
        check(!tapper.handsFree && tapEvents.suffix(2) == ["handsfree-off", "stop"], "doubletap: and the next press ends it", "\(tapEvents)")
        fn(false, after: 0.1)
        check(tapEvents.count == 6, "doubletap: with a quiet release", "\(tapEvents)")

        tapEvents = []
        fn(true, after: 5); fn(false, after: 0.1); fn(true, after: 0.6)
        check(tapEvents == ["start", "stop", "start"] && !tapper.handsFree, "doubletap: a slow second tap is a normal hold", "\(tapEvents)")
        fn(false, after: 1)
        check(tapEvents == ["start", "stop", "start", "stop"], "doubletap: and ends on release", "\(tapEvents)")

        tapEvents = []
        fn(true, after: 5); fn(false, after: 1.0); fn(true, after: 0.1)
        check(tapEvents == ["start", "stop", "start"] && !tapper.handsFree, "doubletap: a long hold then a tap is not a double tap", "\(tapEvents)")
        fn(false, after: 1)

        tapEvents = []
        fn(true, after: 5); fn(false, after: 0.1); fn(true, after: 0.1); fn(false, after: 0.1)
        tapper.keyDown(keycode: HotkeyMonitor.escapeKeycode, isRepeat: false)
        check(tapEvents == ["start", "stop", "start", "handsfree", "handsfree-off", "interrupt"] && !tapper.handsFree,
              "doubletap: Escape cancels hands-free", "\(tapEvents)")

        tapEvents = []
        fn(true, after: 5); fn(false, after: 0.1); fn(true, after: 0.1); fn(false, after: 0.1)
        tapper.resync(flags: [])
        check(tapper.handsFree && tapEvents.last == "handsfree", "doubletap: a resync never ends hands-free", "\(tapEvents)")
        tapper.finishHandsFree()
        check(tapEvents.suffix(2) == ["handsfree-off", "stop"] && !tapper.handsFree, "doubletap: the menu can finish it", "\(tapEvents)")

        tapEvents = []
        tapper.doubleTapEnabled = { false }
        fn(true, after: 5); fn(false, after: 0.1); fn(true, after: 0.1); fn(false, after: 0.1)
        check(tapEvents == ["start", "stop", "start", "stop"] && !tapper.handsFree, "doubletap: off in Settings means two plain taps", "\(tapEvents)")
        tapper.doubleTapEnabled = { true }

        tapEvents = []
        tapper.startHandsFree()
        check(tapEvents == ["start", "handsfree"] && tapper.handsFree, "doubletap: the menu can start hands-free", "\(tapEvents)")
        fn(true, after: 1); fn(false, after: 0.1)
        check(tapEvents == ["start", "handsfree", "handsfree-off", "stop"], "doubletap: Fn finishes a menu-started one", "\(tapEvents)")

        // Recorder.stop's guard against a hung AVAudioEngine.stop().
        check(Recorder.finishes(within: 1) {}, "recorder: a prompt stop counts as finished")
        let waitStarted = Date()
        let hung = Recorder.finishes(within: 0.1) { Thread.sleep(forTimeInterval: 1) }
        let waited = Date().timeIntervalSince(waitStarted)
        check(!hung && waited < 0.5, "recorder: a hung stop is given up on at the timeout",
              "finished \(hung) after \(String(format: "%.2f", waited))s")
    }

    /// GitHub release parsing and version order, for the update check.
    private static func runUpdaterCases() {
        check(Updater.isNewer("0.2.0", than: "0.1.0"), "0.2.0 is newer than 0.1.0")
        check(Updater.isNewer("0.10.0", than: "0.9.2"), "versions compare numerically, not as text")
        check(!Updater.isNewer("0.1", than: "0.1.0"), "a missing part counts as zero")
        check(!Updater.isNewer("0.1.0", than: "0.2.0"), "an older release is not offered")
        let json = #"{"tag_name":"v0.2.0","draft":false,"prerelease":false,"html_url":"https://github.com/x/y/releases/v0.2.0","assets":[{"name":"notes.txt","browser_download_url":"https://e/notes.txt"},{"name":"talkflow-0.2.0.zip","browser_download_url":"https://e/talkflow-0.2.0.zip"}]}"#
        let release = Updater.parse(Data(json.utf8))
        check(release?.version == "0.2.0", "the v prefix is dropped from the tag", String(describing: release))
        check(release?.zipURL.absoluteString == "https://e/talkflow-0.2.0.zip", "the zip asset is chosen")
        check(Updater.parse(Data(#"{"tag_name":"v1.0.0","assets":[]}"#.utf8)) == nil, "a release with no zip is ignored")
        check(Updater.parse(Data(#"{"tag_name":"v1.0.0","prerelease":true,"assets":[{"name":"a.zip","browser_download_url":"https://e/a.zip"}]}"#.utf8)) == nil,
              "a prerelease is not offered")
        check(release?.sha256 == nil, "an API release without a digest has no checksum")
        let digested = Updater.parse(Data(#"{"tag_name":"v0.2.0","assets":[{"name":"talkflow-macos.zip","digest":"sha256:F24AF5EB6080C9E6667C30BB9B3BACC06C0C558543E08B2474037036706DF59A","browser_download_url":"https://e/t.zip"}]}"#.utf8))
        check(digested?.sha256 == "f24af5eb6080c9e6667c30bb9b3bacc06c0c558543e08b2474037036706df59a",
              "GitHub's asset digest is used as the checksum", String(describing: digested))
        runManifestCases()
    }

    /// talkflow-release.json (docs/releases.md), the first thing the update
    /// check reads.
    private static func runManifestCases() {
        let sha = String(repeating: "ab", count: 32)
        func manifest(version: String = "0.2.0", schema: String = "1", platforms: String) -> Updater.Manifest? {
            let json = #"{"schema":\#(schema),"version":"\#(version)","tag":"v\#(version)","published":"2026-10-05T12:00:00Z","notesUrl":"https://github.com/x/y/releases/tag/v\#(version)","notes":"","platforms":{\#(platforms)}}"#
            return Updater.parseManifest(Data(json.utf8))
        }
        let mac = #""macos":{"universal":{"update":{"name":"talkflow-macos.zip","url":"https://e/talkflow-macos.zip","sha256":"\#(sha)","size":123},"installer":{"name":"talkflow-macos.dmg","url":"https://e/talkflow-macos.dmg","sha256":"\#(sha)","size":456}}}"#
        // The real manifest keeps "windows" as an empty object (docs/releases.md).
        let rest = #""windows":{},"linux":{}"#

        let newer = manifest(platforms: mac + "," + rest)
        check(newer?.release?.version == "0.2.0", "manifest: the macOS update is read", String(describing: newer))
        check(newer?.release?.zipURL.absoluteString == "https://e/talkflow-macos.zip", "manifest: the update zip is chosen, not the dmg")
        check(newer?.release?.sha256 == sha, "manifest: the update's sha256 is kept for the download check")
        check(newer?.release?.pageURL?.absoluteString == "https://github.com/x/y/releases/tag/v0.2.0", "manifest: notesUrl is the release page")
        check(newer?.release.map { Updater.isNewer($0.version, than: "0.1.3") } == true, "manifest: a newer version is offered")

        let same = manifest(version: "0.1.3", platforms: mac)
        check(same?.release.map { Updater.isNewer($0.version, than: "0.1.3") } == false, "manifest: the same version is not offered")

        let noMac = manifest(platforms: #""macos":{},"windows":{},"linux":{"x64":{"update":{"name":"talkflow-linux-x64.AppImage","url":"https://e/l.AppImage","sha256":"\#(sha)","size":1}}}"#)
        check(noMac != nil && noMac?.release == nil, "manifest: no macOS entry means no update", String(describing: noMac))
        let installerOnly = manifest(platforms: #""macos":{"universal":{"installer":{"name":"talkflow-macos.dmg","url":"https://e/d.dmg","sha256":"\#(sha)","size":1}}}"#)
        check(installerOnly != nil && installerOnly?.release == nil, "manifest: a dmg alone is not an update")

        let unknown = manifest(platforms: mac + #","plan9":{"mips":{"update":{"url":"https://e/x"}}},"linux":{"riscv":{"update":{}}}"#)
        check(unknown?.release?.zipURL.absoluteString == "https://e/talkflow-macos.zip", "manifest: unknown platforms and arches are ignored")
        let otherArch = manifest(platforms: #""macos":{"arm64":{"update":{"name":"a.zip","url":"https://e/a.zip","sha256":"\#(sha)","size":1}}}"#)
        check(otherArch != nil && otherArch?.release == nil, "manifest: only the universal macOS build is used")

        check(Updater.parseManifest(Data("not json".utf8)) == nil, "manifest: bad JSON is rejected")
        check(Updater.parseManifest(Data("[1,2]".utf8)) == nil, "manifest: a JSON array is rejected")
        check(manifest(schema: "2", platforms: mac) == nil, "manifest: an unknown schema is rejected")
        let badSum = manifest(platforms: #""macos":{"universal":{"update":{"name":"z","url":"https://e/z.zip","sha256":"1234","size":1}}}"#)
        check(badSum != nil && badSum?.release == nil, "manifest: an entry without a full sha256 is not offered")
        let plainHTTP = manifest(platforms: #""macos":{"universal":{"update":{"name":"z","url":"http://e/z.zip","sha256":"\#(sha)","size":1}}}"#)
        check(plainHTTP != nil && plainHTTP?.release == nil, "manifest: an http (not https) update URL is not offered")

        // The download check: sha256("abc") is a published test vector.
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("talkflow-sha256-\(UUID().uuidString)")
        try? Data("abc".utf8).write(to: file)
        check(Updater.sha256Hex(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
              "the download's sha256 is computed correctly")
        try? FileManager.default.removeItem(at: file)
        check(Updater.sha256Hex(of: file) == nil, "a missing download has no sha256")

        // The requirement a release must satisfy to keep its own signature.
        var requirement: SecRequirement?
        check(SecRequirementCreateWithString(Updater.releaseRequirement as CFString, [], &requirement) == errSecSuccess,
              "release signing: the pinned requirement is valid")
        let releaseScript = (try? String(contentsOfFile: "release.sh", encoding: .utf8)) ?? ""
        check(releaseScript.isEmpty || releaseScript.contains("RELEASE_DR='\(Updater.releaseRequirement)'"),
              "release signing: release.sh pins the same requirement")
        check(!Updater.isReleaseSigned(URL(fileURLWithPath: NSTemporaryDirectory())), "release signing: unsigned code is not release signed")
    }

    private static func runCase(_ testCase: Case) {
        let stream = StreamCommit()
        // Stands in for the user's text field. Updated only through
        // FieldSync.edit, so what is measured is the real edit the app would
        // make, not a description of it.
        var screen = ""
        var liveDeletions = 0
        var lastShown = ""
        var shownLive: [String] = []

        report("case: \(testCase.name)")

        for (index, tick) in testCase.ticks.enumerated() {
            let rendered = Dictation.render(tick, leadingSpace: "", structure: false)
            guard let settled = stream.advance(rendered) else {
                report("     tick \(index) -> (nothing settled yet)")
                continue
            }

            check(settled.hasPrefix(lastShown),
                  "tick \(index) extends what was already on screen",
                  "was \(lastShown.debugDescription), now \(settled.debugDescription)")
            lastShown = settled

            let edit = FieldSync.edit(from: screen, to: settled)
            liveDeletions += edit.deleting
            screen = settled
            shownLive.append(settled)
            report("     tick \(index) [-\(edit.deleting) +\(edit.inserting.count)] screen=\(screen.debugDescription)")

            // The word whisper is still hearing is held back on purpose:
            // committing it is what makes the next tick want to take it back.
            let renderedWords = rendered.split(whereSeparator: { $0.isWhitespace }).count
            let shownWords = screen.split(whereSeparator: { $0.isWhitespace }).count
            check(shownWords < renderedWords,
                  "tick \(index) holds back the trailing word",
                  "showed \(shownWords) of \(renderedWords) words")
        }

        check(liveDeletions == 0,
              "nothing was deleted while speaking",
              "\(liveDeletions) characters deleted")

        for forbidden in testCase.neverShownLive {
            let leaked = shownLive.contains { containsWord(forbidden, in: $0) }
            check(!leaked, "\"\(forbidden)\" never reached the screen while speaking")
        }

        // Release: one pass, and the only one allowed to delete.
        let final = Dictation.render(testCase.onRelease, leadingSpace: "", structure: true)
        let closing = FieldSync.edit(from: screen, to: final)
        screen = final
        report("     release [-\(closing.deleting) +\(closing.inserting.count)] screen=\(screen.debugDescription)")
        check(screen == final, "the field ends up as the final transcript")
    }

    /// Whole-word containment - "water" inside "waterbed" is not the word
    /// leaking, and the emoji case would otherwise fail on its own final text.
    private static func containsWord(_ word: String, in text: String) -> Bool {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .contains { $0.lowercased() == word.lowercased() }
    }

    /// The install counter (docs/telemetry.md), with a fake network and a
    /// throwaway defaults domain: nothing is sent and the real flag is untouched.
    private static func runInstallCounterCases() {
        report("case: the install counter sends one empty POST, once, and only from a release build")
        let url = URL(string: "https://counter.invalid/api/install")!
        let suite = "talkflow-installcounter-selftest-\(ProcessInfo.processInfo.processIdentifier)"
        guard let defaults = UserDefaults(suiteName: suite) else { check(false, "a scratch defaults domain"); return }
        defer { defaults.removePersistentDomain(forName: suite) }

        var sent: [URLRequest] = []
        var answer: Int? = 204
        let fake: InstallCounter.Transport = { request, finish in
            sent.append(request)
            finish(answer)
        }
        func run() -> Bool {
            let counted = defaults.bool(forKey: InstallCounter.countedKey)
            guard InstallCounter.shouldSend(url: url, counted: counted, arguments: ["talkflowd"], environment: [:]) else { return false }
            InstallCounter.send(to: url, defaults: defaults, transport: fake)
            return true
        }

        check(InstallCounter.url(from: nil) == nil, "no baked-in URL -> nothing to send to")
        check(InstallCounter.url(from: "") == nil && InstallCounter.url(from: "  ") == nil, "an empty URL (an unset TALKFLOW_TELEMETRY_URL) -> nothing to send to")
        check(InstallCounter.url(from: "http://counter.invalid/api/install") == nil, "a plain-http URL is refused")
        check(InstallCounter.url(from: "https://counter.invalid/api/install") == url, "an https URL is used as given")
        check(!InstallCounter.shouldSend(url: nil, counted: false, arguments: ["talkflowd"], environment: [:]),
              "a build without the URL never sends")
        // Source builds have none; a release.sh build has one. Either is fine here.
        report("note: this build \(InstallCounter.configuredURL == nil ? "has no install counter URL, so it never sends" : "has an install counter URL baked in")")
        check(Bundle.main.object(forInfoDictionaryKey: InstallCounter.infoKey) == nil || InstallCounter.configuredURL != nil,
              "a baked-in URL, if any, is a usable https URL")

        let request = InstallCounter.request(for: url)
        check(request.httpMethod == "POST" && request.url == url, "the request is a POST to the URL")
        check(request.httpBody == nil && request.httpBodyStream == nil, "the request has no body")
        check((request.allHTTPHeaderFields ?? [:]).isEmpty, "the request sets no headers of its own",
              "\(request.allHTTPHeaderFields ?? [:])")
        check(!request.httpShouldHandleCookies, "the request sends no cookies")

        answer = 204
        check(run(), "a fresh install sends")
        check(sent.count == 1, "exactly one request")
        check(defaults.bool(forKey: InstallCounter.countedKey), "a 2xx answer marks the install counted")
        check(!run() && sent.count == 1, "once counted, later launches send nothing")

        defaults.removeObject(forKey: InstallCounter.countedKey)
        sent = []
        for (status, label) in [(500, "a 500"), (429, "a 429 (rate limited)"), (301, "a redirect"), (nil, "a timeout or no connection")] as [(Int?, String)] {
            answer = status
            _ = run()
            check(!defaults.bool(forKey: InstallCounter.countedKey), "\(label) leaves the install uncounted")
        }
        check(sent.count == 4, "each failed launch tried once", "\(sent.count) requests")
        answer = 200
        check(run() && defaults.bool(forKey: InstallCounter.countedKey), "after failures, the next launch retries and a 2xx counts")
        check(sent.count == 5, "the retry was one more request", "\(sent.count) requests")

        for flag in InstallCounter.selfTestArguments.sorted() {
            check(!InstallCounter.shouldSend(url: url, counted: false, arguments: ["talkflowd", flag], environment: [:]),
                  "never sends in \(flag)")
        }
        check(!InstallCounter.shouldSend(url: url, counted: false, arguments: ["talkflowd"], environment: ["CI": "true"]),
              "never sends under CI")
        check(!InstallCounter.shouldSend(url: url, counted: false, arguments: ["talkflowd"], environment: ["TALKFLOW_DATA_DIR": "/tmp/x"]),
              "never sends with a test data folder")
        check(InstallCounter.shouldSend(url: url, counted: false, arguments: ["talkflowd", "--onboarding"], environment: [:]),
              "opening setup (--onboarding) is a real launch and may send")
        check(!UserData.settingKeys.contains(InstallCounter.countedKey), "the flag is not in the settings backup")
    }

    /// The pill, caption and notice must show over a full-screen app's Space.
    private static func runOverlayCases() {
        let b = OverlayController.overlayBehavior
        check(b.contains(.canJoinAllSpaces) && b.contains(.fullScreenAuxiliary), "overlay panels join all Spaces and full screen")
        check(!b.contains(.moveToActiveSpace), "overlay panels do not move to the active Space")
        check(OverlayController.overlayLevel.rawValue >= NSWindow.Level.statusBar.rawValue, "overlay panels sit at or above the status bar level")

        // The pill never takes the focus.
        check(OverlayController.overlayStyle.contains(.nonactivatingPanel) && !OverlayController.overlayStyle.contains(.titled),
              "overlay panels are borderless and never activate talkflow")

        // A hidden pill is always rebuilt at show: a fresh panel joins every current Space.
        check(OverlayController.needsFreshPanel(exists: false, visible: false, onActiveSpace: false), "the first show builds the pill")
        check(OverlayController.needsFreshPanel(exists: true, visible: false, onActiveSpace: true), "a hidden pill is rebuilt at the next show")
        check(OverlayController.needsFreshPanel(exists: true, visible: true, onActiveSpace: false), "a pill off the active Space is rebuilt")
        check(!OverlayController.needsFreshPanel(exists: true, visible: true, onActiveSpace: true), "a pill already on screen is kept")

        // Screen choice. AppKit frames, primary first; window bounds in window-server coordinates.
        let builtIn = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let right = CGRect(x: 1470, y: 0, width: 2560, height: 1440)       // CG: 1470, -484
        let above = CGRect(x: 0, y: 956, width: 1920, height: 1080)        // CG: 0, -1080
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)       // CG: -1920, -124
        let mid = CGPoint(x: 700, y: 400)
        let pick = OverlayController.pickScreen
        check(pick([], nil, mid, nil) == nil, "no screens, no choice")
        check(pick([builtIn], CGRect(x: 0, y: 0, width: 1470, height: 956), mid, 0) == 0, "one display: a full-screen window picks it")
        check(pick([builtIn, right], CGRect(x: 1470, y: -484, width: 2560, height: 1440), mid, 0) == 1,
              "a full-screen window on the external display picks it")
        check(pick([builtIn, right], CGRect(x: 1000, y: 100, width: 800, height: 600), CGPoint(x: 3000, y: 700), 1) == 0,
              "a window across two displays picks the one holding more of it")
        check(pick([builtIn, right], CGRect(x: 1300, y: 100, width: 800, height: 600), mid, 0) == 1,
              "more of the window on the external display picks it")
        check(pick([builtIn, above], CGRect(x: 100, y: -900, width: 800, height: 600), mid, 0) == 1,
              "a display above the primary is matched through the flipped y axis")
        check(pick([builtIn, left], CGRect(x: -1800, y: 0, width: 800, height: 600), mid, 0) == 1,
              "a display left of the primary (negative x) is matched")
        check(pick([builtIn, right], nil, CGPoint(x: 2000, y: 700), 0) == 1, "no front window: the screen under the mouse")
        check(pick([builtIn], CGRect(x: 1470, y: -484, width: 2560, height: 1440), mid, 0) == 0,
              "a window left on a removed display falls back to the mouse")
        check(pick([builtIn], CGRect(x: 1470, y: -484, width: 2560, height: 1440), CGPoint(x: 2000, y: 700), nil) == 0,
              "window and mouse both on a removed display fall back to the first screen")
        check(pick([builtIn, right], nil, CGPoint(x: -500, y: -500), 1) == 1, "nothing matches: the main screen")
        check(pick([builtIn, right], nil, CGPoint(x: -500, y: -500), 7) == 0, "a main index that is gone falls back to the first screen")

        // Placement: bottom-center of the chosen screen, never a frame left from an earlier layout.
        let pf = OverlayController.pillFrame(on: builtIn, width: 150, height: 40, bottomOffset: 70)
        check(pf == CGRect(x: 660, y: 70, width: 150, height: 40), "the pill sits bottom-center, 70 pt up", "\(pf)")
        let pfRight = OverlayController.pillFrame(on: right, width: 150, height: 40, bottomOffset: 70)
        check(pfRight == CGRect(x: 2675, y: 70, width: 150, height: 40) && right.contains(pfRight), "on the external display it sits inside it", "\(pfRight)")
        if let i = pick([builtIn], CGRect(x: 1470, y: -484, width: 2560, height: 1440), CGPoint(x: 2000, y: 700), nil) {
            let after = OverlayController.pillFrame(on: [builtIn][i], width: 150, height: 40, bottomOffset: 70)
            check(builtIn.contains(after), "after the external display is removed the pill lands on a display that exists")
        } else {
            check(false, "after the external display is removed the pill lands on a display that exists", "no screen picked")
        }

        // Full-screen detection for the log line (window-server coordinates).
        let cgBuiltIn = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let cgRight = CGRect(x: 1470, y: -484, width: 2560, height: 1440)
        check(OverlayController.isFullScreen(window: cgBuiltIn, displays: [cgBuiltIn]), "a window covering the display is full screen")
        check(!OverlayController.isFullScreen(window: CGRect(x: 0, y: 33, width: 1470, height: 871), displays: [cgBuiltIn]),
              "a zoomed window under the menu bar is not full screen")
        check(OverlayController.isFullScreen(window: cgRight, displays: [cgBuiltIn, cgRight]), "full screen on the external display")
        check(OverlayController.isFullScreen(window: CGRect(x: 0.5, y: 0, width: 1470, height: 956), displays: [cgBuiltIn]), "half a point off still counts")
        check(!OverlayController.isFullScreen(window: cgBuiltIn, displays: []), "no displays, not full screen")
        let belowCamera = CGRect(x: 0, y: 33, width: 1470, height: 923)
        check(OverlayController.isFullScreen(window: belowCamera, displays: [cgBuiltIn], topInsets: [33]),
              "a full-screen window below the camera housing counts")
        check(!OverlayController.isFullScreen(window: belowCamera, displays: [cgBuiltIn], topInsets: [0]),
              "the same window on a display without a housing does not")

        // The log line: one line, the values needed to diagnose, no text.
        let line = OverlayController.showReport(.init(
            reason: "show", rebuilt: true, policy: .accessory, appActive: false, panelClass: "NSPanel",
            style: OverlayController.overlayStyle, level: OverlayController.overlayLevel.rawValue,
            behavior: OverlayController.overlayBehavior, hidesOnDeactivate: false, screenIndex: 0,
            screens: [builtIn, right], frame: pf, frontFullScreen: true, visible: true, onActiveSpace: true,
            occlusionVisible: true, cgOnscreen: true))
        let wanted = ["talkflowd: pill shown:", "policy=accessory", "style=borderless,nonactivating", "level=25",
                      "behavior=canJoinAllSpaces,stationary,ignoresCycle,fullScreenAuxiliary", "hidesOnDeactivate=no",
                      "screen=0", "screens=[0,0 1470x956; 1470,0 2560x1440]", "frame=660,70 150x40",
                      "frontFullScreen=yes", "onActiveSpace=yes", "occlusionVisible=yes", "cgOnscreen=yes", "rebuilt=yes"]
        let missing = wanted.filter { !line.contains($0) }
        check(missing.isEmpty && !line.contains("\n"), "the pill log line carries every diagnostic value on one line", missing.joined(separator: " | "))
        check(OverlayController.showReport(.init(
            reason: "show", rebuilt: false, policy: .regular, appActive: true, panelClass: "NSPanel",
            style: OverlayController.overlayStyle, level: 25, behavior: [], hidesOnDeactivate: true, screenIndex: nil,
            screens: [], frame: .zero, frontFullScreen: false, visible: false, onActiveSpace: false,
            occlusionVisible: false, cgOnscreen: false)).contains("policy=regular active=yes"),
              "the log line names the regular policy")
    }

    /// The Home page's year calendar (ActivityGrid.swift): 12 month blocks
    /// ending this month, sized to the card, and the levels rule.
    private static func runActivityGridCases() {
        report("case: the year calendar shows 12 months, lays blocks out to the width and keeps the levels rule")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.firstWeekday = 1
        // Saturday 28 Nov 2026, midday UTC.
        let today = Date(timeIntervalSince1970: 1_795_867_200)
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d)) ?? Date.distantPast
        }

        let months = ActivityGrid.months(today: today, calendar: cal)
        check(months.count == 12, "12 months", "\(months.count)")
        check(months.first == date(2025, 12, 1) && months.last == date(2026, 11, 1), "the months run 2025-12 to 2026-11",
              "\(String(describing: months.first)) \(String(describing: months.last))")
        check(ActivityGrid.dayCount(today: today, calendar: cal) == 363, "data days for 28 Nov 2026 is 363",
              "\(ActivityGrid.dayCount(today: today, calendar: cal))")

        func near(_ got: (perRow: Int, cell: CGFloat), _ perRow: Int, _ cell: CGFloat) -> Bool {
            got.perRow == perRow && abs(got.cell - cell) <= 0.05
        }
        check(near(ActivityGrid.blocksPerRow(width: 840), 4, 24.13), "width 840: 4 per row, cell 24.13", "\(ActivityGrid.blocksPerRow(width: 840))")
        check(near(ActivityGrid.blocksPerRow(width: 552), 3, 21.12), "width 552: 3 per row, cell 21.12", "\(ActivityGrid.blocksPerRow(width: 552))")
        check(near(ActivityGrid.blocksPerRow(width: 300), 2, 17.33), "width 300: 2 per row, cell 17.33", "\(ActivityGrid.blocksPerRow(width: 300))")
        check(near(ActivityGrid.blocksPerRow(width: 200), 2, 11.14), "width 200: 2 per row, cell 11.14", "\(ActivityGrid.blocksPerRow(width: 200))")
        check(near(ActivityGrid.blocksPerRow(width: 2000), 4, 26), "width 2000: 4 per row, cell clamps to 26", "\(ActivityGrid.blocksPerRow(width: 2000))")

        // A block: 42 slots, the month's days in order from the right weekday, none missing.
        for (name, first) in [("Sunday", 1), ("Monday", 2)] {
            var c = cal
            c.firstWeekday = first
            let slots = ActivityGrid.slots(month: date(2026, 11, 1), calendar: c)
            let days = slots.compactMap { $0 }
            let lead = slots.firstIndex { $0 != nil } ?? -1
            check(slots.count == 42 && days.count == 30, "\(name) start: Nov 2026 has 42 slots holding 30 days", "\(slots.count) \(days.count)")
            // 1 Nov 2026 is a Sunday.
            check(lead == (first == 1 ? 0 : 6), "\(name) start: 1 Nov lands in column \(first == 1 ? 0 : 6)", "\(lead)")
            check(days.first == date(2026, 11, 1) && days.last == date(2026, 11, 30), "\(name) start: first and last day")
        }
        check(ActivityGrid.slots(month: date(2028, 2, 1), calendar: cal).compactMap { $0 }.count == 29, "Feb 2028 has 29 days")

        // Height: rows of blocks, a gap between them.
        let wide = ActivityGrid.blocksPerRow(width: 840)
        let rows3 = 3 * ActivityGrid.blockHeight(cell: wide.cell) + 2 * ActivityGrid.blockGap
        check(abs(ActivityGrid.height(width: 840) - rows3) < 0.01, "840 wide: three rows of blocks", "\(ActivityGrid.height(width: 840))")
        let side = ActivityGrid.cardPadding * 2 + AppMetrics.pageSide * 2
        let narrowest = AppMetrics.minSize.width - AppMetrics.sidebarWidth - side
        let small = ActivityGrid.blocksPerRow(width: narrowest)
        check(small.cell >= ActivityGrid.minCell, "minimum window: cell at least the minimum", "\(small)")
        let used = CGFloat(small.perRow) * ActivityGrid.blockWidth(cell: small.cell) + CGFloat(small.perRow - 1) * ActivityGrid.blockGap
        check(used <= narrowest + 0.01, "minimum window: the blocks fit the card", "\(used) > \(narrowest)")

        // The levels rule, as the old grid had it.
        let year = months.flatMap { ActivityGrid.slots(month: $0, calendar: cal) }.compactMap { $0 }.filter { $0 <= cal.startOfDay(for: today) }
        check(year.count == 363, "every day up to today is shown", "\(year.count)")
        let empty = ActivityGrid.levels(days: year, words: [:])
        check(empty.count == year.count && empty.allSatisfy { $0 == 0 }, "new user: every day is level 0")
        let end = cal.startOfDay(for: today)
        let firstDay = ActivityGrid.levels(days: year, words: [end: 40])
        check(firstDay.last == 4 && firstDay.dropLast().allSatisfy { $0 == 0 },
              "first day of use: today is the top level, every day before it level 0")
        check(ActivityGrid.level(words: 1, peak: 100) == 1 && ActivityGrid.level(words: 51, peak: 100) == 3,
              "levels keep their old steps relative to the busiest day")
        check(ActivityGrid.levelOpacity == [0.35, 0.55, 0.78, 1.0], "four brand steps above the empty level")
    }

    /// The words Home says (HomeInsights.swift): usual day, ratio, milestone.
    private static func runHomeInsightsCases() {
        report("case: Home insights - usual day, ratio and milestone")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let today = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 12)) ?? Date()
        func day(_ ago: Int) -> Date { cal.date(byAdding: .day, value: -ago, to: today) ?? today }
        func usual(_ words: [Int], todayWords: Int = 0, extra: [(Int, Int)] = []) -> Int? {
            var days: [(date: Date, words: Int)] = words.enumerated().map { (day($0.offset + 1), $0.element) }
            days.append((today, todayWords))
            for (ago, w) in extra { days.append((day(ago), w)) }
            return HomeInsights.usual(days: days, today: today, calendar: cal)
        }
        check(usual([0, 0, 100, 200, 300]) == 200, "usual: median of the nonzero days, odd count", "\(String(describing: usual([0, 0, 100, 200, 300])))")
        check(usual([100, 200, 300, 400]) == 250, "usual: even count averages the middle two", "\(String(describing: usual([100, 200, 300, 400])))")
        check(usual([0, 0, 100, 200]) == nil, "usual: only 2 nonzero days is nil")
        check(usual([10, 20, 30], todayWords: 5000) == 20, "usual: today is ignored", "\(String(describing: usual([10, 20, 30], todayWords: 5000)))")
        check(usual([100, 200], extra: [(31, 900)]) == nil, "usual: a day 31 days back is ignored")
        check(usual([100, 200], extra: [(30, 300)]) == 200, "usual: a day 30 days back counts")

        check(HomeInsights.todayRatio(today: 50, usual: 200) == 0.25, "ratio 50 of 200")
        check(HomeInsights.todayRatio(today: 300, usual: 200) == 1.5, "ratio 300 of 200 is not capped")
        check(HomeInsights.todayRatio(today: 10, usual: nil) == nil, "ratio with no usual is nil")
        check(HomeInsights.todayRatio(today: 10, usual: 0) == nil, "ratio with usual 0 is nil")

        check(HomeInsights.milestone(total: 0, day: 3) == nil, "milestone: total 0 is nil")
        let big = ["11,493 words to 125,000.", "That's about 1.3 novels.", "About 227 pages, typed for you."]
        check(HomeInsights.milestone(total: 113_507, day: 0) == big[0], "milestone 113,507 day 0", "\(String(describing: HomeInsights.milestone(total: 113_507, day: 0)))")
        check(HomeInsights.milestone(total: 113_507, day: 1) == big[1], "milestone 113,507 day 1", "\(String(describing: HomeInsights.milestone(total: 113_507, day: 1)))")
        check(HomeInsights.milestone(total: 113_507, day: 5) == big[2], "milestone 113,507 day 5", "\(String(describing: HomeInsights.milestone(total: 113_507, day: 5)))")
        check(HomeInsights.milestone(total: 900, day: 0) == "100 words to 1,000." && HomeInsights.milestone(total: 900, day: 1) == "About 2 pages, typed for you.",
              "milestone 900: two lines")
        check(HomeInsights.milestone(total: 90_000, day: 1) == "That's about 1 novel." && HomeInsights.milestone(total: 90_000, day: 0) == "10,000 words to 100,000.",
              "milestone 90,000: one novel")
        check(HomeInsights.milestone(total: 400, day: 0) == "600 words to 1,000." && HomeInsights.milestone(total: 400, day: 7) == "600 words to 1,000.",
              "milestone 400: only the next round number")
    }

    private static func check(_ condition: Bool, _ label: String, _ detail: String = "") {
        report((condition ? "ok   " : "FAIL ") + label + (condition || detail.isEmpty ? "" : " -> " + detail))
        if !condition { failures += 1 }
    }

    private static let logURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("talkflow-streamtest.log")

    /// stdout goes to the app log; also written next to the other self-test
    /// results so the caller can read it directly.
    private static func report(_ line: String) {
        print("talkflowd: [streamtest] \(line)")
        let url = logURL
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
