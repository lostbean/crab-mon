import Testing

@testable import CrabMonCore

@Test func versionIsSet() {
  #expect(!CrabMonCore.version.isEmpty)
}
