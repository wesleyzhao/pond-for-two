import DailyCore
import PondCore
import SwiftUI
import UIKit
@testable import Pond

/// Ripple's screens (docs/design/visual.md, section 11), numbered as the mockups are. Its
/// couple is a `PondWorld` in Los Angeles: two phones and a server in memory, the same ones
/// DailyCore's tests use. Every photo is drawn (`RippleStandIn`); none is of anyone.
enum RippleSnapshots {
    static var cases: [SnapshotCase] {
        [
            root("03-ripple-prompt") { await $0.prompt() },
            root("28-ripple-prompt-dark", scheme: .dark) { await $0.prompt() },
            root("ripple-prompt-on-time") { await $0.prompt(minutesAfter: 3, partnerPosts: false) },
            root("ripple-prompt-large-text", textSize: .accessibility2) { await $0.prompt() },
            root("04-ripple-waiting") { await $0.waiting() },
            root("29-ripple-waiting-dark", scheme: .dark) { await $0.waiting() },
            root("05-ripple-revealed") { await $0.revealed() },
            root("17-ripple-revealed-dark", scheme: .dark) { await $0.revealed() },
            // History as the calendar button pushes it, with its way back.
            picture("06-ripple-history", screen: { demo in
                AnyView(RippleRootView(model: demo.juno, path: [.history]))
            }) { await $0.waiting() },
            picture("ripple-history-first-month", screen: { demo in
                AnyView(RippleRootView(model: demo.juno, path: [.history]))
            }) { await $0.open() },
            // A December with both photos on every day but three, each photo its own, so the
            // cropping of the cells can be judged.
            picture("ripple-history-full-month", screen: { demo in
                AnyView(RippleRootView(model: demo.juno, path: [.history]))
            }) { await $0.fullMonth() },
            root("20-ripple-before-moment") { await $0.beforeTodaysMoment() },
            root("21-ripple-sending") { await $0.sending(offline: false) },
            root("ripple-sending-offline") { await $0.sending(offline: true) },
            root("ripple-not-sent") { await $0.notSent() },
            root("ripple-space-full") { await $0.notSent(spaceIsFull: true) },
            picture("22-ripple-missed", screen: { demo in
                AnyView(RippleRootView(model: demo.juno, path: [.history, .day(RippleDemo.missedDay)]))
            }) { await $0.waiting() },
            picture("ripple-only-you", screen: { demo in
                AnyView(RippleRootView(model: demo.juno, path: [.history, .day(RippleDemo.onlyYouDay)]))
            }) { await $0.waiting() },
            picture("ripple-nobody-posted", screen: { demo in
                AnyView(RippleRootView(model: demo.juno, path: [.history, .day(RippleDemo.nobodyDay)]))
            }) { await $0.waiting() },
            camera("35-ripple-camera") { _ in },
            camera("36-ripple-camera-now-you") { demo in
                demo.juno.captured(RippleDemo.photo(0, isFront: false))
            },
            camera("37-ripple-review") { demo in
                demo.juno.captured(RippleDemo.photo(0, isFront: false))
                demo.juno.captured(RippleDemo.photo(0, isFront: true))
                demo.juno.setCaption("Desk lunch, again")
            },
            camera("ripple-camera-front-failed") { demo in
                demo.juno.captured(RippleDemo.photo(0, isFront: false))
                demo.juno.photoCouldNotBeTaken()
            },
            camera("39-ripple-camera-denied", access: .denied) { _ in },
            root("42-ripple-solo", joined: false) { await $0.open() },
            root("ripple-first-round") { await $0.open() },
            // The switcher over Ripple: Ripple's tile says what Juno's model says.
            picture("switcher-ripple-your-turn", screen: { AnyView(RippleSwitcher(demo: $0)) }) { await $0.prompt() },
            picture("switcher-ripple-your-turn-dark", scheme: .dark, screen: { AnyView(RippleSwitcher(demo: $0)) }) { await $0.prompt() },
            picture("ripple-settings", withShell: true, screen: { demo in
                AnyView(NavigationStack { RippleSettingsView(model: demo.juno) })
            }) { await $0.open() },
        ]
    }

    /// Ripple's root on Juno's phone, after `fill` has played both of them.
    private static func root(
        _ name: String, scheme: ColorScheme = .light, textSize: DynamicTypeSize = .large, joined: Bool = true,
        _ fill: @escaping @MainActor (RippleDemo) async -> Void
    ) -> SnapshotCase {
        picture(name, scheme: scheme, textSize: textSize, joined: joined, screen: { AnyView(RippleRootView(model: $0.juno)) }, fill)
    }

    /// The capture cover on Juno's phone, with the stand-in camera held still.
    private static func camera(
        _ name: String, access: RippleCamera.Access = .allowed, _ fill: @escaping @MainActor (RippleDemo) async -> Void
    ) -> SnapshotCase {
        picture(name, scheme: .dark, screen: { demo in
            let camera = RippleCamera(isStandIn: true, access: access)
            camera.takesItself = false
            return AnyView(RippleCameraCover(model: demo.juno, camera: camera) {})
        }) { demo in
            await demo.prompt(minutesAfter: 1, partnerPosts: false)
            await fill(demo)
        }
    }

    /// - Parameter withShell: whether the screen gets the shell, for what it reads from it (the
    ///   time zone row of Ripple's settings). The others are drawn as a preview is, without.
    private static func picture(
        _ name: String, scheme: ColorScheme = .light, textSize: DynamicTypeSize = .large, joined: Bool = true,
        withShell: Bool = false,
        screen: @escaping @MainActor (RippleDemo) -> AnyView, _ fill: @escaping @MainActor (RippleDemo) async -> Void
    ) -> SnapshotCase {
        let held = HeldRipple()
        // Nobody is signed in to the demo: Ripple has its own couple.
        return SnapshotCase(name, start: .welcome, scheme: scheme, textSize: textSize) { _ in
            if let demo = held.demo { await fill(demo) }
        }
        .mounting { world in
            let demo = RippleDemo(joined: joined)
            held.demo = demo
            // The shell hands a mini app its tint and its members' pictures; here nothing
            // else does.
            return AnyView(
                screen(demo)
                    .environment(withShell ? Optional(world.shell) : nil)
                    .environment(\.memberPicture, RippleDemo.memberPicture)
                    .pondTint(.ripple)
                    .tint(PondTint.ripple.accent)
            )
        }
    }
}

/// Juno's and Miles's phones, each with Ripple's model as the shell would make it, in Los
/// Angeles. The clock starts on 20 November 2026, a month before the pictures' Sunday.
@MainActor
final class RippleDemo {
    let world = PondWorld(start: Date(timeIntervalSince1970: 1_795_176_000))
    let zone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    private(set) var juno: DailyModel!
    private(set) var miles: DailyModel!

    /// The pictures' Sunday, and three days of the month before it.
    static let today = DayStamp(year: 2026, month: 12, day: 20)
    static let missedDay = DayStamp(year: 2026, month: 12, day: 3)
    static let nobodyDay = DayStamp(year: 2026, month: 12, day: 7)
    static let onlyYouDay = DayStamp(year: 2026, month: 11, day: 26)

    init(joined: Bool) {
        juno = DailyModel(context(0), firstWeekday: 1, partnerHasJoined: { joined })
        miles = DailyModel(context(1), firstWeekday: 1)
    }

    private func context(_ index: Int) -> MiniAppContext {
        let phone = world.phone(index)
        let clock = world.clock
        let profile = world.profile
        let zone = zone
        return MiniAppContext(
            session: Session(baseURL: URL(string: "https://pond.example.test")!, invite: Invite("world.world")!, me: phone.me),
            records: phone.records, store: phone.store.miniApp(MiniAppID(Daily.miniAppID)),
            now: { clock.now }, timeZone: { zone },
            space: { profile }, spaceTimeZone: { zone }
        )
    }

    private var schedule: DailySchedule {
        DailySchedule(space: world.space, window: DailyWindow(), zone: zone)
    }

    private var isOpen = false

    /// Both models opened as the shell opens them, then synced.
    func open() async {
        guard !isOpen else { return }
        isOpen = true
        for model in [juno!, miles!] {
            await model.start()
            model.setActive(false)
            await model.load()
        }
        await settle()
    }

    private func settle() async {
        await world.settle()
        juno.tick()
        miles.tick()
    }

    private func move(to instant: Date) async {
        await world.advance(by: max(0, instant.timeIntervalSince(world.clock.now)))
        await settle()
    }

    /// The members' pictures, as the photo feed gives them in the app: each their own. Drawn
    /// here, a colour and an initial each, as the design's avatars are.
    static let memberPicture = MemberPictures { member, size in
        let isJuno = member.name == "Juno"
        let colors = isJuno
            ? [Color(uiColor: .systemPink), Color(uiColor: .systemRed)]
            : [Color(uiColor: .systemBlue), Color(uiColor: .systemIndigo)]
        return AnyView(
            ZStack {
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                Text(Format.initials(member.name))
                    .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        )
    }

    /// A drawn photo: the n-th of a few skies and glyphs.
    static func photo(_ n: Int, isFront: Bool) -> Data {
        let skies: [(String, UIColor, UIColor)] = [
            ("mountain.2.fill", .systemTeal, .systemIndigo),
            ("cup.and.saucer.fill", .systemOrange, .systemBrown),
            ("leaf.fill", .systemGreen, .systemTeal),
            ("building.2.fill", .systemBlue, .systemPurple),
            ("sun.max.fill", .systemYellow, .systemOrange),
            ("tram.fill", .systemPink, .systemIndigo),
        ]
        let sky = skies[abs(n) % skies.count]
        let symbol = isFront ? "face.smiling" : sky.0
        return RippleStandIn.picture(symbol: symbol, top: sky.1, bottom: sky.2, size: CGSize(width: 300, height: 400)) ?? Data()
    }

    /// Whether the photos posted are `scene`s rather than `photo`s.
    private var postsScenes = false

    private func post(_ model: DailyModel, photo n: Int, caption: String = "") {
        model.captured(postsScenes ? Self.scene(n, isFront: false) : Self.photo(n, isFront: false))
        model.captured(postsScenes ? Self.scene(n + 1, isFront: true) : Self.photo(n + 1, isFront: true))
        model.setCaption(caption)
        model.post()
    }

    /// Every day from the first Ripple to the day before `end`, the pictures' Sunday unless
    /// said otherwise: both posted, but for a few days, so the run is twelve days long on
    /// Sunday.
    private func history(until end: DayStamp = RippleDemo.today) async {
        await open()
        guard var day = juno.firstDay else { return }
        var n = 0
        while day < end {
            let moment = schedule.moment(on: day)
            let milesPosts = day != Self.nobodyDay && day != Self.onlyYouDay
            let junoPosts = day != Self.nobodyDay && day != Self.missedDay
            await move(to: moment.addingTimeInterval(4 * 60))
            if milesPosts { post(miles, photo: n) }
            await move(to: moment.addingTimeInterval(31 * 60))
            if junoPosts { post(juno, photo: n + 2) }
            await settle()
            if let shown = juno.round(on: day) { look(at: shown.day) }
            day = Self.day(after: day)
            n += 1
        }
    }

    /// The day after `day`. Day arithmetic in DailyCore is internal to it; this picture
    /// counts days with the calendar instead.
    static func day(after day: DayStamp) -> DayStamp {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? Date()
        let next = calendar.dateComponents([.year, .month, .day], from: date.addingTimeInterval(86_400 + 3_600))
        return DayStamp(year: next.year ?? day.year, month: next.month ?? day.month, day: next.day ?? day.day)
    }

    private var sundayMoment: Date { schedule.moment(on: Self.today) }

    /// The last day of the pictures' December.
    static let newYearsEve = DayStamp(year: 2026, month: 12, day: 31)

    /// Every day to the end of December played out, each photo a `scene` of its own.
    func fullMonth() async {
        postsScenes = true
        await history(until: Self.day(after: Self.newYearsEve))
    }

    /// A drawn photo shaped like a real one: 3:4, a sky, a hill, a sun and a white frame
    /// just inside the edges, so a cell shows how much of it is cut off. No two of a month
    /// are alike.
    static func scene(_ n: Int, isFront: Bool) -> Data {
        let skies: [(UIColor, UIColor)] = [
            (.systemTeal, .systemBlue), (.systemOrange, .systemPink), (.systemIndigo, .systemPurple),
            (.systemYellow, .systemOrange), (.systemCyan, .systemMint), (.systemPink, .systemPurple),
            (.systemBlue, .systemTeal),
        ]
        let grounds: [UIColor] = [.systemGreen, .systemBrown, .systemGray, .systemIndigo, .systemMint]
        let glyphs = ["tree.fill", "house.fill", "car.fill", "bicycle", "figure.walk", "cup.and.saucer.fill", "dog.fill", "leaf.fill"]
        let sky = skies[abs(n) % skies.count]
        let ground = grounds[abs(n / 2) % grounds.count]
        let size = CGSize(width: 480, height: 640)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            let cg = context.cgContext
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [sky.0.cgColor, sky.1.cgColor] as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            // The sun, somewhere along the top, and a hill whose slope changes with each day.
            let sunX = size.width * (0.15 + 0.7 * CGFloat(abs(n * 37) % 100) / 100)
            UIColor.white.withAlphaComponent(0.85).setFill()
            cg.fillEllipse(in: CGRect(x: sunX - 40, y: 90, width: 80, height: 80))
            let left = size.height * (0.55 + 0.2 * CGFloat(abs(n * 13) % 10) / 10)
            let right = size.height * (0.75 - 0.2 * CGFloat(abs(n * 7) % 10) / 10)
            let hill = UIBezierPath()
            hill.move(to: CGPoint(x: 0, y: left))
            hill.addQuadCurve(to: CGPoint(x: size.width, y: right), controlPoint: CGPoint(x: size.width / 2, y: min(left, right) - 60))
            hill.addLine(to: CGPoint(x: size.width, y: size.height))
            hill.addLine(to: CGPoint(x: 0, y: size.height))
            hill.close()
            ground.setFill()
            hill.fill()
            let symbol = isFront ? "face.smiling" : glyphs[abs(n) % glyphs.count]
            let configuration = UIImage.SymbolConfiguration(pointSize: 110, weight: .regular)
            if let glyph = UIImage(systemName: symbol, withConfiguration: configuration)?
                .withTintColor(UIColor.white.withAlphaComponent(0.9), renderingMode: .alwaysOriginal) {
                // Away from the sun; the front photo's face in the middle.
                var middle: CGFloat = size.width / 2
                if !isFront {
                    middle = sunX < size.width / 2 ? size.width * 0.62 : size.width * 0.38
                }
                let x = middle - glyph.size.width / 2
                glyph.draw(in: CGRect(x: x, y: size.height * 0.68 - glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height))
            }
            UIColor.white.setStroke()
            cg.setLineWidth(8)
            cg.stroke(CGRect(x: 14, y: 14, width: size.width - 28, height: size.height - 28))
        }
    }

    /// 03: Sunday's round is due, Miles posted a minute after the moment.
    func prompt(minutesAfter: Double = 23, partnerPosts: Bool = true) async {
        await history()
        await move(to: sundayMoment.addingTimeInterval(60))
        if partnerPosts { post(miles, photo: 4, caption: "Oranges are back") }
        await move(to: sundayMoment.addingTimeInterval(minutesAfter * 60))
    }

    /// 04: Juno posted three minutes after the moment; Miles has not.
    func waiting() async {
        await history()
        await move(to: sundayMoment.addingTimeInterval(3 * 60))
        post(juno, photo: 1, caption: "Desk lunch, again")
        await settle()
    }

    /// 05: both posted, hearts both ways, and a few notes.
    func revealed() async {
        await history()
        await move(to: sundayMoment.addingTimeInterval(60))
        post(miles, photo: 4, caption: "Oranges are back")
        await move(to: sundayMoment.addingTimeInterval(24 * 60 + 60))
        post(juno, photo: 1, caption: "Desk lunch, again")
        await move(to: sundayMoment.addingTimeInterval(27 * 60))
        miles.toggleHeart(on: Self.today)
        juno.toggleHeart(on: Self.today)
        miles.addNote("Is that my mug?", on: Self.today)
        await move(to: sundayMoment.addingTimeInterval(29 * 60))
        juno.addNote("It was. It's mine now.", on: Self.today)
        await settle()
        look(at: Self.today)
    }

    /// Juno looks at a day's pair with Ripple in front, as the pair on screen does; then
    /// Ripple goes to the back again, as `open()` left it.
    private func look(at day: DayStamp) {
        juno.setActive(true)
        juno.setInFront(true)
        juno.markSeen(day)
        juno.setInFront(false)
        juno.setActive(false)
    }

    /// 20: Sunday morning, before the moment: Saturday's round is still on the root.
    func beforeTodaysMoment() async {
        await history()
        await move(to: sundayMoment.addingTimeInterval(-3 * 3600))
    }

    /// 21: Juno's post is on its way; Miles posted first.
    func sending(offline: Bool) async {
        await history()
        await move(to: sundayMoment.addingTimeInterval(60))
        post(miles, photo: 4, caption: "Oranges are back")
        await move(to: sundayMoment.addingTimeInterval(5 * 60))
        world.phone(0).isOffline = offline
        post(juno, photo: 1, caption: "Desk lunch, again")
        if offline {
            await world.phone(0).sync()
        }
        juno.tick()
    }

    /// The server refused Juno's photos: "Not sent", and "Try again". Or the space has no room
    /// left: "This space is full", and nothing to try again.
    func notSent(spaceIsFull: Bool = false) async {
        await history()
        await move(to: sundayMoment.addingTimeInterval(5 * 60))
        var limits = world.server.limits
        if spaceIsFull {
            limits.mediaBytesPerSpace = 2
        } else {
            limits.mediaBytes = 2
        }
        world.server.limits = limits
        post(juno, photo: 1, caption: "Desk lunch, again")
        await settle()
    }
}

/// Carries the couple from where the view is made to where the picture is prepared.
private final class HeldRipple: @unchecked Sendable {
    var demo: RippleDemo?
}

/// The switcher over Ripple, with Ripple's tile as the shell makes it from Juno's model
/// (`ShellModel.tiles`): its line and its dot are the model's own. The other tiles are as
/// this build has them.
private struct RippleSwitcher: View {
    let demo: RippleDemo

    var body: some View {
        ShellStage(isOpen: true, content: { content }, open: { _ in }, close: {}, openSettings: {}) {
            RippleRootView(model: demo.juno)
        }
    }

    private var content: SwitcherContent {
        let summary = demo.juno.summary
        let line = summary.line?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ripple = ShellTile(
            id: MiniAppID(Daily.miniAppID), title: "Ripple", symbol: "camera.aperture",
            line: line?.isEmpty == false ? line : nil, badge: TileBadge(summary.badge)
        )
        return SwitcherContent(
            people: demo.world.profile.members.map { member in
                SwitcherContent.Person(id: member.id, name: member.name, picture: RippleDemo.memberPicture.draw(member, 32))
            },
            names: "Juno & Miles",
            spokenNames: "Juno and Miles",
            days: nil,
            tiles: [
                SwitcherContent.Tile(
                    tile: ShellTile(id: "instaduck", title: "InstaDuck", symbol: "photo.on.rectangle"),
                    tint: .instaDuck, glance: "Your photos, like a feed"
                ),
                SwitcherContent.Tile(tile: ripple, tint: .ripple, glance: ripple.line ?? "One photo a day, together"),
                SwitcherContent.Tile(
                    tile: ShellTile(id: "questions", title: "Deep End", symbol: "bubble.left.and.bubble.right"),
                    tint: .deepEnd, glance: "One question a day", isComingSoon: true
                ),
                SwitcherContent.Tile(
                    tile: ShellTile(id: "lift", title: "Paddle", symbol: "dumbbell"),
                    tint: .paddle, glance: "Train together", isComingSoon: true
                ),
            ]
        )
    }
}
