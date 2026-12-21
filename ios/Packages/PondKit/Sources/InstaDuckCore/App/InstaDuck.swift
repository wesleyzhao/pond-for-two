import Foundation
import PondCore

/// The photo feed as a mini app: its id and how the shell makes its model.
public enum InstaDuck {
    public static let id: MiniAppID = "instaduck"

    /// - Parameters:
    ///   - api: the feed's endpoints for a backend address and a credential. Nil: the real
    ///     ones, over the network the shell hands the mini app.
    ///   - pollInterval: how often the other member's likes and comments are pulled while the app is open.
    ///   - manifestMaxAge: how long a photo list is trusted before the server is asked whether it changed.
    public static func descriptor(
        api: (@Sendable (URL, HTTPAPIClient.Auth) -> any APIClient)? = nil,
        pollInterval: TimeInterval = 20,
        manifestMaxAge: TimeInterval = 600
    ) -> MiniAppDescriptor<InstaDuckModel> {
        MiniAppDescriptor(
            id: id, title: "InstaDuck", symbol: "photo.on.rectangle", claimsEarlierFile: { InstaDuck.claimsEarlierFile($0) }
        ) { context in
            let session = context.session
            let auth = HTTPAPIClient.Auth.member(session.invite, session.me)
            let client = api?(session.baseURL, auth) ?? HTTPAPIClient(baseURL: session.baseURL, auth: auth, transport: context.transport)
            return InstaDuckModel(context: context, api: client, pollInterval: pollInterval, manifestMaxAge: manifestMaxAge)
        }
    }

    /// Whether a file directly in the phone's folder is the photo feed's. Builds from before
    /// mini apps had folders of their own kept the feed's files there, the first TestFlight
    /// build (202612201829) among them: the photo list, the feed's settings, the impressions,
    /// the two files of the stories, and each member's likes and comments with what was not
    /// sent yet. What was moved aside of one of these because it could not be read counts too.
    ///
    /// The shell moves them into the feed's folder before the first model is made, so a phone
    /// that is updated keeps its unsent likes and comments and its feed as it was.
    /// - Parameter name: the file's name with its extension, such as `social-juno.json`.
    public static func claimsEarlierFile(_ name: String) -> Bool {
        var base = Substring(name)
        guard base.hasSuffix(".json") else { return false }
        base = base.dropLast(".json".count)
        if base.hasSuffix(".corrupt") { base = base.dropLast(".corrupt".count) }
        let single: [String] = [
            Store.Document<Store.CachedManifest>.manifest.name, Store.Document<Store.Settings>.settings.name,
            Store.Document<[Post.ID: FeedContext.Impression]>.impressions.name, Store.Document<Store.StorySeen>.storySeen.name,
            Store.Document<Store.StoryDeal>.storyDeal.name, Store.Document<SocialState>.socialState.name,
        ]
        return single.contains(String(base)) || base.hasPrefix(Store.Document<SocialState>.socialStatePrefix)
    }
}
