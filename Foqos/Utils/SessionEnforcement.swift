import Foundation
import ManagedSettings

/// What starting, releasing and ending a session does to the device.
///
/// It lives in one place because both the app and the monitor extension start
/// and end sessions, and they have to agree. Everything here is scoped to a
/// single profile: no call touches what another running profile is holding.
enum SessionEnforcement {
  /// A session just began for this profile.
  static func begin(
    for profile: SharedData.ProfileSnapshot,
    sessionId: String,
    startedAt: Date
  ) {
    switch profile.method.enforcement {
    case .blockImmediately:
      AppBlockerUtil().activateRestrictions(for: profile)
    case .usageAllowance:
      // Nothing is blocked yet; the monitor shields the apps once the
      // allowance runs out.
      UsageLimitScheduler.begin(for: profile)
    }

    if case .grantByButton(_, let maxCount) = profile.method.interruption {
      SoftUnblockGrantScheduler.stopAll(profileId: profile.id)
      SoftUnblockGrantStore.beginSession(
        sessionId: sessionId,
        profileId: profile.id,
        maximumUnblockCount: maxCount,
        // A profile left running for days would otherwise spend its opens
        // once and never get them back.
        allowanceResetIntervalInHours: 24,
        startedAt: startedAt
      )
    }
  }

  /// A break or pause began: let go of everything except what strict mode
  /// insists on keeping.
  static func suspend(for profile: SharedData.ProfileSnapshot) {
    AppBlockerUtil().deactivateRestrictionsForBreak(for: profile)
  }

  /// Puts back what the session should be holding right now, leaving open
  /// whatever a tap-to-open grant has not finished with. Used when a break or
  /// pause ends and whenever a grant starts or lapses.
  static func resume(for profile: SharedData.ProfileSnapshot) {
    // An allowance profile is shielded by the usage monitor, never from here.
    guard case .blockImmediately = profile.method.enforcement else { return }

    let grants = SoftUnblockGrantStore.activeGrants(for: profile.id)
    AppBlockerUtil().activateSoftUnblockRestrictions(
      for: profile,
      unblockedApplicationTokens: Set(grants.compactMap(\.resource.applicationToken)),
      unblockedCategoryTokens: Set(grants.compactMap(\.resource.categoryToken))
    )
  }

  /// The profile's session is over, however it ended.
  static func end(profileId: UUID) {
    SoftUnblockGrantScheduler.stopAll(profileId: profileId)
    SoftUnblockGrantStore.endSession(profileId: profileId)
    UsageLimitScheduler.end(profileId: profileId)
    AppBlockerUtil().deactivateRestrictions(for: profileId)
  }
}
