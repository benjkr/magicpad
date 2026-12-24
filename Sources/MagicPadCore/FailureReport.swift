import Foundation

/// What a coding agent needs to find out why an update failed on a user's Mac, as one text to paste.
/// The agent already has this repo, so it only says what can't be found there.
public struct FailureReport: Sendable {
    /// A log this long is still easy to paste. Of a longer one the middle is left out: the first
    /// error is near the start, and the reason it stopped is at the end.
    static let longestLog = 100_000

    public var installed: String?
    /// Nil if it failed before a newer version was found.
    public var new: String?
    public var step: String
    public var error: String
    public var date: Date
    /// Names and values, in the order to show them.
    public var system: [(name: String, value: String)]
    public var log: String?
    /// Left out of the text, because it has the user's name in it.
    public var home: String

    public init(
        installed: String?, new: String?, step: String, error: String, date: Date,
        system: [(name: String, value: String)], log: String?, home: String
    ) {
        self.installed = installed
        self.new = new
        self.step = step
        self.error = error
        self.date = date
        self.system = system
        self.log = log
        self.home = home
    }

    public var text: String {
        let facts = system.map { fact in
            let lines = fact.value.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            return "- \(fact.name): \(lines.isEmpty ? "unknown" : lines.joined(separator: "; "))"
        }
        let paths = new.map { " Paths under `MagicPad-update/` in the log are this repo at tag `v\($0)`." } ?? ""
        let text = """
            Updating MagicPad failed on a user's Mac. Find the cause and fix it in this repo.

            Copy for Agent collected everything below on that Mac. Its macOS, Swift and SDK may be newer or older \
            than the ones the release was tested with, so reproduce the error before you fix it.\(paths)

            ## The update

            - Installed version: \(installed ?? "unknown")
            - Version it tried to install: \(new ?? "none found yet")
            - Failed during: \(step)
            - Message shown: \(error)
            - Time: \(ISO8601DateFormatter().string(from: date))

            ## The Mac

            \(facts.joined(separator: "\n"))

            ## The log

            \(shownLog)

            """
        return home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
    }

    private var shownLog: String {
        guard let log = log?.trimmingCharacters(in: .whitespacesAndNewlines), !log.isEmpty else {
            return "There is none: it failed before anything was built."
        }
        var shown = log
        if log.count > Self.longestLog {
            let half = Self.longestLog / 2
            shown = "\(log.prefix(half))\n\n[\(log.count - 2 * half) characters left out]\n\n\(log.suffix(half))"
        }
        return "~~~~\n\(shown)\n~~~~"
    }
}
