# Ideas for unlock and release mechanisms

Not implemented. These are the ideas plus the problems already thought through.

Architecturally each is a new case of `InterruptionMode` (or `StopTrigger`),
shaped like `grantByScan`: **pay some cost, get a release**. The shared
constraint is that **the shield extension cannot run arbitrary code**, so the
flow is always "open the app → do the thing → receive a grant".

## 1 + 2. Guided activity (breathing / stretching) — one mechanism, not two

These are the same thing underneath: **stay in the foreground for N minutes
while the screen shows guidance**. Only the content differs.

```swift
case guidedActivity(kind: GuidedActivityKind, minutes: Int)
enum GuidedActivityKind { case breathing, stretching }
```

**Deliberately unverified.** Someone can obviously put the phone down and stare
into space, but the friction comes from the time cost itself, and that is enough.

**Duration.** Some apps do this in 5 seconds. One full breathing cycle — in for
4, hold 2, out for 6 — takes 12 seconds, so 5 seconds does not even finish an
exhale. The default should be **60–120 seconds**, five to ten cycles.

**Three things the implementation has to handle:**

- **Screen auto-lock** — set `isIdleTimerDisabled = true` for the duration, or
  the screen dims, the app backgrounds, and the timer resets for no visible
  reason.
- **Calls and notifications** — only reset after 3–5 seconds in the background.
  A brief interruption should pause the timer, not restart it.
- **Stretching content has to be written** — three or four movements, each with
  text and a duration, cycled. That is content work, not programming work.

## 3. Step counting (a fourth option, and verifiable)

`CMPedometer`, which needs `NSMotionUsageDescription` and user authorisation.

**The key design decision: count from the moment the request is made.** Querying
"steps in the last N minutes" means the morning commute already clears the bar.

**Background-friendly:** `CMPedometer` can query historical step counts for a
given interval even while the app is backgrounded. So the flow is "press request
→ put the phone away → walk → come back and confirm", with **no need to stare at
the screen while walking**. That is more natural than a guided activity.

**Known trade-offs:** shaking the phone produces fake steps, but shaking it a
hundred times is about as tiring as walking a hundred steps, which is
acceptable. People with limited mobility would be locked out — the emergency
release is an existing escape hatch, but this is worth being aware of.

In effect this is the same thing as putting an NFC tag somewhere far away
(leaving your seat), without having to buy hardware.

## 4. Deposits (deferred; the direction has been corrected)

The original idea was "donate to buy unlock time". **That direction is wrong.**
If money buys time, friction approaches zero for anyone with disposable income,
and "I gave money to charity" is a far more effective excuse to tell yourself
than "I could not be bothered to walk over there" — it could increase usage.

**The corrected direction: the deposit is a penalty for breaking the commitment,
not a currency for buying time.** Stake an amount up front; end the session early
and it is donated. Money as **loss** rather than as **purchase** works through a
completely different mechanism. Beeminder and StickK take this route.

**It is deferred because of scale, not because the direction is wrong.**

The hard problem is **where the money sits**. Holding funds on a user's behalf is
money transmission in most jurisdictions and requires a licence — a compliance
problem, not a technical one.

| Workaround | Problem |
|---|---|
| Stripe pre-authorisation, captured only on failure | Authorisations expire in about 7 days; useless for a long-running profile |
| Charge up front, refund on success | Every refund carries a fee |
| Never touch the money; the user donates and reports it | Unverifiable — but perhaps sufficient? |

All of them need a backend server. Shipping would add App Store rules on top:
fundraising for a third-party non-profit needs Apple's approval and cannot go
through IAP.

## Suggested order

**Guided activity → step counting → deposits.** The first two are entirely local,
touch no money, and raise no compliance questions, so they are usable as soon as
they are written. Deposits can wait until the earlier ones have been lived with
and it is clearer which kind of friction is actually missing.
