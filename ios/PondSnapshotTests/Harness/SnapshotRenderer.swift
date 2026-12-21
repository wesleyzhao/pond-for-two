import SwiftUI
import UIKit

/// How one picture is taken.
struct SnapshotOptions {
    /// The window in points. 393 x 852 is an iPhone 16.
    var size = CGSize(width: 393, height: 852)
    /// Pixels per point in the PNG.
    var scale: CGFloat = 2
    /// What the window tells its views to keep clear, as an iPhone 16 does for the status bar
    /// and the home indicator. The harness draws nothing there: the status bar's strip is empty.
    var safeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    var colorScheme: ColorScheme = .light
    /// The reader's text size. The view gets it, but on "My Mac (Designed for iPad)" nothing
    /// grows: there neither SwiftUI's text styles nor UIFontMetrics follow it (15 points stay
    /// 15 at an accessibility size). So no registered case uses it yet.
    var dynamicTypeSize: DynamicTypeSize = .large
    /// The wait after the view is mounted, and again before the first take.
    var settle: Duration = .milliseconds(700)
    /// After the last wait the picture is taken again and again until three in a row are the
    /// same, for at most this long. Covers what arrives late: a sheet coming up, map tiles.
    var patience: Duration = .seconds(6)
}

enum SnapshotError: Error, CustomStringConvertible {
    case noWindowScene
    case blank(String)
    case noTextField
    case noScrollView
    case rowNotReached(String)
    case missing(String)

    var description: String {
        switch self {
        case .noWindowScene:
            return "the host app has no window scene to put a window in"
        case .blank(let name):
            return "\(name): every pixel has the same colour, so nothing was drawn"
        case .noTextField:
            return "no text field is on screen"
        case .noScrollView:
            return "nothing on screen scrolls"
        case .rowNotReached(let id):
            return "the list did not move to the row \"\(id)\""
        case .missing(let what):
            return "the demo has no \(what)"
        }
    }
}

/// Turns a SwiftUI view into `<name>.png`.
@MainActor
enum SnapshotRenderer {
    /// Where the pictures go: `Documents/snapshots` of the app that hosts the tests. Announced
    /// once per launch on a line that scripts look for: `POND_SNAPSHOT_DIR=<directory>`.
    static let directory: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let line = "POND_SNAPSHOT_DIR=\(directory.path)"
        print(line)
        fflush(stdout)
        NSLog("%@", line)
        return directory
    }()

    /// Removes every file of an earlier run. The first test of a run calls it. It is not done
    /// at launch: after a crash xcodebuild starts the app again for the remaining tests, and
    /// the pictures already taken have to stay.
    static func emptyDirectory() {
        let directory = self.directory
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Mounts `view` in a phone-sized window, waits, runs `prepare` (typing, scrolling, or
    /// changes to the state the view reads), waits until the picture stops changing, and
    /// writes it. Throws when nothing was drawn.
    @discardableResult
    static func render<Content: View>(
        _ view: Content,
        name: String,
        options: SnapshotOptions = SnapshotOptions(),
        prepare: (@MainActor (SnapshotStage) async throws -> Void)? = nil
    ) async throws -> URL {
        let stage = try await mount(view, options: options)
        defer { stage.close() }
        try await prepare?(stage)
        return try await write(stage, name: name)
    }

    /// The first half of `render`: the view in its window, after the settle time.
    static func mount<Content: View>(_ view: Content, options: SnapshotOptions = SnapshotOptions()) async throws -> SnapshotStage {
        _ = directory
        let stage = try await SnapshotStage(AnyView(view), options: options)
        try await Task.sleep(for: options.settle)
        return stage
    }

    /// The second half: waits until the picture stops changing and writes `<name>.png`.
    @discardableResult
    static func write(_ stage: SnapshotStage, name: String) async throws -> URL {
        let taken = try await stage.settledPicture()
        guard !taken.image.isOneColor else { throw SnapshotError.blank(name) }
        let file = directory.appendingPathComponent(name + ".png")
        try taken.png.write(to: file, options: .atomic)
        // A picture that never stopped changing is still written; the log says which ones.
        NSLog("%@", "POND_SNAPSHOT \(name).png \(taken.settled ? "settled" : "still changing")")
        return file
    }

    /// The PNG files in the directory, without the extension.
    static func writtenNames() -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) })
    }
}

/// A window that reports a phone's safe area wherever it is shown.
final class PhoneWindow: UIWindow {
    var phoneSafeArea = UIEdgeInsets.zero

    override var safeAreaInsets: UIEdgeInsets { phoneSafeArea }
}

/// The window a view is mounted in while its picture is taken, and the few ways to act on
/// what is in it.
@MainActor
final class SnapshotStage {
    let options: SnapshotOptions
    let window: PhoneWindow
    private let host: UIHostingController<AnyView>

    init(_ view: AnyView, options: SnapshotOptions) async throws {
        self.options = options
        let scene = try await SnapshotStage.windowScene()
        let window = PhoneWindow(windowScene: scene)
        window.phoneSafeArea = options.safeArea
        window.frame = CGRect(origin: .zero, size: options.size)
        // The Mac runs the app as an iPad app; these make the window a phone's.
        window.traitOverrides.horizontalSizeClass = .compact
        window.traitOverrides.verticalSizeClass = .regular
        window.traitOverrides.userInterfaceIdiom = .phone
        window.traitOverrides.userInterfaceStyle = options.colorScheme == .dark ? .dark : .light
        window.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(options.dynamicTypeSize)
        // The text size goes to the view as well as to the window's traits.
        let host = UIHostingController(rootView: AnyView(view.dynamicTypeSize(options.dynamicTypeSize)))
        window.rootViewController = host
        // Key, so that a text field in it can take the focus.
        window.makeKeyAndVisible()
        self.window = window
        self.host = host
    }

    private static func windowScene() async throws -> UIWindowScene {
        for _ in 0..<50 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let scene = scenes.first { return scene }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw SnapshotError.noWindowScene
    }

    /// Takes the window down, with whatever it presented.
    func close() {
        host.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: Pictures

    func picture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = options.scale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: options.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// Waits `settle`, then takes pictures until three in a row are the same or `patience`
    /// runs out. Two are not enough: a change made a moment ago can take a second to be drawn.
    func settledPicture() async throws -> (png: Data, image: UIImage, settled: Bool) {
        try await Task.sleep(for: options.settle)
        var image = picture()
        var png = image.pngData() ?? Data()
        var alike = 1
        let deadline = ContinuousClock.now + options.patience
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(400))
            let next = picture()
            let nextPNG = next.pngData() ?? Data()
            alike = nextPNG == png ? alike + 1 : 1
            image = next
            png = nextPNG
            if alike >= 3 { return (png, image, true) }
        }
        return (png, image, false)
    }

    // MARK: Acting on the screen

    /// The sheet or cover that is up, otherwise the screen itself.
    private var topView: UIView {
        var controller: UIViewController = host
        while let presented = controller.presentedViewController {
            controller = presented
        }
        return controller.view
    }

    private func descendants<Kind: UIView>(of root: UIView, as kind: Kind.Type) -> [Kind] {
        var found: [Kind] = []
        var queue: [UIView] = [root]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let match = view as? Kind { found.append(match) }
            queue.append(contentsOf: view.subviews)
        }
        return found
    }

    /// False for a view inside something hidden, such as a tab that is not the selected one.
    private func isShown(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let step = current {
            if step.isHidden || step.alpha < 0.01 { return false }
            current = step.superview
        }
        return view.window != nil
    }

    private func textField() throws -> UITextField {
        guard let field = descendants(of: topView, as: UITextField.self).first(where: { self.isShown($0) }) else {
            throw SnapshotError.noTextField
        }
        return field
    }

    /// Puts the cursor in the first text field on screen, as a tap on it would.
    func focusTextField() throws {
        let field = try textField()
        if !field.isFirstResponder { field.becomeFirstResponder() }
    }

    /// Types into the first text field on screen.
    func type(_ text: String) throws {
        let field = try textField()
        if !field.isFirstResponder { field.becomeFirstResponder() }
        field.insertText(text)
        field.sendActions(for: .editingChanged)
    }

    /// The largest thing on screen that scrolls up and down.
    private func scrollView() throws -> UIScrollView {
        let candidates = descendants(of: topView, as: UIScrollView.self).filter { view in
            self.isShown(view) && view.bounds.height > 200 && view.contentSize.height > view.bounds.height
        }
        let largest = candidates.max { first, second in
            first.bounds.width * first.bounds.height < second.bounds.width * second.bounds.height
        }
        guard let largest else { throw SnapshotError.noScrollView }
        return largest
    }

    /// Scrolls the main list down by `points`, stopping where a finger would have to stop.
    func scroll(by points: CGFloat) throws {
        let view = try scrollView()
        let top = -view.adjustedContentInset.top
        let bottom = max(top, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
        let target = min(max(view.contentOffset.y + points, top), bottom)
        view.setContentOffset(CGPoint(x: view.contentOffset.x, y: target), animated: false)
    }

    /// How far down the main list is, in points from its top.
    func scrolledDistance() throws -> CGFloat {
        let view = try scrollView()
        return view.contentOffset.y + view.adjustedContentInset.top
    }

    /// Scrolls the main list to its end. A list learns its real height as it lays out more
    /// rows, so this goes again until the end stops moving.
    func scrollToBottom() async throws {
        var last: CGFloat?
        for _ in 0..<8 {
            try scroll(by: .greatestFiniteMagnitude)
            try await Task.sleep(for: .milliseconds(300))
            let offset = try scrollView().contentOffset.y
            if offset == last { return }
            last = offset
        }
    }
}

private extension UIImage {
    /// True when every pixel has the colour of the first one.
    var isOneColor: Bool {
        guard let cgImage, let data = cgImage.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return false
        }
        let pixel = cgImage.bitsPerPixel / 8
        let row = cgImage.bytesPerRow
        guard pixel > 0, CFDataGetLength(data) >= row * cgImage.height else { return false }
        for y in 0..<cgImage.height {
            for x in 0..<cgImage.width {
                let offset = y * row + x * pixel
                for byte in 0..<pixel where bytes[offset + byte] != bytes[byte] {
                    return false
                }
            }
        }
        return true
    }
}
