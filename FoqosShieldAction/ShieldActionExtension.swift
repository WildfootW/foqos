import Foundation
import ManagedSettings
import OSLog

private let log = Logger(
  subsystem: "dev.ambitionsoftware.foqos",
  category: "SoftUnblockShieldAction"
)

class ShieldActionExtension: ShieldActionDelegate {
  override func handle(
    action: ShieldAction,
    for application: ApplicationToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    handle(
      action: action,
      target: .application(application),
      completionHandler: completionHandler
    )
  }

  override func handle(
    action: ShieldAction,
    for webDomain: WebDomainToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    completionHandler(.close)
  }

  override func handle(
    action: ShieldAction,
    for category: ActivityCategoryToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    handle(
      action: action,
      target: .category(category),
      completionHandler: completionHandler
    )
  }

  private func handle(
    action: ShieldAction,
    target: ShieldResolver.Target,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    // Asks the same question the shield's configuration asked when it chose
    // what to draw, so the button acts for the profile it was labelled with -
    // and does nothing when another running profile also holds this shut.
    guard action == .primaryButtonPressed,
      let match = ShieldResolver.tapToOpenMatch(for: target)
    else {
      completionHandler(.close)
      return
    }

    // Only a tap-to-open profile mints a grant from the shield button; a
    // scan-to-open one has to be earned in the app.
    guard case .grantByButton(let minutes, _) = match.profile.method.interruption else {
      completionHandler(.close)
      return
    }
    let durationInMinutes = max(minutes, 1)
    let now = Date()
    let grant = SoftUnblockGrant(
      id: UUID(),
      sessionId: match.session.sessionId,
      profileId: match.session.profileId,
      resource: target.resource,
      createdAt: now,
      expiresAt: now.addingTimeInterval(TimeInterval(durationInMinutes * 60))
    )

    guard SoftUnblockGrantStore.issue(grant) else {
      completionHandler(.close)
      return
    }

    do {
      try SoftUnblockGrantScheduler.scheduleGrant(grant)
    } catch {
      SoftUnblockGrantStore.rollbackIssuedGrant(
        id: grant.id,
        sessionId: grant.sessionId
      )
      log.error("Failed to schedule a soft-unblock grant: \(error.localizedDescription)")
    }

    completionHandler(.close)
  }
}
