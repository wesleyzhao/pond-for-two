import PondCore
import SwiftUI

/// The SwiftUI half of a mini app: what the shell puts on screen for it.
///
/// The pure half is the mini app's `MiniAppDescriptor` in its Core module. A mini app writes
/// typed closures in its own folder (`MiniApps/<Name>/<Name>+Registration.swift`); the one
/// cast from `any MiniAppModel` back to the mini app's own model is in here.
struct MiniAppUI: Identifiable {
    let app: AnyMiniApp
    /// The mini app's colours: its tile's, and what its own screens read as `\.pondTint`.
    let tint: PondTint
    /// The line under the mini app's name (PLAN, "Names"). Its tile shows it while the mini
    /// app has no news of its own.
    let tagline: String
    /// The line on its row in Pond settings. The tagline, unless that is too long to share
    /// the row with the "Home" chip.
    let settingsLine: String
    /// True for a mini app this build names and does not have yet. Its tile says so.
    let isComingSoon: Bool
    /// The mini app's own screen, for the model of whoever holds the phone.
    let root: @MainActor (any MiniAppModel) -> AnyView
    /// A member's picture `size` points wide, from a mini app that has pictures to give. Nil
    /// from the closure when it has none for this member.
    let memberPicture: (@MainActor (any MiniAppModel, Member, CGFloat) -> AnyView?)?
    /// The mini app's own settings, a `Form` without a navigation stack around it: Pond
    /// settings push it, and the mini app shows the same view from its own screens. Nil for
    /// a mini app with nothing to set.
    let settings: (@MainActor (any MiniAppModel) -> AnyView)?
    /// Takes the mini app's screens back to where they start. The shell calls it when nobody
    /// holds the phone any more: a switch of person, a space that was left, an invite refused.
    let reset: @MainActor () -> Void

    var id: MiniAppID { app.id }

    @MainActor
    init<Model: MiniAppModel, Root: View>(
        _ descriptor: MiniAppDescriptor<Model>,
        tint: PondTint,
        tagline: String,
        settingsLine: String? = nil,
        isComingSoon: Bool = false,
        @ViewBuilder root: @escaping @MainActor (Model) -> Root,
        memberPicture: (@MainActor (Model, Member, CGFloat) -> AnyView?)? = nil,
        settings: (@MainActor (Model) -> AnyView)? = nil,
        reset: @escaping @MainActor () -> Void = {}
    ) {
        app = AnyMiniApp(descriptor)
        self.tint = tint
        self.tagline = tagline
        self.settingsLine = settingsLine ?? tagline
        self.isComingSoon = isComingSoon
        self.reset = reset
        self.root = { model in
            // The shell only ever hands a mini app the model its own descriptor made.
            guard let model = model as? Model else { return AnyView(EmptyView()) }
            return AnyView(root(model))
        }
        if let memberPicture {
            self.memberPicture = { model, member, size in
                guard let model = model as? Model else { return nil }
                return memberPicture(model, member, size)
            }
        } else {
            self.memberPicture = nil
        }
        if let settings {
            self.settings = { model in
                guard let model = model as? Model else { return AnyView(EmptyView()) }
                return settings(model)
            }
        } else {
            self.settings = nil
        }
    }
}
