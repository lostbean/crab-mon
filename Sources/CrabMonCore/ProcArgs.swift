/// A process's executable path and argv, parsed from a KERN_PROCARGS2 buffer.
/// The buffer also carries the environment, which holds tokens on Claude processes; the parser stops
/// after argc arguments and never reads, keeps or returns it (brief §4, Secrets; §5, Sessions).
public struct ProcArgs: Equatable, Sendable {
  public let executablePath: String
  public let argv: [String]

  public init(executablePath: String, argv: [String]) {
    self.executablePath = executablePath
    self.argv = argv
  }

  /// Returns nil for a malformed or truncated buffer.
  public static func parse(_ bytes: [UInt8]) -> ProcArgs? {
    guard bytes.count >= 4 else { return nil }
    let argc = bytes[0..<4].enumerated().reduce(Int32(0)) { $0 | Int32($1.element) << (8 * $1.offset) }
    guard argc >= 0, argc < 4096 else { return nil }
    var index = 4
    guard let exec = readCString(bytes, &index) else { return nil }
    var argv: [String] = []
    argv.reserveCapacity(Int(argc))
    while argv.count < Int(argc) {
      while index < bytes.count, bytes[index] == 0 { index += 1 }
      guard index < bytes.count, let arg = readCString(bytes, &index) else { return nil }
      argv.append(arg)
    }
    return ProcArgs(executablePath: exec, argv: argv)
  }

  /// The value of a `--flag=value` argument, which arrives as a single argv element.
  public func flagValue(_ flag: String) -> String? {
    let prefix = flag + "="
    return argv.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
  }

  private static func readCString(_ bytes: [UInt8], _ index: inout Int) -> String? {
    let start = index
    while index < bytes.count, bytes[index] != 0 { index += 1 }
    guard index < bytes.count else { return nil }
    let value = String(decoding: bytes[start..<index], as: UTF8.self)
    index += 1
    return value
  }
}
