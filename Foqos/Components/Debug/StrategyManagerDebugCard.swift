import SwiftUI

struct StrategyManagerDebugCard: View {
  @ObservedObject var strategyManager: StrategyManager

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      // Blocking Status
      Group {
        DebugRow(label: "Is Blocking", value: "\(strategyManager.isBlocking)")
        DebugRow(
          label: "Running Sessions",
          value: "\(strategyManager.activeSessions.count)"
        )
        ForEach(strategyManager.activeSessions, id: \.id) { session in
          DebugRow(
            label: session.blockedProfile.name,
            value: sessionSummary(for: session)
          )
        }
      }

      Divider()

      // Timer Info
      Group {
        DebugRow(label: "Timer Active", value: "\(strategyManager.timer != nil)")
      }

      Divider()

      // UI State
      Group {
        DebugRow(
          label: "Show Custom Strategy View",
          value: "\(strategyManager.showCustomStrategyView)"
        )
        DebugRow(label: "Error Message", value: strategyManager.errorMessage ?? "nil")
      }

      Divider()

    }
  }

  private func sessionSummary(for session: BlockedProfileSession) -> String {
    var parts = [DateFormatters.formatDuration(strategyManager.elapsedTime(for: session))]

    if session.isPauseActive {
      parts.append("paused")
    }
    if session.isBreakActive {
      parts.append("on break")
    }

    let emergencyLeft = strategyManager.getRemainingEmergencyUnblocks(
      for: session.blockedProfile)
    parts.append("\(emergencyLeft) emergency left")

    return parts.joined(separator: ", ")
  }
}

#Preview {
  let strategyManager = StrategyManager.shared

  return StrategyManagerDebugCard(strategyManager: strategyManager)
    .padding()
}

#Preview("With Error") {
  let strategyManager = StrategyManager.shared
  strategyManager.errorMessage = "Failed to scan NFC tag"

  return StrategyManagerDebugCard(strategyManager: strategyManager)
    .padding()
}
