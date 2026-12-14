/// Pure logic for crab-mon: values, transitions and parsers with no side effects.
/// Effects (processes, Keychain, network, file system) live behind protocols so
/// the core can be tested against fixtures.
public enum CrabMonCore {
  public static let version = "0.0.1"
}
