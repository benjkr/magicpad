/// A window as macOS lists it for everyone, which is the only list that also has those in other spaces. It doesn't say what kind of window
/// it is, and has many that nobody ever sees.
public struct ListedWindow: Equatable, Sendable {
    public let id: UInt32
    /// Empty if MagicPad may not record the screen.
    public let title: String
    public let width, height: Double

    public init(id: UInt32, title: String, width: Double, height: Double) {
        (self.id, self.title, self.width, self.height) = (id, title, width, height)
    }

    /// Whether the user can go to it, and it is in a space that isn't shown now. `spaces` are those it is in, and `shown` the ones on all screens.
    public func isElsewhere(in spaces: [UInt64], shown: Set<UInt64>) -> Bool {
        // Windows that nobody sees are in no space. One in a space that is shown would be there, or the app has put it away.
        guard !spaces.isEmpty, shown.isDisjoint(with: spaces) else { return false }
        // In full screen, toolbars and the like are windows too. They have no title.
        return title.isEmpty ? width >= 300 && height >= 200 : width >= 100 && height >= 100
    }
}
