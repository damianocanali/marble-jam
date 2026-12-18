import AVFoundation
import Metal
import SceneKit
import SwiftUI

/// "Share a video": the song made into a vertical MP4, frame by frame, off screen. Every frame is drawn at an exact
/// time, so the video is perfectly smooth whatever the phone; nothing is screen-recorded and nothing leaves the device
/// until the player shares it.
enum VideoExporter {
    static let size = CGSize(width: 1080, height: 1920)           // 9:16, what TikTok, Reels and Shorts want
    static let fps = 60
    static let maxSeconds = 30.0                                  // long enough for a reel, short enough to share
    static let leadIn = 0.5                                       // the marble waits in the hopper a moment first
    static let tail = 0.8                                         // and the last note rings out

    struct Job {
        let course: Course
        let run: Run                                              // the played run: Engine.simulate(_, fine: true)
        let instrument: Instrument
        let skin: Skin
        let wall: UIImage?
        let wallTint: Double
        let cup: (x: Double, y: Double)?
    }

    enum Failure: Error { case nothingToPlay, encoder(String) }

    /// How long the video is: lead-in, the song, its last note ringing out, at most `limit` seconds.
    static func duration(of run: Run, limit: Double = VideoExporter.maxSeconds) -> Double { min(limit, leadIn + run.duration + tail) }

    /// Makes the video and returns its file (in the temporary folder). `progress` goes from 0 to 1. Cancel the task to stop.
    @MainActor
    static func export(_ job: Job, size: CGSize = VideoExporter.size, fps: Int = VideoExporter.fps, limit: Double = VideoExporter.maxSeconds,
                       progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> URL {
        guard !job.run.hits.isEmpty else { throw Failure.nothingToPlay }
        let room = Course3D()                                     // a room of its own, never on screen
        room.drivesView = false; room.reduceMotion = false
        room.setSkin(job.skin)
        room.setWall(job.wall, tint: job.wallTint)
        room.rebuild(job.course, beats: [], playing: true, cup: job.cup)
        room.startShow(at: (job.course.dropX, job.course.dropY))
        let mark = watermark(height: size.height * 0.03)
        let back = room.backdropPicture(size: size)                   // the room renders see-through over it, as in the game
        let seconds = duration(of: job.run, limit: limit)
        let folder = FileManager.default.temporaryDirectory
        let video = folder.appendingPathComponent("marble-video-only.mp4"), audio = folder.appendingPathComponent("marble-audio.m4a")
        let out = folder.appendingPathComponent("Marble Beats.mp4")
        for u in [video, audio, out] { try? FileManager.default.removeItem(at: u) }
        defer { for u in [video, audio] { try? FileManager.default.removeItem(at: u) } }

        try await produce(job, room: room, back: back, mark: mark, size: size, fps: fps, seconds: seconds, video: video, audio: audio, out: out,
                          progress: progress)
        progress(1)
        return out
    }

    /// The heavy part, off the main thread (a non-isolated async function), and still cancelled with the caller's task.
    private static func produce(_ job: Job, room: Course3D, back: CGImage?, mark: CGImage?, size: CGSize, fps: Int, seconds: Double,
                                video: URL, audio: URL, out: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let samples = SongMix.render(job.run, course: job.course, instrument: job.instrument, duration: seconds, offset: leadIn)
        try SongMix.write(samples, to: audio)
        try Task.checkCancellation()
        try await renderFrames(job, room: room, back: back, mark: mark, size: size, fps: fps, seconds: seconds, to: video) { p in
            await progress(p * 0.97)
        }
        try await combine(video: video, audio: audio, into: out)
    }

    // MARK: frames

    private static func renderFrames(_ job: Job, room: Course3D, back: CGImage?, mark: CGImage?, size: CGSize, fps: Int, seconds: Double, to url: URL,
                                     progress: @escaping (Double) async -> Void) async throws {
        let w = Int(size.width), h = Int(size.height), frames = Int((seconds * Double(fps)).rounded(.up))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: w * h * 6, AVVideoExpectedSourceFrameRateKey: fps,
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw Failure.encoder(writer.error?.localizedDescription ?? "can't start") }
        writer.startSession(atSourceTime: .zero)

        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = room.scene
        renderer.pointOfView = room.pointOfView
        renderer.isPlaying = true
        let run = job.run, step = 1 / Double(fps)
        var hit = 0
        // the game's view: straight on, the whole course width, scrolling down after the marble (eased, as RunScene does)
        let viewHeight = CourseViewport(size: size).visibleHeight
        var camY = run.position(at: 0).y - viewHeight * 0.3
        for f in 0..<frames {
            if Task.isCancelled { writer.cancelWriting(); throw CancellationError() }
            let t = Double(f) * step, song = t - leadIn
            while hit < run.hits.count, run.hits[hit].time <= song { room.flash(pad: run.hits[hit].pad, at: run.hits[hit]); hit += 1 }
            let p = run.position(at: max(0, min(song, run.duration)))
            camY += (p.y - viewHeight * 0.4 - camY) * (1 - pow(1 - 0.12, step * 60))
            room.update(camY: camY, viewSize: size, playing: true, marbleAt: p, spin: run.spin(at: max(0, song)),
                        marbleVisible: true, step: step)
            let image = renderer.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool, let cg = image.cgImage else { throw Failure.encoder("no frame") }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw Failure.encoder("no pixel buffer") }
            draw(cg, back: back, mark: mark, into: buffer, width: w, height: h)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
                throw Failure.encoder(writer.error?.localizedDescription ?? "frame \(f) not written")
            }
            if f % 15 == 0 { await progress(Double(f) / Double(frames)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure.encoder(writer.error?.localizedDescription ?? "not finished") }
    }

    private static func draw(_ frame: CGImage, back: CGImage?, mark: CGImage?, into buffer: CVPixelBuffer, width w: Int, height h: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        compose(frame, back: back, mark: mark, in: ctx, width: w, height: h)
    }

    /// One video frame: the background (or black), the room's render over it, the logo in the bottom-right corner.
    static func compose(_ frame: CGImage, back: CGImage?, mark: CGImage?, in ctx: CGContext, width w: Int, height h: Int) {
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(UIColor.black.cgColor); ctx.fill(all)
        if let back { ctx.draw(back, in: all) }
        ctx.draw(frame, in: all)
        if let mark {                                             // Core Graphics counts from the bottom
            let m = CGFloat(h) * 0.025, mw = CGFloat(mark.width), mh = CGFloat(mark.height)
            ctx.draw(mark, in: CGRect(x: CGFloat(w) - mw - m, y: m, width: mw, height: mh))
        }
    }

    /// The Marble Beats lettering on a soft dark pill, drawn once.
    @MainActor private static func watermark(height: CGFloat) -> CGImage? {
        guard let title = UIImage(named: "Title"), title.size.height > 0 else { return nil }
        let th = height, tw = title.size.width / title.size.height * th, pad = th * 0.35
        let size = CGSize(width: tw + pad * 2, height: th + pad * 2)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor(white: 0, alpha: 0.35).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
            title.draw(in: CGRect(x: pad, y: pad, width: tw, height: th))
        }.cgImage
    }

    // MARK: picture + sound

    private static func combine(video: URL, audio: URL, into out: URL) async throws {
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio)
        let duration = try await v.load(.duration), audioDuration = try await a.load(.duration)
        let comp = AVMutableComposition()
        guard let vt = try await v.loadTracks(withMediaType: .video).first, let at = try await a.loadTracks(withMediaType: .audio).first,
              let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure.encoder("tracks") }
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: vt, at: .zero)
        try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(duration, audioDuration)), of: at, at: .zero)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { throw Failure.encoder("export") }
        session.outputURL = out
        session.outputFileType = .mp4
        await session.export()
        guard session.status == .completed else { throw Failure.encoder(session.error?.localizedDescription ?? "export failed") }
    }
}

/// The song's sound, mixed offline exactly as the game plays it: every hit's note at its time and loudness, through the
/// same soft limiter as `Synth`.
enum SongMix {
    static let sampleRate = 44100.0

    /// Mono samples, `duration` seconds long; the run's time 0 lands at `offset` seconds.
    static func render(_ run: Run, course: Course, instrument: Instrument, duration: Double, offset: Double = 0,
                       sampleRate: Double = sampleRate) -> [Float] {
        let n = max(0, Int(duration * sampleRate))
        var mix = [Double](repeating: 0, count: n), notes: [String: [Float]] = [:]
        for h in run.hits where course.pads.indices.contains(h.pad) {
            let p = course.pads[h.pad], bar = p.kind != .bumper, midi = Notes.midi(p), key = "\(midi)-\(bar)"
            let s = notes[key] ?? instrument.samples(midi: midi, bar: bar, sampleRate: sampleRate)
            notes[key] = s
            let gain = min(0.36, 0.14 + h.speed / 3600) * 1.3                          // as GameModel schedules and Synth mixes
            let start = Int((h.time + offset) * sampleRate)
            let from = max(0, -start), to = min(s.count, n - start)
            guard from < to else { continue }                                         // the note is outside the clip
            for i in from..<to { mix[start + i] += Double(s[i]) * gain }
        }
        return mix.map { Float(tanh($0 * 0.6)) }
    }

    /// Writes the samples as stereo AAC (.m4a).
    static func write(_ samples: [Float], to url: URL, sampleRate: Double = sampleRate) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { throw VideoExporter.Failure.encoder("audio format") }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                                       AVEncoderBitRateKey: 192_000]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        var i = 0
        while i < samples.count {
            let n = min(8192, samples.count - i)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
                  let channels = buffer.floatChannelData else { throw VideoExporter.Failure.encoder("audio buffer") }
            buffer.frameLength = AVAudioFrameCount(n)
            samples.withUnsafeBufferPointer { src in
                for c in 0..<2 { for k in 0..<n { channels[c][k] = src[i + k] } }
            }
            try file.write(from: buffer)
            i += n
        }
    }                                                             // the file closes (and finishes) here
}

/// A finished video waiting for the share sheet.
struct SharedVideo: Identifiable { let id = UUID(); let url: URL }

/// The system share sheet (Messages, Photos, TikTok, Instagram...).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
