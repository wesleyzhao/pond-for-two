import XCTest
@testable import InstaDuckCore
import PondCore

final class ModelTests: XCTestCase {
    func testPhotoDecodesCompactWireFormatAndLocalDay() throws {
        let json = #"{"key":"k1","url":"https://lh3.googleusercontent.com/pw/abc","w":3024,"h":4032,"t":1688512500000,"tz":7200000,"added":1793620800000,"lat":48.86,"lng":2.29,"place":"Paris, France","live":3000}"#
        let photo = try JSONDecoder().decode(Photo.self, from: Data(json.utf8))
        XCTAssertEqual(photo.key, PhotoKey("k1"))
        XCTAssertEqual(photo.utcOffset, 7200)
        XCTAssertEqual(photo.localDay, DayStamp(year: 2023, month: 7, day: 5))
        XCTAssertEqual(photo.localHour, 1)
        XCTAssertTrue(photo.isPortrait)
        XCTAssertEqual(photo.liveDurationMs, 3000)
        let roundTrip = try JSONDecoder().decode(Photo.self, from: JSONEncoder().encode(photo))
        XCTAssertEqual(roundTrip, photo)
    }

    func testManifestSkipsMalformedAndDuplicatePhotosAndSorts() throws {
        let json = #"""
        {"version":"v1","generatedAt":1797700000000,"albums":[{"id":"a","title":"Us","count":3}],
         "photos":[
          {"key":"b","url":"u","w":10,"h":10,"t":2000,"tz":0},
          {"key":"broken","url":"u"},
          {"key":"a","url":"u","w":10,"h":10,"t":1000,"tz":0},
          {"key":"b","url":"u2","w":10,"h":10,"t":3000,"tz":0}
         ]}
        """#
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.photos.map(\.key.rawValue), ["a", "b"])
        XCTAssertEqual(manifest.albums.first?.title, "Us")
    }

    func testImageURLRenditions() {
        let photo = Photo(key: "k", baseURL: "https://lh3.googleusercontent.com/pw/abc", width: 4, height: 3, takenAt: Date(), utcOffset: 0, addedAt: Date())
        XCTAssertEqual(ImageURL.url(for: photo, .fit(width: 1000))?.absoluteString, "https://lh3.googleusercontent.com/pw/abc=w1080")
        XCTAssertEqual(ImageURL.url(for: photo, .crop(width: 300, height: 400))?.absoluteString, "https://lh3.googleusercontent.com/pw/abc=w300-h400-p")
        let demo = Photo(key: "k", baseURL: "demo://photo/7", width: 4, height: 3, takenAt: Date(), utcOffset: 0, addedAt: Date())
        XCTAssertEqual(ImageURL.url(for: demo, .fit(width: 300))?.absoluteString, "demo://photo/7?fit=360")
    }

    func testRenditionSizesForOrdinaryFramesAreWhatTheScreenNeeds() {
        // The whole photo at screen width: points times scale, cut to whole pixels.
        XCTAssertEqual(ImageURL.fit(points: 393, scale: 3), .fit(width: 1179))
        XCTAssertEqual(ImageURL.fit(points: 402.5, scale: 3), .fit(width: 1207))
        XCTAssertEqual(ImageURL.fit(points: 0, scale: 3), .fit(width: 0), "the smallest bucket is asked for, as before")
        // A crop: the width rounded up to whole pixels, the height from the aspect ratio.
        XCTAssertEqual(ImageURL.crop(points: 44, aspect: 1, scale: 3), .crop(width: 132, height: 132))
        XCTAssertEqual(ImageURL.crop(points: 130.33, aspect: 1, scale: 3), .crop(width: 391, height: 391))
        XCTAssertEqual(ImageURL.crop(points: 393, aspect: 0.8, scale: 3), .crop(width: 1179, height: 1474))
        XCTAssertEqual(ImageURL.crop(points: 393, aspect: 393.0 / 762.0, scale: 2), .crop(width: 786, height: 1524))
    }

    func testAFrameWithoutASizeHasNoRenditionInsteadOfATrap() {
        // What a view that has not been laid out yet hands over: zero points wide, and with
        // it an aspect ratio of 0 / height = 0 or of 0 / 0 = NaN.
        XCTAssertNil(ImageURL.crop(points: 0, aspect: 0, scale: 3))
        XCTAssertNil(ImageURL.crop(points: 48, aspect: 0, scale: 3), "48 / 0 is infinity")
        XCTAssertNil(ImageURL.crop(points: 0, aspect: .nan, scale: 3))
        XCTAssertNil(ImageURL.crop(points: 48, aspect: .nan, scale: 3))
        XCTAssertNil(ImageURL.crop(points: 0, aspect: 1, scale: 3), "no pixels to load")
        XCTAssertNil(ImageURL.crop(points: 48, aspect: -1, scale: 3))
        XCTAssertNil(ImageURL.crop(points: 48, aspect: 1e-9, scale: 3), "absurdly tall")
        for bad in [Double.nan, .infinity, -.infinity, 1e300, -1] {
            XCTAssertNil(ImageURL.crop(points: bad, aspect: 1, scale: 3), "\(bad) points")
            XCTAssertNil(ImageURL.crop(points: 48, aspect: 1, scale: bad), "scale \(bad)")
            XCTAssertNil(ImageURL.fit(points: bad, scale: 3), "\(bad) points")
        }
        XCTAssertNil(ImageURL.crop(points: 48, aspect: .infinity, scale: 3), "infinitely wide leaves no height")
    }
}
