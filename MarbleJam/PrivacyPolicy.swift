import Foundation

/// The game's public web pages and contact address, also entered in App Store Connect.
enum AppLinks {
    static let email = "support@marblebeats.com"
    static let support = URL(string: "https://marblebeats.com/support/")!
    static let privacy = URL(string: "https://marblebeats.com/privacy/")!
}

/// The privacy policy, shown inside the app (Account screen) so it can be read offline. The web page says the same.
enum PrivacyPolicy {
    static let updated = "November 25, 2026"

    static let text = """
    Marble Beats does not collect any personal information. There are no accounts of our own, and no ads, analytics, \
    tracking or servers, and nothing you make or do in the game is sent to us.

    Your songs, stars and chosen marble
    These stay on your device. If you're signed in to iCloud, they're also kept in your own iCloud account so they appear \
    on your other devices. That data belongs to your Apple account; we can't see it. You can delete it by deleting your \
    songs in the game, or in Settings › [your name] › iCloud.

    Game Center
    If you choose to sign in to Game Center on the Account screen, your total stars and the worlds you finish are sent to \
    Apple's Game Center for the leaderboard and achievements, under your Game Center name. Game Center is Apple's service \
    and follows Apple's privacy policy. Nothing is sent if you don't sign in.

    Reminders
    If you turn on reminders, they are made and kept on your device; nothing is sent anywhere. You can turn them off \
    on the Account screen or in Settings.

    Videos
    "Share a video" makes a video of your song on your device: the game draws it and adds the song's music. Nothing is \
    recorded from the screen, camera or microphone. The video stays on your device until you choose where to send or \
    save it, and the app asks a grown-up first.

    Purchases
    Marble packs are optional in-app purchases handled by Apple. We never see your payment details; Apple only tells the \
    app which packs you own.

    Children
    Marble Beats is made for the whole family. Because we don't collect personal information from anyone, we don't \
    collect it from children either. Purchases and sharing are behind a grown-up question, and Apple's Ask to Buy works as usual.

    Changes
    If this policy ever changes, the new version will be in the app and on our website before the change takes effect.

    Questions
    Email \(AppLinks.email), or visit \(AppLinks.support.absoluteString)
    """
}
