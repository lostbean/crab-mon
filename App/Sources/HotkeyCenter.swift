import AppKit
import Carbon
import CrabMonCore

/// Global hotkeys through Carbon `RegisterEventHotKey` (brief §5, Launch and switch): it needs no
/// Accessibility permission. Handlers run on the main thread.
@MainActor
final class HotkeyCenter {
  static let shared = HotkeyCenter()

  private var refs: [EventHotKeyRef] = []
  private var handlers: [UInt32: () -> Void] = [:]
  private var installed = false
  private static let signature: OSType = 0x4352_4142  // 'CRAB'

  /// Replaces every registration. Returns the hotkeys the system refused (already taken).
  @discardableResult
  func register(_ entries: [(Hotkey, () -> Void)]) -> [Hotkey] {
    installIfNeeded()
    for ref in refs { UnregisterEventHotKey(ref) }
    refs = []
    handlers = [:]
    var refused: [Hotkey] = []
    for (index, entry) in entries.enumerated() where entry.0.isUsable {
      let id = UInt32(index + 1)
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        entry.0.keyCode, entry.0.modifiers, EventHotKeyID(signature: Self.signature, id: id),
        GetApplicationEventTarget(), 0, &ref)
      if status == noErr, let ref {
        refs.append(ref)
        handlers[id] = entry.1
      } else {
        refused.append(entry.0)
      }
    }
    return refused
  }

  fileprivate func fire(_ id: UInt32) { handlers[id]?() }

  private func installIfNeeded() {
    guard !installed else { return }
    installed = true
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), hotkeyCallback, 1, &spec, nil, nil)
  }
}

private func hotkeyCallback(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?)
  -> OSStatus
{
  guard let event else { return OSStatus(eventNotHandledErr) }
  var id = EventHotKeyID()
  let status = GetEventParameter(
    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
    MemoryLayout<EventHotKeyID>.size, nil, &id)
  guard status == noErr else { return status }
  let value = id.id
  MainActor.assumeIsolated { HotkeyCenter.shared.fire(value) }
  return noErr
}

extension Hotkey {
  /// A hotkey from a key-down event, or nil when the key is not usable as a global hotkey.
  init?(event: NSEvent) {
    let flags = event.modifierFlags
    var modifiers: UInt32 = 0
    if flags.contains(.command) { modifiers |= Hotkey.command }
    if flags.contains(.shift) { modifiers |= Hotkey.shift }
    if flags.contains(.option) { modifiers |= Hotkey.option }
    if flags.contains(.control) { modifiers |= Hotkey.control }
    let key = event.charactersIgnoringModifiers ?? ""
    self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, key: key.isEmpty ? "?" : key)
    guard isUsable else { return nil }
  }
}
