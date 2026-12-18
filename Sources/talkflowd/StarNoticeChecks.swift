import Foundation

// Self-test checks for the one-time GitHub star notification rule, run from `--streamtest`. Pure.

enum StarNoticeChecks {
    static func run(_ check: (Bool, String, String) -> Void) {
        let cases: [(Int, Bool, Bool)] = [
            (9, false, false),
            (10, false, true),
            (50, true, false),
            (10, true, false),
        ]
        for (sessions, asked, want) in cases {
            let got = StarNotice.shouldAsk(totalSessions: sessions, alreadyAsked: asked)
            check(got == want, "star notice: shouldAsk \(sessions),\(asked)", "\(got)")
        }
    }
}
