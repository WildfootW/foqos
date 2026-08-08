# Daily usage allowance

A profile normally blocks everything it covers for the whole session. A usage
allowance is the other option: the apps stay usable until they have been used for
a set number of minutes, and only then do they lock. Getting back in costs a scan
of a registered NFC tag or QR code.

This is the difference between "these apps are off limits today" and "these apps
get thirty minutes today, and the thirty-first costs a walk to wherever the tag
is".

## How it is put together

Two independent dimensions of `BlockingMethod` combine to make it:

- `EnforcementMode.usageAllowance(minutes:)` — nothing is shielded when the
  session starts. Usage is measured by a DeviceActivity threshold event, and the
  shield goes up when the allowance is spent.
- `InterruptionMode.grantByScan(minutes:maxCount:)` — a release has to be earned
  by scanning one of the profile's physical unlock items. `maxCount` of `nil`
  means there is no cap on how many times.

The **Daily Allowance** preset wires them together with a schedule: it starts on
the schedule, ends when the schedule ends, allows 30 minutes, and grants 5
minutes per scan without a limit on scans. Every part of that is adjustable, and
either dimension works on its own.

## Setting one up

1. Create a profile and select the apps to meter — Instagram and YouTube as one
   group, say. The allowance is shared across everything in the profile, not per
   app.
2. In **Physical Unlocks**, register an NFC tag or QR code. The QR code can
   encode anything; scan it once to register, then print it and put it somewhere
   inconvenient. Without a registered code there is no way back in, so the app
   refuses to save the profile.
3. In **Daily Usage Limit**, turn the switch on and choose the daily allowance
   and the release length.
4. Save. Nothing needs to be started by hand afterwards.

## What it does day to day

Once the group has been used for the allowance, it locks, and the **Daily
Limits** card on the home screen shows the locked state. To get in: open Foqos →
Daily Limits card → **Scan** → scan the registered tag or code. That grants the
release length, after which it locks again.

The allowance resets when the profile's schedule window restarts, or daily if no
schedule is set. Several profiles can each have their own and run at the same
time.

## Limitations

- **Timing is approximate.** Apple's usage measurement (DeviceActivity) can lag
  by one to several minutes; it is not second-accurate. Re-locking at the end of
  a release window runs through the same scheduler and can also be slightly late.
- **A reboot can desynchronise the schedules.** Opening Foqos once restores them.
- **Allow Mode is not supported.** A profile that permits only the selected apps
  cannot also meter them; the editor reports this rather than saving.
- **Changing the device date bypasses the daily reset.** This feature exists to
  interrupt a habit, not to resist someone attacking their own phone.
