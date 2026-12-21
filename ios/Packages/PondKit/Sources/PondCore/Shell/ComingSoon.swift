import Foundation

/// A mini app this build names and does not have yet: it has a tile in the switcher and a
/// screen that says what is coming, and nothing else. It keeps no file, writes no record and
/// plans no notification, so the mini app that replaces it starts in a space it never touched.
///
/// It lives in `PondCore` and not in the mini app's own Core target because the app target
/// does not link those targets until their views arrive, and because it is logic: the tests
/// that hold it to "never a badge, never a record" run on Linux with the others.
@MainActor
public final class ComingSoonModel: MiniAppModel {
    public init() {}

    /// Never a badge: a badge means "your move", and there is no move to make.
    public var summary: MiniAppSummary { MiniAppSummary() }
}

public enum ComingSoon {
    /// The descriptor of a mini app that is still to come, under the id, name and glyph the
    /// real one will have, so the couple's order and the tile do not change when it arrives.
    public static func descriptor(id: MiniAppID, title: String, symbol: String) -> MiniAppDescriptor<ComingSoonModel> {
        MiniAppDescriptor(id: id, title: title, symbol: symbol) { _ in ComingSoonModel() }
    }
}
