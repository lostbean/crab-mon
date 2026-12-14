import Foundation
import Sparkle

/// Sparkle 2 updates from an EdDSA-signed appcast (brief §4, Distribution). A release build carries a
/// feed URL and the public key in its Info.plist; a source build carries neither, so the updater
/// never starts there. Checking is opt-in: Info.plist turns automatic checks off and the
/// "Check for updates" setting turns them on.
@MainActor
final class Updater {
  private let controller: SPUStandardUpdaterController?

  /// Whether this build can update itself.
  static var isAvailable: Bool {
    let info = Bundle.main.infoDictionary ?? [:]
    let feed = (info["SUFeedURL"] as? String) ?? ""
    let key = (info["SUPublicEDKey"] as? String) ?? ""
    return !feed.isEmpty && !key.isEmpty
  }

  init() {
    controller =
      Self.isAvailable
      ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
      : nil
  }

  func apply(checks: Bool) {
    guard let updater = controller?.updater, updater.automaticallyChecksForUpdates != checks else { return }
    updater.automaticallyChecksForUpdates = checks
  }

  func checkNow() { controller?.checkForUpdates(nil) }
}
