# Notes on distribution

**Current decision: personal use only. Not shipping, not charging.** These
findings are written down so that changing that decision later does not mean
researching it all again.

This is not legal advice — it is a set of checkable facts and the practical
obstacles that come up most often. Actually shipping would still be worth
confirming with a lawyer who knows the App Store.

## For personal use there is almost nothing to observe

Foqos is **MIT licensed, Copyright (c) 2024 Ali Waseem**. MIT permits
modification and use, and personal use carries no further obligation. With no
distribution there is no trademark confusion to worry about and no Apple
distribution entitlement to be reviewed for.

Building it yourself, signing it for development, and installing it on your own
registered device is entirely within the licence.

## One thing worth fixing either way

There are **ten hardcoded references to `foqos.app`** in the code — the original
author's domain, which this fork does not own:

- `applinks:foqos.app` in `Foqos/foqos.entitlements`
- nine deep links under `FoqosWidget/` (`https://foqos.app/profile/...`,
  `https://foqos.app/navigate/...`, and the Live Activity `widgetURL`)

**The practical consequence:** associated-domain validation cannot pass, because
this fork's signature does not match the apple-app-site-association file served
by that domain. Links on a widget or Live Activity **may therefore fail to open
the app and instead send Safari to the original author's website**.

That is a functional bug, not only a legal question. The fix is either a custom
URL scheme (`foqos-local://profile/<id>`, say) or a domain you own.

## What would surface if this were ever shipped

**Licence obligations.** MIT requires the original copyright notice and the full
licence text to accompany a distribution — an Acknowledgements screen in the app
covers it. The `CodeScanner` dependency (twostraws) needs its licence confirmed
and listed alongside.

**Trademarks are outside MIT's scope.** MIT licenses the copyright in the code,
not the name or the logo. An app with the same name is already on the App Store.
Changing it means the app name, the `foqos` inside the bundle ID, and all the
sticker artwork — reusing that artwork copies someone else's visual identity.

**Two substantial gates at Apple:**

1. The **distribution** entitlement for `com.apple.developer.family-controls`
   requires a separate application explaining the intended use, plus a review
   that is not guaranteed to pass. Development signing does not need it, which is
   why installing works today; shipping certainly does.
2. Review guideline 4.3 (duplicate or spam apps) — a submission closely
   resembling an existing app gets rejected. The description and screenshots
   would need to lead with the substantive differences: the usage allowance with
   scan-to-unlock, and the dimensional configuration model.

**Also required:** a privacy policy URL and App Store privacy labels. Since all
data stays on the device and in the app group with nothing uploaded, the
declaration is relatively simple.

**Not a legal point, but worth weighing:** the original is free and open source.
Renaming and shipping is lawful, but the convention is to say so in the
description — "based on Foqos by Ali Waseem, MIT licensed".
