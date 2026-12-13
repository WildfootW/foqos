import ActivityKit
import Foundation
import SwiftUI

/// One Live Activity per running profile.
///
/// Nothing is remembered here: the system's own list of activities is the
/// record, and each activity carries the id of the profile it belongs to.
class LiveActivityManager: ObservableObject {
  static let shared = LiveActivityManager()

  private init() {}

  private var isSupported: Bool {
    if #available(iOS 16.1, *) {
      return ActivityAuthorizationInfo().areActivitiesEnabled
    }
    return false
  }

  private func activity(for profileId: UUID) -> Activity<FoqosWidgetAttributes>? {
    let id = profileId.uuidString
    return Activity<FoqosWidgetAttributes>.activities.first { $0.attributes.profileId == id }
  }

  func startSessionActivity(session: BlockedProfileSession) {
    // Check if Live Activities are supported
    guard isSupported else {
      print("Live Activities are not supported on this device")
      return
    }

    let profile = session.blockedProfile

    // Check if this profile already has an activity running
    if activity(for: profile.id) != nil {
      print("Live Activity is already running, will update instead")
      updateSessionActivity(session: session)
      return
    }

    if profile.enableLiveActivity == false {
      print("Activity is disabled for profile")
      return
    }

    // Create and start the activity
    let profileName = profile.name
    let message = FocusMessages.getRandomMessage()
    let attributes = FoqosWidgetAttributes(
      name: profileName,
      message: message,
      profileId: profile.id.uuidString
    )
    let contentState = makeContentState(for: session)
    let activityContent = ActivityContent(
      state: contentState,
      staleDate: contentState.expectedEndTime
    )

    do {
      let activity = try Activity.request(
        attributes: attributes,
        content: activityContent,
        pushType: nil
      )
      print("Started Live Activity with ID: \(activity.id) for profile: \(profileName)")
    } catch {
      print("Error starting Live Activity: \(error.localizedDescription)")
    }
  }

  func updateSessionActivity(session: BlockedProfileSession) {
    guard let activity = activity(for: session.blockedProfile.id) else {
      print("No Live Activity to update")
      return
    }

    let updatedState = makeContentState(for: session)
    let updatedContent = ActivityContent(
      state: updatedState,
      staleDate: updatedState.expectedEndTime
    )

    Task {
      await activity.update(updatedContent)
      print("Updated Live Activity with ID: \(activity.id)")
    }
  }

  func updateBreakState(session: BlockedProfileSession) {
    updateSessionActivity(session: session)
  }

  func updatePauseState(session: BlockedProfileSession) {
    updateSessionActivity(session: session)
  }

  func endSessionActivity(profileId: UUID) {
    guard let activity = activity(for: profileId) else {
      print("No Live Activity to end")
      return
    }

    end(activity)
  }

  /// Ends every activity whose profile is not in the given set. A session
  /// can end while the app is in the background, where its activity cannot
  /// be reached; this catches up. It also sweeps away activities from builds
  /// that did not record which profile they belonged to.
  func endActivities(exceptFor activeProfileIds: Set<UUID>) {
    guard isSupported else { return }

    for activity in Activity<FoqosWidgetAttributes>.activities {
      if let profileId = activity.attributes.profileId,
        let uuid = UUID(uuidString: profileId),
        activeProfileIds.contains(uuid)
      {
        continue
      }

      end(activity)
    }
  }

  private func end(_ activity: Activity<FoqosWidgetAttributes>) {
    let completedState = FoqosWidgetAttributes.ContentState(
      startTime: Date.now
    )

    Task {
      await activity.end(
        ActivityContent(state: completedState, staleDate: nil),
        dismissalPolicy: .immediate
      )
      print("Ended Live Activity")
    }
  }

  private func makeContentState(for session: BlockedProfileSession)
    -> FoqosWidgetAttributes.ContentState
  {
    FoqosWidgetAttributes.ContentState(
      startTime: session.startTime,
      expectedEndTime: SessionTimeCalculator.expectedEndTime(for: session),
      isBreakActive: session.isBreakActive,
      breakStartTime: session.breakStartTime,
      breakEndTime: session.breakEndTime,
      usedBreakDurationInSeconds: session.usedBreakDurationInSeconds,
      isPauseActive: session.isPauseActive,
      pauseStartTime: session.pauseStartTime,
      pauseEndTime: session.pauseEndTime
    )
  }
}
