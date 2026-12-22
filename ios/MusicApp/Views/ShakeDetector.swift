import MusicCore
import UIKit

extension Notification.Name {
    static let musicDeviceDidShake = Notification.Name("com.hjz101.music.deviceDidShake")
}

private extension UIView {
    var hasActiveTextInputFirstResponder: Bool {
        if isFirstResponder && (self is UITextInput || self is UITextField || self is UITextView) {
            return true
        }
        return subviews.contains { $0.hasActiveTextInputFirstResponder }
    }
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        let shakeAllowed = UserDefaults.standard.bool(forKey: AppEnvironment.shakeToSkipKey)
            || SleepEnhancementController.shared.shakeToExtendEnabled
        guard motion == .motionShake,
              isKeyWindow,
              shakeAllowed,
              !hasActiveTextInputFirstResponder else {
            return
        }
        NotificationCenter.default.post(name: .musicDeviceDidShake, object: nil)
    }
}
