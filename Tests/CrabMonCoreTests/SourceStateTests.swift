import Foundation
import Testing

@testable import CrabMonCore

@Suite struct SourceStateTests {
  @Test func httpStatusMapsToTheErrorTaxonomy() {
    #expect(SourceProblem.forHTTPStatus(401) == .tokenExpired)
    #expect(SourceProblem.forHTTPStatus(403) == .notAvailableForPlan)
    #expect(SourceProblem.forHTTPStatus(429) == .rateLimited)
    #expect(SourceProblem.forHTTPStatus(503) == .transient)
    #expect(SourceProblem.forHTTPStatus(404) == .contractChanged)
    #expect(SourceProblem.forHTTPStatus(200) == nil)
  }

  @Test func everyProblemHasANextStep() {
    for problem in SourceProblem.allCases { #expect(!problem.nextStep.isEmpty) }
  }

  @Test func contractChangedNeedsTwoFailuresAtLeastTwoSecondsApart() {
    var tracker = ContractChangeTracker()
    let t0 = Date(timeIntervalSince1970: 0)
    #expect(tracker.recordParseFailure(at: t0) == false)
    #expect(tracker.recordParseFailure(at: t0.addingTimeInterval(1)) == false)
    #expect(tracker.recordParseFailure(at: t0.addingTimeInterval(3)) == true)
    tracker.recordSuccess()
    #expect(tracker.recordParseFailure(at: t0.addingTimeInterval(10)) == false)
  }
}
