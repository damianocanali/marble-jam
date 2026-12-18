import AVFoundation
import UIKit
import XCTest
@testable import MarbleJam

/// "Share a video": the song mixed offline and drawn frame by frame into an MP4.
@MainActor
final class VideoExportTests: XCTestCase {
    private let course = Engine.demo(firstNotes: 3)

    func testTheMixPutsEachNoteAtItsTime() {
        let run = Engine.simulate(course), sr = 8000.0, offset = 0.5
        let s = SongMix.render(run, course: course, instrument: .bells, duration: 4, offset: offset, sampleRate: sr)
        XCTAssertEqual(s.count, 32000)
        let first = Int((run.hits[0].time + offset) * sr)
        XCTAssertTrue(s[..<first].allSatisfy { $0 == 0 }, "silent before the first note")
        XCTAssertGreaterThan(s[first..<(first + 400)].map(abs).max()!, 0.01, "the first note sounds")
        XCTAssertTrue(s.allSatisfy { abs($0) <= 1 }, "the limiter keeps it in range")
    }

    func testNotesOutsideTheClipAreLeftOut() {
        let run = Engine.simulate(course)
        let early = SongMix.render(run, course: course, instrument: .bells, duration: 1, offset: -50, sampleRate: 8000)
        XCTAssertEqual(early.count, 8000)
        XCTAssertTrue(early.allSatisfy { $0 == 0 }, "every note ended before the clip began")
        XCTAssertTrue(SongMix.render(run, course: course, instrument: .bells, duration: 0, sampleRate: 8000).isEmpty)
    }

    func testTheVideoIsAtMostThirtySeconds() {
        var long = Run(); long.duration = 95
        XCTAssertEqual(VideoExporter.duration(of: long), 30)
        XCTAssertEqual(VideoExporter.duration(of: long, limit: 5), 5)
        let short = Engine.simulate(course)
        XCTAssertEqual(VideoExporter.duration(of: short), VideoExporter.leadIn + short.duration + VideoExporter.tail, accuracy: 1e-9)
    }

    func testExportMakesAVerticalVideoWithSound() async throws {
        let run = Engine.simulate(course, fine: true)
        let job = VideoExporter.Job(course: course, run: run, instrument: .bells, skin: Skins.classic, wall: nil, wallTint: 0, cup: nil)
        var last = 0.0
        let url = try await VideoExporter.export(job, size: CGSize(width: 288, height: 512), fps: 20, limit: 1.5) { last = $0 }
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.5, accuracy: 0.15)
        let video = try await asset.loadTracks(withMediaType: .video), audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1); XCTAssertEqual(audio.count, 1, "the song's sound is in the video")
        guard let track = video.first else { return }
        let size = try await track.load(.naturalSize), rate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(size.width, 288); XCTAssertEqual(size.height, 512)
        XCTAssertEqual(Double(rate), 20, accuracy: 1)
        XCTAssertEqual(last, 1, "progress reaches the end")
    }

    func testAnEmptyCourseMakesNoVideo() async {
        var empty = course; empty.pads = []
        let job = VideoExporter.Job(course: empty, run: Engine.simulate(empty, fine: true), instrument: .bells, skin: Skins.classic,
                                    wall: nil, wallTint: 0, cup: nil)
        do { _ = try await VideoExporter.export(job); XCTFail("an empty course has nothing to show") }
        catch VideoExporter.Failure.nothingToPlay {} catch { XCTFail("unexpected \(error)") }
    }

    /// The saved video shows the chosen background behind the course, not black.
    func testTheVideoShowsTheChosenBackground() async throws {
        let bg = try XCTUnwrap(BackgroundLibrary.bundled.first { $0.id == BackgroundLibrary.everydayID } ?? BackgroundLibrary.bundled.first)
        let job = VideoExporter.Job(course: course, run: Engine.simulate(course, fine: true), instrument: .bells, skin: Skins.classic,
                                    wall: UIImage(contentsOfFile: bg.image.path), wallTint: bg.tint, cup: nil)
        let url = try await VideoExporter.export(job, size: CGSize(width: 288, height: 512), fps: 10, limit: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)); generator.appliesPreferredTrackTransform = true
        let (frame, _) = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
        let w = frame.width, h = frame.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
        var lum: [Double] = []
        for i in stride(from: 0, to: px.count, by: 4) { lum.append((0.3 * Double(px[i]) + 0.59 * Double(px[i + 1]) + 0.11 * Double(px[i + 2])) / 255) }
        let mean = lum.reduce(0, +) / Double(lum.count)
        let spread = (lum.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(lum.count)).squareRoot()
        XCTAssertGreaterThan(mean, 0.08, "not a black background (mean \(mean))")
        XCTAssertGreaterThan(spread, 0.03, "the picture shows (spread \(spread))")
    }
}
