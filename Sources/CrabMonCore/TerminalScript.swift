/// The `.command` file "Open terminal" writes for a profile (brief §5, Launch and switch).
/// It sets CLAUDE_CONFIG_DIR for a non-default profile, clears it for the default profile, and
/// starts the user's login shell in their home folder.
public enum TerminalScript {
  public static func contents(for code: CodeHalf, profileName: String) -> String {
    let config: String
    if code.isDefault {
      config = "unset CLAUDE_CONFIG_DIR"
    } else {
      config = "export CLAUDE_CONFIG_DIR=" + quote(code.configDirStrings.first ?? code.path)
    }
    return """
      #!/bin/sh
      # Written by crab-mon for the profile \(oneLine(profileName)). crab-mon rewrites this file.
      \(config)
      cd "$HOME" || exit 1
      printf '\\033]0;%s\\007' \(quote("Claude · " + oneLine(profileName)))
      exec "${SHELL:-/bin/zsh}" -l

      """
  }

  /// Single-quotes a value for sh: nothing inside is expanded.
  public static func quote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
  }

  static func oneLine(_ text: String) -> String {
    String(text.map { $0.isNewline ? " " : $0 })
  }
}
