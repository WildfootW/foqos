import FamilyControls
import Foundation
import ManagedSettings

/// Works out which running profile is behind a shield.
///
/// Several profiles can hold the same app shut at once, but a shield has one
/// title and one button. Both shield extensions ask here so that the button
/// the configuration extension draws is the one the action extension honours.
enum ShieldResolver {
  enum Target {
    case application(ApplicationToken)
    case category(ActivityCategoryToken)

    var resource: SoftUnblockResource {
      switch self {
      case .application(let token): return .application(token)
      case .category(let token): return .category(token)
      }
    }
  }

  struct TapToOpenMatch {
    let profile: SharedData.ProfileSnapshot
    let session: SoftUnblockSessionState
  }

  /// Profiles holding the target shut right now, in the order the user keeps
  /// them. A profile that has released the target through a tap-to-open grant
  /// is not one of them.
  static func blockers(
    of target: Target,
    at date: Date = Date()
  ) -> [SharedData.ProfileSnapshot] {
    let snapshots = SharedData.profileSnapshots

    let profiles: [SharedData.ProfileSnapshot] = SharedData.getActiveSharedSessions().compactMap {
      session -> SharedData.ProfileSnapshot? in
      guard let profile = snapshots[session.blockedProfileId.uuidString],
        isEnforcing(profile, session: session, at: date),
        covers(profile, target: target),
        !SoftUnblockGrantStore.hasActiveGrant(
          for: target.resource,
          profileId: profile.id,
          at: date
        )
      else {
        return nil
      }
      return profile
    }

    return profiles.sorted { $0.order < $1.order }
  }

  /// The tap-to-open profile a shield button should act for. Nil when
  /// anything else is also holding the target shut: opening one lock is no
  /// use behind a second one that has no button.
  static func tapToOpenMatch(
    for target: Target,
    at date: Date = Date()
  ) -> TapToOpenMatch? {
    let holding = blockers(of: target, at: date)

    guard !holding.isEmpty else {
      return loneTapToOpenSession(for: target, at: date)
    }

    guard holding.allSatisfy({ canOpenByTap($0, target: target) }) else { return nil }

    for profile in holding {
      if let session = SoftUnblockGrantStore.session(for: profile.id, at: date) {
        return TapToOpenMatch(profile: profile, session: session)
      }
    }

    return nil
  }

  /// Tokens are opaque, and nothing promises they compare equal across
  /// processes. If no running profile could be matched to the target but
  /// exactly one tap-to-open session exists, it is the only candidate - which
  /// is what the shield assumed back when one profile ran at a time.
  private static func loneTapToOpenSession(
    for target: Target,
    at date: Date
  ) -> TapToOpenMatch? {
    let sessions = SoftUnblockGrantStore.activeSessions

    guard sessions.count == 1,
      let session = sessions.first,
      let profile = SharedData.snapshot(for: session.profileId.uuidString),
      canOpenByTap(profile, target: target),
      !SoftUnblockGrantStore.hasActiveGrant(
        for: target.resource,
        profileId: profile.id,
        at: date
      )
    else {
      return nil
    }

    return TapToOpenMatch(profile: profile, session: session)
  }

  private static func canOpenByTap(
    _ profile: SharedData.ProfileSnapshot,
    target: Target
  ) -> Bool {
    guard case .grantByButton = profile.method.interruption else { return false }

    // Allow Mode shields everything by category, and a grant for a whole
    // category there would open far more than the one app that was tapped.
    if profile.enableAllowMode, case .category = target {
      return false
    }

    return true
  }

  /// Whether the profile is holding anything shut at all at this moment.
  private static func isEnforcing(
    _ profile: SharedData.ProfileSnapshot,
    session: SharedData.SessionSnapshot,
    at date: Date
  ) -> Bool {
    guard session.endTime == nil, !session.isReleased else { return false }

    switch profile.method.enforcement {
    case .blockImmediately:
      return true
    case .usageAllowance:
      return UsageLimitState.isLockedToday(profileId: profile.id, at: date)
        && !UsageLimitState.hasActiveGrant(profileId: profile.id, at: date)
    }
  }

  private static func covers(
    _ profile: SharedData.ProfileSnapshot,
    target: Target
  ) -> Bool {
    let selection = profile.selectedActivity

    switch target {
    case .application(let token):
      // Allow Mode never shields an app by its own token, only by category.
      return !profile.enableAllowMode && selection.applicationTokens.contains(token)
    case .category(let token):
      return profile.enableAllowMode || selection.categoryTokens.contains(token)
    }
  }
}
