import AVFoundation
import DailyCore
import SwiftUI
import UIKit

// The camera behind Ripple's capture cover: the plain wide camera, back then front, with no
// flip, flash or zoom (docs/design/visual.md, 35 to 39). Where there is no camera (the
// simulator, previews, the pictures of the screens) a stand-in draws the photos instead, so
// every step can still be walked through.

/// The camera, its permission, and taking one photo.
@MainActor
@Observable
final class RippleCamera {
    enum Access: Equatable {
        /// Not asked yet, or the answer has not come.
        case unknown
        case allowed
        /// Denied or restricted: the cover says how to turn it on (39).
        case denied
    }

    private(set) var access: Access
    /// The camera in use.
    private(set) var position: AVCaptureDevice.Position = .back
    /// True where there is no camera: the photos are drawn.
    let isStandIn: Bool
    /// Whether the front photo takes itself a second after the back one. Off only in the
    /// pictures of the screens, which hold the "Now you" step still.
    var takesItself = true

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.wesleyzhao.pond.ripple.camera")
    /// The photo output does not keep its delegates; these are kept until their photo is in.
    @ObservationIgnored private var takers: [RipplePhotoTaker] = []

    init(isStandIn: Bool, access: Access) {
        self.isStandIn = isStandIn
        self.access = access
    }

    /// The phone's camera, or the stand-in where there is none.
    static func make() -> RippleCamera {
        #if targetEnvironment(simulator)
        return RippleCamera(isStandIn: true, access: .allowed)
        #else
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else {
            return RippleCamera(isStandIn: true, access: .allowed)
        }
        return RippleCamera(isStandIn: false, access: .unknown)
        #endif
    }

    /// Asks for the camera the first time (the system's own prompt), and reads the answer
    /// after that.
    func askForAccess() async {
        guard !isStandIn else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .allowed
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            access = granted ? .allowed : .denied
        default:
            access = .denied
        }
    }

    /// Shows the picture of the back or the front camera.
    func use(_ position: AVCaptureDevice.Position) {
        self.position = position
        guard !isStandIn, access == .allowed else { return }
        let session = session
        let output = output
        queue.async {
            session.beginConfiguration()
            if session.canSetSessionPreset(.photo) {
                session.sessionPreset = .photo
            }
            for input in session.inputs {
                session.removeInput(input)
            }
            if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
               let input = try? AVCaptureDeviceInput(device: device),
               session.canAddInput(input) {
                session.addInput(input)
            }
            if !session.outputs.contains(output), session.canAddOutput(output) {
                session.addOutput(output)
            }
            session.commitConfiguration()
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    /// Turns the camera off: the cover went, or review needs no picture.
    func stop() {
        guard !isStandIn else { return }
        let session = session
        queue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    /// Takes one photo with the camera in use and makes it small enough to upload
    /// (`DailyPhotoSizing`). Nil when there is no photo or it cannot be made small enough.
    func take() async -> Data? {
        let camera: DailyPhotoSizing.Camera = position == .front ? .front : .back
        let raw: Data?
        if isStandIn {
            raw = RippleStandIn.photo(isFront: position == .front)
        } else {
            raw = await capture()
        }
        guard let raw else { return nil }
        return await Task.detached(priority: .userInitiated) {
            RipplePhotoEncoder.encode(raw, for: camera)
        }.value
    }

    /// One photo from the camera, asked for on the session's queue. Nil when the camera has
    /// no picture to give (no video connection), when it fails, or when it has not answered
    /// within ten seconds. The answer comes exactly once whatever happens.
    private func capture() async -> Data? {
        guard access == .allowed else { return nil }
        let taker = RipplePhotoTaker()
        takers.append(taker)
        defer { takers.removeAll { $0 === taker } }
        let output = output
        let queue = queue
        return await withCheckedContinuation { continuation in
            taker.onFinish { data in continuation.resume(returning: data) }
            queue.async {
                guard let connection = output.connection(with: .video), connection.isEnabled, connection.isActive else {
                    taker.end(with: nil)
                    return
                }
                output.capturePhoto(with: AVCapturePhotoSettings(), delegate: taker)
            }
            queue.asyncAfter(deadline: .now() + 10) {
                taker.end(with: nil)
            }
        }
    }
}

/// Receives one photo from the camera and hands its bytes on once: when the capture ends,
/// when it cannot start, or when it takes too long, whichever comes first.
final class RipplePhotoTaker: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var finish: ((Data?) -> Void)?
    private var data: Data?

    func onFinish(_ finish: @escaping (Data?) -> Void) {
        lock.lock()
        self.finish = finish
        lock.unlock()
    }

    /// Hands `data` on, the first time only.
    func end(with data: Data?) {
        lock.lock()
        let finish = finish
        self.finish = nil
        lock.unlock()
        finish?(data)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        lock.lock()
        data = bytes
        lock.unlock()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        lock.lock()
        let bytes = error == nil ? data : nil
        lock.unlock()
        end(with: bytes)
    }
}

/// Makes a photo small enough for the media route: down `DailyPhotoSizing`'s ladder of sizes
/// and qualities until it fits.
enum RipplePhotoEncoder {
    static func encode(_ data: Data, for camera: DailyPhotoSizing.Camera) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        var attempt = DailyPhotoSizing.firstAttempt(for: camera)
        while true {
            let encoded = jpeg(image, longEdge: attempt.longEdge, quality: attempt.quality) ?? Data()
            switch DailyPhotoSizing.next(after: attempt, bytes: encoded.count) {
            case .done:
                return encoded
            case let .retry(next):
                attempt = next
            case .giveUp:
                return nil
            }
        }
    }

    /// The photo upright, its longer side at most `longEdge` pixels, as JPEG.
    static func jpeg(_ image: UIImage, longEdge: Int, quality: Double) -> Data? {
        let width = Int((image.size.width * image.scale).rounded())
        let height = Int((image.size.height * image.scale).rounded())
        guard let size = DailyPhotoSizing.pixelSize(width: width, height: height, longEdge: longEdge) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
        return renderer.jpegData(withCompressionQuality: CGFloat(quality)) { _ in
            // Drawing applies the photo's orientation, so the result is upright.
            image.draw(in: bounds)
        }
    }
}

/// Photos drawn in place of a camera: a sky and a glyph. Also the made-up photos of the
/// pictures of Ripple's screens.
enum RippleStandIn {
    static func photo(isFront: Bool) -> Data? {
        isFront
            ? picture(symbol: "face.smiling", top: .systemOrange, bottom: .systemPink)
            : picture(symbol: "mountain.2.fill", top: .systemTeal, bottom: .systemIndigo)
    }

    static func picture(symbol: String, top: UIColor, bottom: UIColor, size: CGSize = CGSize(width: 900, height: 1200)) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.jpegData(withCompressionQuality: 0.8) { context in
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let configuration = UIImage.SymbolConfiguration(pointSize: size.width * 0.35, weight: .regular)
            if let glyph = UIImage(systemName: symbol, withConfiguration: configuration)?
                .withTintColor(UIColor.white.withAlphaComponent(0.85), renderingMode: .alwaysOriginal) {
                let rect = CGRect(
                    x: (size.width - glyph.size.width) / 2, y: (size.height - glyph.size.height) / 2,
                    width: glyph.size.width, height: glyph.size.height
                )
                glyph.draw(in: rect)
            }
        }
    }
}

/// The live picture of the camera in use, filling its frame.
struct RippleViewfinder: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // `layerClass` makes the layer this kind.
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

/// What the stand-in camera "sees".
struct RippleStandInViewfinder: View {
    let isFront: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isFront ? [Color(uiColor: .systemOrange), Color(uiColor: .systemPink)] : [Color(uiColor: .systemTeal), Color(uiColor: .systemIndigo)],
                startPoint: .top, endPoint: .bottom
            )
            Image(systemName: isFront ? "face.smiling" : "mountain.2.fill")
                .font(.system(size: 120))
                .foregroundStyle(.white.opacity(0.85))
        }
        .accessibilityHidden(true)
    }
}
