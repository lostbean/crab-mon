/// A profile's global hotkey: a virtual key code and Carbon modifier flags (brief §5, Launch and
/// switch). Hotkeys are optional and never assigned by default.
public struct Hotkey: Hashable, Codable, Sendable {
  public let keyCode: UInt32
  /// Carbon modifier flags: cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000.
  public let modifiers: UInt32
  /// The key's printed character when it was recorded, for display.
  public let key: String

  public static let command: UInt32 = 0x100
  public static let shift: UInt32 = 0x200
  public static let option: UInt32 = 0x800
  public static let control: UInt32 = 0x1000

  public init(keyCode: UInt32, modifiers: UInt32, key: String) {
    self.keyCode = keyCode
    self.modifiers = modifiers
    self.key = key
  }

  /// A global hotkey needs at least one of ⌘, ⌃ or ⌥, so it cannot swallow plain typing.
  public var isUsable: Bool { modifiers & (Self.command | Self.control | Self.option) != 0 }

  /// Display string such as ⌃⌥1.
  public var display: String {
    var text = ""
    if modifiers & Self.control != 0 { text += "⌃" }
    if modifiers & Self.option != 0 { text += "⌥" }
    if modifiers & Self.shift != 0 { text += "⇧" }
    if modifiers & Self.command != 0 { text += "⌘" }
    return text + key.uppercased()
  }
}
