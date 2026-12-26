/// What a window is called where it is already clear which app it belongs to.
public enum WindowTitle {
    /// Many apps put their own name behind it, like "News - Google Chrome". There it only takes up room. A profile after
    /// that stays.
    public static func short(_ title: String, app: String) -> String {
        var short = title
        for dash in ["-", "–", "—"] where !app.isEmpty {
            let name = Array(" \(dash) \(app)"), all = Array(short)
            guard all.count > name.count else { continue }
            for start in stride(from: all.count - name.count, to: 0, by: -1) where Array(all[start..<start + name.count]) == name {
                let rest = all[(start + name.count)...]
                // Not in the middle of a word.
                if rest.first.map({ $0 == " " }) ?? true { short = String(all[..<start] + rest) }
                break
            }
        }
        return short.isEmpty ? app : short
    }
}
