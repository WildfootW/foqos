import AppIntents
import SwiftData

struct CheckProfileStatusIntent: AppIntent {
  @Dependency(key: "ModelContainer")
  private var modelContainer: ModelContainer

  @MainActor
  private var modelContext: ModelContext {
    return modelContainer.mainContext
  }

  @Parameter(title: "Profile") var profile: BlockedProfileEntity

  static var title: LocalizedStringResource = "Foqos Profile Status"
  static var description = IntentDescription(
    "Check if a Foqos profile is currently active and return the status as a boolean value.")

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
    let strategyManager = StrategyManager.shared

    // Load the running sessions (this syncs scheduled sessions)
    strategyManager.loadActiveSessions(context: modelContext)

    // Several profiles can be running; ask about this one specifically
    let isActive = strategyManager.session(forProfileId: profile.id) != nil

    let dialogMessage =
      isActive
      ? "\(profile.name) is currently active."
      : "\(profile.name) is not active."

    return .result(
      value: isActive,
      dialog: .init(stringLiteral: dialogMessage)
    )
  }
}
