import Foundation

// Self-test checks for the one-time GitHub star notification rule, run from `--streamtest`. Pure.

enum StarNoticeChecks {
    static func run(_ check: (Bool, String, String) -> Void) {
        let cases: [(Int, Int, Bool, Bool)] = [
            (19, 3, false, false),
            (20, 3, false, true),
            (20, 2, false, false),
            (50, 10, true, false),
            (20, 3, true, false),
        ]
        for (sessions, days, asked, want) in cases {
            let got = StarNotice.shouldAsk(totalSessions: sessions, daysUsed: days, alreadyAsked: asked)
            check(got == want, "star notice: shouldAsk \(sessions),\(days),\(asked)", "\(got)")
        }
    }
}
