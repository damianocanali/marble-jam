import Foundation

/// Which look the game is drawn in: the 3D studio room, or the classic flat 2D look.
enum Look {
    /// The player's choice (true: 3D studio, the default). The same key DEBUG builds always used, so nothing changes for anyone.
    static let key = "renderer.3d"

    /// 3D unless the player chose Classic 2D, or the phone is in Low Power Mode: 2D uses far less battery, and the
    /// game goes back to 3D by itself when Low Power Mode ends.
    static func uses3D(prefers3D: Bool, lowPower: Bool) -> Bool { prefers3D && !lowPower }

    static var lowPowerNow: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
}
