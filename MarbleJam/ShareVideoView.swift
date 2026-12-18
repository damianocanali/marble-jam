import AVKit
import Photos
import SwiftUI

/// Where a finished video goes: Photos, Instagram, YouTube, or anything else through the system share sheet.
/// Shown only after the grown-up question. Nothing is uploaded by the app itself: Instagram and YouTube get the video
/// from Photos, in their own apps, where the grown-up posts it.
enum VideoDestination {
    enum Failure: Error { case notAllowed, notSaved }

    /// Saves the video to Photos (add-only permission) and returns its Photos id.
    static func saveToPhotos(_ url: URL) async throws -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.notAllowed }
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        try await PHPhotoLibrary.shared().performChanges {
            box.id = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)?.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw Failure.notSaved }
        return id
    }

    /// Instagram opens on the saved video, ready to post as a Reel, a story or a post.
    static func instagram(photosID id: String) -> URL? {
        var c = URLComponents(string: "instagram://library"); c?.queryItems = [URLQueryItem(name: "LocalIdentifier", value: id)]
        return c?.url
    }
    static let youtube = URL(string: "youtube://")!
}

struct ShareVideoView: View {
    let url: URL
    let onDone: () -> Void
    @State private var player: AVPlayer
    @State private var note: String?
    @State private var busy = false
    @State private var savedID: String?
    @State private var showingMore = false

    private let ink = Color(red: 0.95, green: 0.96, blue: 1)
    private let muted = Color(red: 0.6, green: 0.65, blue: 0.78)

    init(url: URL, onDone: @escaping () -> Void) {
        self.url = url; self.onDone = onDone
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("🎬 Your video is ready").font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(ink)
            VideoPlayer(player: player)
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxHeight: 360)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .onAppear { player.play() }
                .onDisappear { player.pause() }
            VStack(spacing: 10) {
                destination("Save to Photos", symbol: "photo.on.rectangle.angled", primary: true) { _ in
                    note = "Saved to Photos ✓"
                }
                HStack(spacing: 10) {
                    destination("Instagram", symbol: "camera.circle.fill") { id in
                        guard let link = VideoDestination.instagram(photosID: id), await UIApplication.shared.open(link) else {
                            note = "Saved to Photos. Instagram isn't on this phone."; return
                        }
                        note = "Saved to Photos ✓"
                    }
                    destination("YouTube", symbol: "play.rectangle.fill") { _ in
                        if await UIApplication.shared.open(VideoDestination.youtube) {
                            note = "Saved to Photos. In YouTube, tap + then Short and pick the video."
                        } else {
                            note = "Saved to Photos. Get the YouTube app to post it."
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button { showingMore = true } label: { Label("More…", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(Chip())
                    Button("Done", action: onDone).buttonStyle(Chip())
                }
            }
            .disabled(busy)
            if let note {
                Text(note).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(muted)
                    .multilineTextAlignment(.center).transition(.opacity)
            }
        }
        .padding(20)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.06, green: 0.07, blue: 0.12).ignoresSafeArea())
        .sheet(isPresented: $showingMore) { ShareSheet(items: [url]).presentationDetents([.medium, .large]) }
    }

    /// A button that saves the video to Photos first (once), then does `then` with its Photos id.
    private func destination(_ title: String, symbol: String, primary: Bool = false,
                             then: @escaping @MainActor (String) async -> Void) -> some View {
        Button {
            busy = true
            Task { @MainActor in
                defer { busy = false }
                do {
                    let id: String
                    if let savedID { id = savedID } else { id = try await VideoDestination.saveToPhotos(url); savedID = id }
                    await then(id)
                } catch VideoDestination.Failure.notAllowed {
                    note = "Marble Beats needs permission to add to Photos: Settings › Marble Beats › Photos."
                } catch {
                    note = "Couldn't save the video. Please try again."
                }
            }
        } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity)
        }
        .buttonStyle(Chip(primary: primary))
    }
}
