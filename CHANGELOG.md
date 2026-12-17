# Changelog

All notable changes to Flourish are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Planned as 1.3.0 (versionCode 10300), the first App Store release.

### Added

- Assets tab (replaces Accounts): one total of what you own in your currency. Add gold (grams and karat), silver, stocks, currencies, crypto or anything else; each is valued as quantity × live price, or at a price you type (needed for EGX shares and for US shares without an Alpha Vantage key). Prices refresh on opening and on pull, and the share of each type shows under the total. The list starts empty; old holdings and obligations stay in the database and backups.
- Expenses come out of your assets: a currency asset can follow your spending (on by default for the first cash in each currency). Every expense in that currency entered after you set its amount comes out of it and income goes in, so the Assets total drops as you spend; editing, deleting or undoing an entry puts it right, and typing a new amount starts counting again from then. Assets suggests adding your cash until one follows spending.
- Home shows what you spent this month against the same day last month, with a running-total line, then where it went (top five categories, each with its change since the same point last month), then your latest expenses.
- Monthly limit and daily allowance: set a limit from Home or the setup checklist and Home shows what you can still spend today, what is left for the month and the days left.
- Insights › Spending marks every category with its change since the same point last month, or "New".
- Review cards describe each payment ("Groceries at Spinneys", "Money sent to Ahmed"). With AI reading on, the description is the AI's guess from the message and its context, in the app's language, marked with a sparkle; otherwise it is built on the phone from the kind, shop and category. It becomes the entry's note when added.
- The category of a waiting payment is a chip on its card: tap to pick another. The choice is remembered for that shop and applied to its other waiting payments. A guess is marked "Guess", and when nothing fitted the chip asks you to choose instead of filing it under Other.
- Payment cards can be marked as used by someone else (Edit card › Who uses this card), such as a family member's supplementary card. What they spend stays out of your spending, budgets, insights and subscriptions, and the card is labelled in review.
- Whose money: an account can be marked as someone else's (a work card, family money, cash you keep for a friend) when adding it or under Manage account. Its balance stays out of your net worth and totals, and what is spent from or paid into it stays out of your spending, income, budgets, insights and subscriptions. Money moved between it and your own accounts is tracked as a debt: what you put in is owed to you, what you take out you owe, shown on the account and counted in net worth.
- Review: Delete all (menu on Payments to review) clears every detected payment so messages can be scanned again from scratch; entries already in your spending stay and are linked, not added twice.
- An owner-only usage log for the developer's own build: compiled in only with `--dart-define=FLOURISH_USAGE_LOG=true`, it counts screen visits, time per screen and a few named actions per day in a file on the phone. It stores no amounts, names, notes, messages or search text, never leaves the device and is not in backups. Every other build records nothing.
- Subscriptions (Settings › Subscriptions, or the button on Recurring): finds charges at the same merchant that repeat weekly, monthly or yearly at a steady price and are still being charged, shows what they cost per month, flags price changes, and turns one into a recurring entry from its next due date, or hides it.
- Android: scan past text messages for missed payments over 7, 30, 90 or a custom number of days (Find missed payments › Scan your messages). Asks for SMS permission only when you scan; only payment-like messages are read, redacted on the phone, and only payments not already in Flourish are offered, with Add all. Scanning again offers the ones still waiting.
- Split an expense across categories: "Split across categories" under the category grid adds parts with their own category and amount, and the chosen category keeps the rest. Insights, budgets, the category filter in the ledger and the CSV export (one row per part) count each part; foreign-currency entries share their converted value the same way. Deleting a category moves its parts to "Other".
- Insights tab (replaces Wealth) with Spending, Budgets and Goals. Spending shows the month's total with pace, budget and projection, daily bars, categories that open the ledger, a six-month trend, top merchants and how you paid.
- A setup checklist on Home for new users.
- Undo after deleting a transaction or template.

### Changed

- Spending is one pot: adding an expense or income no longer asks for an account, and Transfer is gone from the add sheet. Entries go to your spending account, which is created the first time if you have none; detected payments whose card is unknown go there too. Existing accounts and their entries are kept. Home's net worth card is gone.
- The add sheet shows your seven most-used categories first; More shows the rest.
- First-time shops get a better category guess: past entries at the same shop count however the bank spells it ("CARREFOUR MAADI" is Carrefour), and many more Egyptian shops, restaurants, fuel stations, pharmacies, apps and services are recognised.
- Detected payments already in the ledger, entered by hand or booked from another message, are linked to that entry instead of waiting for review, and confirming one that was entered since links it rather than adding it again. Matching looks in any account of the payment's currency when the card is unknown, compares exact amounts within a day, and never links two messages to the same entry. Undo on a linked payment keeps your entry.
- Mobile operator messages (bundles, bonus minutes, airtime, recharge offers), cashback, points and gifts are no longer read as expenses or income. Operator wallets such as Vodafone Cash still count, and so does a card paying an operator.
- Search finds transactions by amount ("250", "1,500"), names entries without a note by their category, shows cleaner result lines, and opens Assets, Transactions, Budgets, Goals, Categories and Find missed payments. Existing installs rebuild the search index once.
- The + button always opens a new expense; income, template and scan are inside the same sheet. Recent categories come first and none is picked silently.
- Every transaction, including transfers, refunds and foreign purchases, is edited in the same sheet used to add it.
- Tools is folded into Settings (General, Manage, Automation, Import & export, Data, Security & privacy).
- Refreshed light and dark themes, rounded icons, an icon-only bottom bar with animated tab icons, and tabs that keep their scroll position and filters.
- Tabs and Insights chips respond the moment you tap; stepping months keeps the report on screen until the next one is ready.
- Reminders keep amounts off the lock screen.
- Opening or returning to the app no longer re-values every foreign-currency entry one by one while looking for missing exchange rates: on 20,000 entries this check went from 1.3 s to 0.2 s each time, and from 12 s to 1.6 s the first time.
- The automatic daily backup is encrypted off the screen's thread, and waits for 30 seconds without edits (or for you to leave the app) instead of running a second after every change, so saving no longer stutters on large histories.
- A one-time repair of old exchange-rate records no longer rewrites entries that have no rates.
- Home's month totals, Insights and Budgets value a month's entries in one pass, reading accounts and exchange rates once rather than once per entry; Budgets reads only the budget's period instead of every transaction.

### Security

- The app now declares READ_SMS, requested at runtime only for the message scan. Publishing on Google Play needs its SMS permission declaration.
- Exports are written to a private folder and deleted after sharing; the unencrypted backup asks for the device lock; CSV cells are escaped against formula injection.
- Encrypted backups use format v2 (PBKDF2-SHA256, 600,000 rounds, authenticated header, 12-character minimum). Older backups still open.
- Card numbers, IDs and one-time codes are masked on the device before an alert is queued, and alerts waiting for review are kept for at most 30 days.
- AI keys are stored per provider, and AI servers must use HTTPS (plain HTTP only for local addresses).
- Android hides the app in Recents and blocks screenshots while the app lock is on. iPhone keeps data out of iCloud and computer backups, blurs the app-switcher snapshot while locked, and stores keys in the Keychain for this device only.

### Fixed

- Editing an entry from an archived account showed it in the wrong currency, and a template whose account was deleted could not be saved.
- Tablets and unfolded foldables, which Android 16 lets rotate despite the portrait lock, showed every screen stretched edge to edge. The app now sits in a centred column, and the margins dim with sheets and dialogs; tapping them closes the sheet.
- Search kept the feature list from the version you first installed, so upgraded installs showed removed entries such as Tools and missed newer ones.
- Insights crashed for anyone with a saved card.
- The AI provider picker overflowed in Arabic.
- The currency picker, AI provider picker and holdings sheet showed as bare text over the page.

## [1.2.0] - 2026-10-22

Prepared for Google Play (versionCode 10200). Not published as a GitHub release.

### Added

- Settings → About links to the privacy policy.
- Settings → Data offers encrypted backup and restore, next to the unencrypted options.
- Adaptive and themed (Android 13+) launcher icons.

### Changed

- The seven daily backups kept on the phone are now encrypted with a key held in Android's secure key storage. Older unencrypted daily backups are encrypted in place the next time Flourish saves a backup; each one is replaced only after the encrypted copy reads back identical.
- Unencrypted exports are labelled as such. Exporting an unencrypted backup asks first and offers the encrypted backup instead.

- AI no longer reads captured payment alerts in the background unless you turn on "Read unclear alerts automatically" in AI settings and agree to a disclosure that names the provider. Agreement lapses when you switch provider, and you can turn it off at any time. Ask AI and Smart Import still work when you tap them.
- Automatic AI requests always mask card, account and ID numbers, phones, emails and one-time codes, whatever the masking toggle says.
- Smart Import sends only the text you pasted to the AI. Other pending alerts are no longer included.
- The notification-access explanation now says when alerts can leave the phone.
- Flourish data is excluded from Google backup and device-to-device transfer. Use the encrypted backup to move to a new phone.
- "Reset all data" also deletes saved payment alerts, receipt photos, automatic backups, temporary export copies, queued alerts and saved API keys.

### Fixed

- Settings showed version 1.0.0 whatever was installed.
- After a restore or a reset, screens such as the payments-to-review count kept showing old data until the app restarted.

### Upgrade note

- If you had AI turned on before this version, automatic reading of alerts stays off until you agree again in AI settings.

## [1.1.0] - 2026-10-19

### Added

- Android payment detection reads alerts already on screen when the listener connects (after install, update or reboot), so none are missed.
- Smaller Android download: one APK per CPU type (~31 MB for arm64 instead of ~124 MB universal), with text recognition from Google Play services and obfuscated code.
- Detection reads more bank formats: Fawry bills, refunds, 'Transfer of … to …', shop names after 'from'.
- Cards & wallets per account (debit, credit, prepaid, mobile wallet, InstaPay, BNPL) and, on every entry, what paid, the merchant and its source.
- Purchases in another currency with the original price and the bank's foreign-transaction fee as a separate entry; refunds that reduce spending.
- Credit card terms and status: limit, available credit, how much of the limit is used, statement, minimum due, interest estimate, cash advances with fees, and reminders with the minimum due.
- Reports by payment method, card or wallet, currency, and fees and interest paid; CSV export columns for merchant, payment and original amount.
- Payment detection: English/Arabic parser for Egyptian banks and wallets, a review inbox with duplicate detection, merchant category learning and optional automatic adding; Android notification listener and iOS Shortcuts actions.
- Detected payments in USD and other currencies: the Android filter and the parser know foreign codes, symbols and Arabic names; without the bank's EGP figure the charge is estimated at the day's exchange rate plus the card's foreign-transaction fee.
- Payment detection on Android: pick bank and wallet apps from every installed app, before they post an alert; repeat notifications are ignored for 24 hours, even after the app restarts.
- Catch up on the last 7 days: paste last week's bank alerts or import a statement, and Flourish asks only about the payments it doesn't have yet; plus a step-by-step guide for the iPhone Messages and Wallet automations.
- Gemini works with Google's newer `AQ.` API keys (native Gemini API instead of the OpenAI-compatible layer), and Settings › AI Assistant can list the models your key can use.
- Optional AI for unclear payment alerts (DeepSeek, OpenRouter, Groq, Gemini or any OpenAI-compatible server, with your own key): answers are checked against the message, personal data is masked first, and the AI can propose new categories that are only created when you add the payment.
- Smart Import takes many alerts at once and sends them to Payments to review; a screenshot can be kept as the payment's receipt.
- Import from other apps: Money Manager, Wallet, Monefy, Spendee, YNAB, Flourish CSV, bank CSV, OFX/QFX, QIF and Excel, with a review step (account mapping, categories not in Flourish, totals per account), duplicate detection by bank transaction id and possible-duplicate warnings, paired transfers, optional AI column mapping for unknown spreadsheets, and undo.
- PDF bank statements in Import from other apps: the transaction table is read on the phone (date, description, debit/credit or signed amounts, the running balance as a check); password-protected PDFs ask for the password; when no table is recognised and AI is set up, pages can be read by the AI with account numbers, phones, emails and customer lines removed, keeping only rows whose amount is printed on the page. Scanned PDFs get a clear "needs a text PDF" message.
- Arabic screenshots: iOS reads Arabic and English on the phone; on Android, where on-device reading is Latin-only, a screenshot can be read by an image-capable AI model after you agree (off by default, AI settings → Read Arabic screenshots with AI).
- Recurring transfers (card autopay, savings), end dates and editing; a "Cards & wallets" screen; [audit](docs/AUDIT.md) of known issues.

### Changed

- Excel import uses `excel_community`, the maintained fork of `excel`, so the app can use the current `archive` package that PDF import needs.

### Fixed

- Databases upgraded from older versions could become unreadable after adding accounts or transactions (text `created_at` values); they are repaired on open.
- New installs created USD accounts while reporting in EGP; amounts could be booked in the wrong currency when editing; stale exchange rates could be frozen into entries.
- Amount fields now accept Arabic-Indic digits and comma decimals, respect 0- and 3-decimal currencies, and no longer fail on a blank transfer fee.
- Pausing and resuming a recurring payment no longer back-fills the paused months; one failing rule no longer blocks the rest; missed auto-income months are posted once.
- Transfers no longer create "Transfer transfer" categories; Home, Budgets and Reports agree on what is a transfer; deleting a category can no longer hide spending.
- Credit card debt is shown and entered as the amount owed; undo restores the full entry; accounts with history are archived instead of deleted.

## [1.0.0] - 2026-10-15

### Added

- Multi-account tracking (bank, cash, e-wallet, credit) with categories, budgets, goals, and recurring transactions.
- **Home** dashboard with known net worth, month cash flow, and quick actions.
- **Ledger** with calendar views, filters, and swipe actions on transactions.
- **Wealth** workspace: holdings, obligations, reports, and tools (FX overrides, encrypted backup, spreadsheet import/export).
- Multi-currency reporting with decimal-safe `Amount` handling and documented FX/price feeds.
- Island-style bottom navigation with context-aware **+** add sheets.
- Smart import from shared notification text; Android share intents and iOS share extension.
- Local-first SQLite (Drift) storage, JSON and encrypted backup paths.
- Light, dark, and system themes with bundled Manrope / Space Grotesk fonts.
- Widget, finance, and integration tests; CI workflow for analyze and test.

### Changed

- Rebrand to **Flourish** (`com.flourish.app`) with updated icons and typography.
- Replaced legacy analytics screen with Wealth reporting flows.

### Security

- Encrypted backups use AES-256-GCM with PBKDF2; optional device biometric lock.
- Release Android builds require an explicit keystore (no debug signing for release).

[Unreleased]: https://github.com/Basta97/Flourish/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/Basta97/Flourish/releases/tag/v1.1.0
[1.0.0]: https://github.com/Basta97/Flourish/releases/tag/v1.0.0
