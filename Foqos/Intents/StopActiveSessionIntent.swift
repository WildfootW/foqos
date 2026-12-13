import AppIntents
import SwiftData

struct StopActiveSessionIntent: AppIntent {
  @Dependency(key: "ModelContainer")
  private var modelContainer: ModelContainer

  @MainActor
  private var modelContext: ModelContext {
    return modelContainer.mainContext
  }

  static var title: LocalizedStringResource = "Stop Active Foqos Session"
  static var description = IntentDescription(
    "Attempts to stop every currently active Foqos session."
  )

  static var openAppWhenRun: Bool = false

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
    let strategyManager = StrategyManager.shared

    // Load the running sessions
    strategyManager.loadActiveSessions(context: modelContext)

    let runningProfiles = strategyManager.activeSessions.map { $0.blockedProfile }
    guard !runningProfiles.isEmpty else {
      return .result(value: true, dialog: "No active Foqos session to stop")
    }

    // Several profiles can be running. Stop every one that allows it, and
    // say which ones refused.
    var stoppedNames: [String] = []
    var refusedNames: [String] = []

    for blockedProfile in runningProfiles {
      if blockedProfile.disableBackgroundStops {
        refusedNames.append(blockedProfile.name)
        continue
      }

      strategyManager.stopSessionFromBackground(
        blockedProfile.id,
        context: modelContext
      )
      stoppedNames.append(blockedProfile.name)
    }

    if stoppedNames.isEmpty {
      let names = refusedNames.joined(separator: ", ")
      return .result(value: false, dialog: "Background stop disabled for profile: \(names)")
    }

    var message = "Stopped profile: \(stoppedNames.joined(separator: ", "))"
    if !refusedNames.isEmpty {
      message += ". Background stop disabled for: \(refusedNames.joined(separator: ", "))"
    }

    return .result(value: refusedNames.isEmpty, dialog: .init(stringLiteral: message))
  }
}
