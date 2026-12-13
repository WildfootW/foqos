import Combine
import FamilyControls
import Foundation

class AlertsManager: ObservableObject {
  static let shared = AlertsManager()

  @Published var alerts: [HomeAlert] = []
  @Published var selectedAlert: HomeAlert?

  func refreshAlerts(
    profiles: [BlockedProfiles],
    authorizationStatus: AuthorizationStatus
  ) {
    var updatedAlerts: [HomeAlert] = []

    if authorizationStatus != .approved {
      updatedAlerts.append(
        HomeAlert(
          type: .screenTimeAccess,
          title: "Screen Time access needed",
          message: "Blocking is paused until access is restored.",
          detailMessage:
            "Foqos needs Screen Time access to block apps and websites. Grant access again to restore blocking.",
          primaryActionTitle: "Allow Screen Time Access",
          iconName: "exclamationmark.shield.fill"
        ))
    }

    updatedAlerts.append(
      contentsOf:
        profiles
        .filter { $0.scheduleIsOutOfSync }
        .map { profile in
          HomeAlert(
            type: .scheduleOutOfSync(profileId: profile.id),
            title: "Schedule needs repair",
            message: "\(profile.name)'s schedule is not running.",
            detailMessage:
              "\(profile.name)'s schedule is saved, but iOS is no longer monitoring it. This usually can happen when you combine foqos with other blocking apps, recommended to turn those apps off.",
            primaryActionTitle: "Fix Schedule",
            iconName: "calendar.badge.exclamationmark"
          )
        }
    )

    alerts = updatedAlerts
    clearSelectedAlertIfResolved()
  }

  func present(_ alert: HomeAlert) {
    selectedAlert = alert
  }

  func disabledReason(
    for alert: HomeAlert,
    profiles: [BlockedProfiles]
  ) -> String? {
    switch alert.type {
    case .screenTimeAccess:
      return nil
    case .scheduleOutOfSync(let profileId):
      if profile(with: profileId, in: profiles) == nil {
        return "The affected profile could not be found."
      }

      // Re-registering a schedule only concerns its own profile, so nothing
      // else that is running stands in the way.
      return nil
    }
  }

  func canRunPrimaryAction(
    for alert: HomeAlert,
    profiles: [BlockedProfiles]
  ) -> Bool {
    return disabledReason(for: alert, profiles: profiles) == nil
  }

  func runPrimaryAction(
    for alert: HomeAlert,
    profiles: [BlockedProfiles],
    requestAuthorizer: RequestAuthorizer,
    onScheduleRepaired: () -> Void
  ) {
    guard canRunPrimaryAction(for: alert, profiles: profiles) else {
      return
    }

    switch alert.type {
    case .screenTimeAccess:
      requestAuthorizer.requestAuthorization()
    case .scheduleOutOfSync(let profileId):
      guard let profile = profile(with: profileId, in: profiles) else { return }
      DeviceActivityCenterUtil.scheduleTimerActivity(for: profile)
      onScheduleRepaired()
    }
  }

  private func clearSelectedAlertIfResolved() {
    guard let selectedAlert else { return }
    if !alerts.contains(where: { $0.id == selectedAlert.id }) {
      self.selectedAlert = nil
    }
  }

  private func profile(with id: UUID, in profiles: [BlockedProfiles]) -> BlockedProfiles? {
    return profiles.first { $0.id == id }
  }
}
