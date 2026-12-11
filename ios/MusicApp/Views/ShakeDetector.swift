import UIKit

extension Notification.Name {
    static let musicDeviceDidShake = Notification.Name("com.hjz101.music.deviceDidShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake {
            NotificationCenter.default.post(name: .musicDeviceDidShake, object: nil)
        }
    }
}
