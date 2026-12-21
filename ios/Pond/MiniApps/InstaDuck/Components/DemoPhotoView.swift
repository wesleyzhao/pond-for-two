import InstaDuckCore
import PondCore
import SwiftUI

/// Synthetic photo used by demo mode and UI tests: `demo://photo/<n>?hue=<0-359>&label=<text>`.
struct DemoPhoto {
    let index: Int
    let hue: Double
    let label: String

    init?(photo: Photo) {
        guard photo.baseURL.hasPrefix("demo://"), let components = URLComponents(string: photo.baseURL) else { return nil }
        let items = components.queryItems ?? []
        index = Int(components.path.split(separator: "/").last ?? "0") ?? 0
        hue = (Double(items.first { $0.name == "hue" }?.value ?? "") ?? Double(index * 47 % 360)) / 360
        label = items.first { $0.name == "label" }?.value ?? ""
    }
}

struct DemoPhotoView: View {
    let demo: DemoPhoto

    private static let glyphs = ["🦆", "🌅", "🏔️", "🌊", "🍝", "🌸", "🎡", "⛩️", "🌴", "☕️", "🎄", "🚲"]

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                LinearGradient(
                    colors: [
                        Color(hue: demo.hue, saturation: 0.55, brightness: 0.95),
                        Color(hue: (demo.hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.70),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                VStack(spacing: side * 0.04) {
                    Text(Self.glyphs[demo.index % Self.glyphs.count]).font(.system(size: side * 0.32))
                    if side > 150 {
                        Text(demo.label)
                            .font(.system(size: max(11, side * 0.05), weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
        }
    }
}
