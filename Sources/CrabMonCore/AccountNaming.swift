import Foundation

/// Names new accounts during discovery (brief §5, Discovery): after the profile that expects an
/// account, then after a profile it was only seen in, with the half added. Two accounts never share
/// a name, and a cleared name is stored as none.
public enum AccountNaming {
  public enum Place: Sendable { case code, desktop, both }

  public struct Row: Sendable {
    public let name: String
    public let choices: [(AccountID, Place)]
    public let expected: AccountID?

    public init(name: String, choices: [(AccountID, Place)], expected: AccountID?) {
      self.name = name
      self.choices = choices
      self.expected = expected
    }
  }

  public static func labels(_ rows: [Row], existing: [String: String]) -> [String: String] {
    var labels = cleaned(existing)
    func assign(_ id: AccountID, _ base: String) {
      guard labels[id.raw] == nil else { return }
      let taken = Set(labels.values)
      var name = base
      var n = 2
      while taken.contains(name) {
        name = "\(base) \(n)"
        n += 1
      }
      labels[id.raw] = name
    }
    for row in rows {
      if let expected = row.expected ?? (row.choices.count == 1 ? row.choices[0].0 : nil) {
        assign(expected, row.name)
      }
    }
    for row in rows {
      for (id, place) in row.choices {
        switch place {
        case .both: assign(id, row.name)
        case .code: assign(id, row.name + " (Code)")
        case .desktop: assign(id, row.name + " (Desktop)")
        }
      }
    }
    return labels
  }

  /// Drops names that are empty once trimmed.
  public static func cleaned(_ labels: [String: String]) -> [String: String] {
    labels.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }
}
