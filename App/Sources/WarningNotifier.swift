import CrabMonCore
import Foundation
import UserNotifications

/// Opt-in notifications for open warnings (brief §5, UI), for when the menu bar hides crab-mon.
/// Each open warning is posted once per launch; a dismissed warning is not posted.
@MainActor
final class WarningNotifier {
  private var posted: Set<String> = []
  private var asked = false

  func update(model: AppModel) {
    guard model.notifyWarnings else { return }
    let center = UNUserNotificationCenter.current()
    if !asked {
      asked = true
      center.requestAuthorization(options: [.alert]) { @Sendable _, _ in }
    }
    for warning in model.openWarnings where !posted.contains(warning.key) {
      posted.insert(warning.key)
      let name = model.profiles.first { $0.id == warning.profileID }?.name ?? "Profile"
      let text = warning.message(profileName: name, label: model.label)
      let content = UNMutableNotificationContent()
      content.title = text.title
      content.body = text.fix
      center.add(UNNotificationRequest(identifier: warning.key, content: content, trigger: nil))
    }
  }
}
