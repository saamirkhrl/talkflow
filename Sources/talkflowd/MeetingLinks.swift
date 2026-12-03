import Foundation

/// Finds the video-call link in a calendar event: Google Meet, Zoom, Microsoft Teams, Webex, Whereby or
/// Around. Pure, so `--calendartest` checks it on plain strings.
enum MeetingLinks {
    struct Link: Equatable {
        let url: URL
        /// "Google Meet", "Zoom", ...
        let service: String
    }

    /// Most specific first. Each pattern matches the whole link, up to the first character a link never holds.
    private static let services: [(name: String, pattern: String)] = [
        ("Google Meet", #"https://meet\.google\.com/[a-z]{3,4}-[a-z]{3,4}-[a-z]{3,4}[^\s<>"')\]]*"#),
        ("Zoom", #"https://(?:[a-z0-9-]+\.)?zoom(?:gov)?\.us/(?:j|my|w|s)/[^\s<>"')\]]+"#),
        ("Microsoft Teams", #"https://teams\.(?:microsoft|live)\.com/(?:l/meetup-join|meet)/[^\s<>"')\]]+"#),
        ("Webex", #"https://[a-z0-9-]+\.webex\.com/(?:meet|join|[a-z0-9-]+/j\.php)[^\s<>"')\]]*"#),
        ("Whereby", #"https://whereby\.com/[^\s<>"')\]]+"#),
        ("Around", #"https://(?:meet\.)?around\.co/r/[^\s<>"')\]]+"#),
    ]

    /// The first call link in the event's own URL, then its location, then its notes, so a link the
    /// organiser put in the event's dedicated field wins over one pasted into the description.
    static func find(url: URL?, location: String?, notes: String?) -> Link? {
        for text in [url?.absoluteString, location, notes].compactMap({ $0 }) {
            if let link = first(in: text) { return link }
        }
        return nil
    }

    static func first(in text: String) -> Link? {
        // Outlook and Google wrap links in angle brackets and HTML; matching inside the raw text handles both.
        var best: (offset: Int, link: Link)?
        for (name, pattern) in services {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text) else { continue }
            var raw = String(text[range])
            // A sentence's full stop or comma is not part of the link.
            while let last = raw.last, ".,;:!?".contains(last) { raw.removeLast() }
            raw = raw.replacingOccurrences(of: "&amp;", with: "&")
            guard let url = URL(string: raw), url.scheme == "https" else { continue }
            if best == nil || match.range.location < best!.offset {
                best = (match.range.location, Link(url: url, service: name))
            }
        }
        return best?.link
    }
}
