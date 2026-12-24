import Foundation

/// What a coding agent needs to find out why an update failed on somebody's Mac, as one text to
/// paste.
public struct FailureReport: Sendable {
    /// A log this long is still easy to paste. Of a longer one the middle is left out: the first
    /// error is near the start, and the reason it stopped is at the end.
    static let longestLog = 100_000

    public var repository: String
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
        repository: String, installed: String?, new: String?, step: String, error: String, date: Date,
        system: [(name: String, value: String)], log: String?, home: String
    ) {
        self.repository = repository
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
        let source = new.map { "\n- Source of the new version: https://github.com/\(repository)/tree/v\($0)" } ?? ""
        let text = """
            MagicPad couldn't update itself on my Mac. Find out why, and fix it.

            MagicPad is a Mac menu bar app. To update, it downloads the source of the newest release from GitHub and \
            builds it on the user's own Mac with `build-run.sh --install`, using Apple's command line tools. \
            That failed here. Everything below comes from the Mac where it happened.

            - Work in the repository https://github.com/\(repository) and read its AGENTS.md first.
            - Compare this Mac with the one the release was tested on, above all the versions of macOS, Swift and the SDK.
            - Reproduce the error before you fix it, and check that the fix solves it.
            - Say what you could not test on a Mac like this one.

            ## The update

            - Installed version: \(installed ?? "unknown")
            - Version it tried to install: \(new ?? "none found yet")\(source)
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
