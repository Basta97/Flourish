# Platforms (Android & iOS)

Flourish uses a **single Flutter UI** on both platforms. There are no separate Android/iOS screen implementations in Dart; differences are system chrome, transitions, and native entry points for import.

## Shared UI

- `MaterialApp` with custom theme (`lib/core/theme/`)
- Island bottom navigation (`ScaffoldWithNavBar` in `app_router.dart`)
- iOS-style pull-to-refresh (`CupertinoSliverRefreshControl`) and bouncing scroll physics on **both** platforms
- Bundled **Manrope** and **Space Grotesk** fonts (no runtime font download)

## Intentional platform differences

| Behavior | Android | iOS |
|----------|---------|-----|
| Push route animation | Material fade-forward | Cupertino slide |
| System insets | Status + gesture/nav bar | Status + home indicator |
| Tap feedback | Material ink ripple (more visible) | Same theme, subtler feel |

## Android

- **Package:** `com.flourish.app`
- **Import:** `ACTION_SEND` for `text/plain` and `image/*` opens the app for review (OCR via ML Kit for images; Latin script only).
- **Payment detection:** `detect/PaymentNotificationListener.kt` is a `NotificationListenerService`. Once the person turns detection on and grants notification access (Settings › Payment detection › Grant), it reads the newest message of notifications from messaging apps (Google/Samsung/AOSP Messages, where bank SMS arrive) and from the bank or wallet apps the person ticks (from apps seen posting money-like alerts, or from all launchable apps, visible through a launcher `<queries>` entry). A pre-filter keeps only text with an amount and a currency (EGP, USD, EUR, SAR and other ISO codes, symbols such as $ € £ ¥, and Arabic names such as جنيه / دولار / ريال) and never stores one-time codes. A re-posted or updated notification queues once: hashes of queued alerts are kept for 24 hours (`RecentAlerts.kt`, private preferences, never the text). Messages wait in `filesDir/detection/queue.jsonl` until the app moves them into the inbox (`flourish/detection` channel); in the background one summary notification opens the inbox.
  - `READ_SMS` (no `RECEIVE_SMS`) is asked for only when the person scans past messages (Find missed payments › Scan your messages, 7/30/90 or a custom number of days). `detect/SmsReader.kt` reads the SMS inbox from that date, keeps only messages that pass the same pre-filter, redacts them like queued alerts, and hands them to `CatchUpService.fromMessages`, which offers only payments not already in the ledger. Google Play requires a permissions declaration for `READ_SMS` (the "SMS-based money management" exception); new messages still arrive through the notification listener.
  - On Android 13+ a sideloaded APK must first allow restricted settings (App info › ⋮ › Allow restricted settings) before notification access can be granted.
  - Some manufacturers (Xiaomi, Huawei, Samsung) stop background services aggressively; exempt Flourish from battery optimisation if alerts are missed. Muted SMS threads post no notification and cannot be read.
- **Permissions:** Internet (feeds), biometrics, notifications, boot completed (scheduled reminders); notification-listener access is granted in system settings.
- **Release signing:** `android/key.properties` — see [RELEASE.md](RELEASE.md).

## iOS

- **Share extension:** `ios/FlourishShareExtension/` forwards shared text and images (Vision OCR, Arabic where supported) into the main app via app group storage (`SharedImportStore.swift`).
- **Payment detection:** iOS does not let apps read SMS or notifications, so Shortcuts hands them over. `FlourishShortcuts.swift` provides *Import Transaction Text* (for a Messages automation: "Message contains EGP", Run Immediately, plus a separate automation for LE and one each for جنيه, ج.م and any foreign currency the bank writes, e.g. USD / دولار / EUR / SAR) and *Log Card Payment* (for a Wallet "Transaction" automation, Apple Pay only). Both run without opening the app, append to a JSON-lines queue in the app group container (`SharedImportStore`, coordinated writes), and post a notification that opens the inbox. *Open Payments to Review* opens the inbox.
- **Scene:** `SceneDelegate.swift` serves the `flourish/imports` (share drafts, OCR) and `flourish/detection` (queue peek/ack, pending route) channels. The `flourish/widgets` channel publishes widget snapshots and consumes `flourish://widget/{home,add,template}` actions.
- **Face ID:** Usage string in `Info.plist` for app lock.
- **Pods:** `ios/Podfile` / `Podfile.lock` — run `pod install` after dependency changes.

## Parity checklist for QA

When verifying a build on both platforms:

1. Home net worth card, month stats, island nav, and add sheet from each tab
2. Ledger filters and transaction swipe actions
3. Wealth tabs: Holdings, Obligations, Reports
4. Settings: theme, backup/restore, reporting currency
5. Import path: share text (Android intent vs iOS share sheet)
6. Payment detection: Android notification access + a real bank SMS and bank-app alert in English and Arabic; iOS Messages and Wallet automations; notification tap opens the inbox; confirm, edit, dismiss
7. Cards & wallets, credit card panel (limit, minimum due), foreign-currency purchase with FX fee
8. Device auth lock (biometric / passcode)

Screenshots for manual regression live in [verification/](verification/).

## Home screen widgets

Android provides Monthly summary and Quick add through native RemoteViews; iPhone provides the same through the FlourishWidgets WidgetKit extension (iOS 15.5+). Add them from the phone's widget gallery. Tools includes setup instructions.

The app publishes the same reporting-month totals shown on Home to a minimal native snapshot after financial/settings changes, restore, and resume. Native widgets do not open SQLite or write transactions. A period-boundary timeline/alarm stops presenting an old month's totals as current; open Flourish to calculate fresh totals. Updates follow OS scheduling, so the last-updated timestamp indicates freshness. Missing exchange rates are flagged by a refresh hint.

App lock or Hide amounts omits income/spending from the shared snapshot. The widget remains masked even after an in-app unlock while app lock is enabled. Quick actions queue once, authenticate through the existing app lock, and open a reviewed transaction or template form. iOS uses the existing App Group and the `flourish://widget/{home,add,template}` URL scheme; Android uses explicit activity intents.
