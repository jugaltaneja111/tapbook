# Tapbook

Tapbook is an iPhone and iPad expense tracker. You type an amount, pick a category, and save. It keeps more than one wallet, a monthly budget that can start on your salary day, and the history on the phone. There is no account, no ads, and no subscription.

The log screen is the home screen: a wallet pill, a large amount, category chips, a note, a credit toggle for refunds, and a keypad. History groups each day and can filter by today, this week, this budget cycle, or everything. Analytics shows the cycle, the budget left, a category breakdown, and a year of months.

## Download the app

1. Open the [Releases page](https://github.com/jugaltaneja111/tapbook/releases).
2. Open the latest release, named **Tapbook 1.1.0**.
3. Under **Assets**, download **Tapbook.ipa**.

That file is not signed with a paid Apple certificate. [Sideloadly](https://sideloadly.io), Feather, ESign, or Flarestore signs it when you install it. You do not need a paid Apple Developer account for Sideloadly.

You can also download the same file from a green GitHub Actions run: open the **Actions** tab, open **Build unsigned IPA**, open a successful run, and download the **Tapbook-ipa** artifact. The Releases page is the easier place.

## Install with Sideloadly

You need a computer, a USB cable, and a free Apple ID that you control. Turn on two-factor authentication for that Apple ID if it is not already on. Sideloadly asks Apple for the password and the verification code. Tapbook never sees them.

1. Install Sideloadly from [sideloadly.io](https://sideloadly.io). On Windows, if the iPhone does not appear, install **iTunes from Apple’s website**, not the Microsoft Store copy, then restart and connect the phone. Tap **Trust** on the iPhone.
2. On the iPhone, turn on Developer Mode when you can: **Settings → Privacy & Security → Developer Mode**. The switch often appears only after the first install. Turn it on, restart, and confirm.
3. Drag **Tapbook.ipa** into Sideloadly and choose the iPhone.
4. Open the advanced options.
   - Leave **Remove Extensions** unchecked. The widgets are an extension. Removing them deletes the Home Screen and Lock Screen widgets.
   - Set a bundle ID you can remember, for example `com.yourname.tapbook`. Use the **same** one every time you re-sign. A different bundle ID is a different app, and the old expenses stay with the old install.
5. Enter the Apple ID and start the install. Type the verification code Apple shows on your other devices.
6. On the iPhone: **Settings → General → VPN & Device Management**. Tap the Apple ID, then **Trust**.
7. Open Tapbook once. That registers the Shortcuts action and creates the starting wallets and categories.

### Feather, ESign, and Flarestore

These signers use a certificate and a provisioning profile. The profile often rewrites the bundle ID and the App Group (for example `group.<hash>.1`) and gives the app a wildcard keychain group.

- Keep the widget extension. Do not strip PlugIns.
- Tapbook reads the embedded profile at launch and uses the App Group it finds, so the app and the widget open the same database after the rewrite.
- If the signer removes App Groups but leaves keychain sharing, the widget shows the latest totals from the keychain. The full history stays in the app.
- If a signer removes both, Tapbook still opens. Settings → About says **This app only**.
- Settings → About always shows the storage mode that is actually in use: **Shared folder**, **Keychain**, or **This app only**.

## Every 7 days

A free Apple ID signature lasts **7 days**. After that, Tapbook stops opening until you sign it again.

Install the same **Tapbook.ipa** again with the **same Apple ID** and the **same bundle ID**. Do not delete Tapbook first. Installing over the existing app keeps the expenses. A paid Apple Developer account makes the signature last up to a year. Tapbook itself does not require one.

## Log an expense

Open the **Log** tab. It is the middle tab and the one Tapbook opens on.

1. Tap a wallet. Tapbook remembers the last one.
2. Type the amount on the keypad. The symbol follows the currency in Settings. The default is Indian rupees (₹).
3. Tap a category.
4. Add a note if you want one.
5. Turn on **Credit** for a refund or money coming in. Credits are green and are subtracted from the day’s net, the cycle spend, and the budget.
6. Leave the date on **Today**, or choose **Yesterday** or **Pick Date**.
7. Tap **Save**.

In History, swipe right to edit the amount, category, wallet, note, credit flag, or date. Swipe left and confirm to delete. An Undo banner puts it back.

## Wallets, categories, and the salary day

Settings is the gear on every tab.

- **Wallets.** Cash, Bank / UPI, and Credit Card are already there. Add, rename, recolour, reorder, archive, or delete wallets. One wallet is the default. Deleting a wallet that still has expenses is refused; archive it instead. History and Analytics can show every wallet or just one.
- **Categories.** Food, Transport, Groceries, Shopping, Bills, Health, Entertainment, and Other are the starter set. Add as many as you want.
- **Budget.** Set a monthly amount, or leave it empty. Choose whether that amount is for all wallets together or whether each wallet has its own amount.
- **Cycle start.** Pick a day from 1 to 28, such as the day you are paid. “This Month”, budget left, the daily average, and the month-end projection all use that day. The day stops at 28 so February, including non-leap years, still has a start day. A cycle that starts on 28 January runs through 27 February.

## Analytics, CSV, and backup

Analytics has Week, Month, and Year, plus the wallet filter.

- **Month** is the current salary cycle. It shows total spent, budget left, daily average, a projection to the end of the cycle, and the change from the previous cycle. Tap a category to see its expenses.
- **Year** is twelve cycles that start in the calendar year. Tap a bar or a month name to open that cycle.
- **Week** is Monday through Sunday.

Export CSV from Settings for this cycle, last cycle, this year, all time, or a custom range. The file has a wallet column. Share it with the iOS share sheet.

**Back up to a file** writes a `.tapbook` JSON archive of wallets, categories, expenses, and settings. Save it in Files or iCloud Drive. **Restore from a file** replaces what is on the phone after you confirm. A file that is not a Tapbook backup is refused and the current expenses stay.

## Log from a shortcut

Unsigned shortcut files are rejected by Shortcuts, so Tapbook does not import one. In Settings, **Add Shortcut** opens this iCloud link, which shows the iOS Add Shortcut preview:

https://www.icloud.com/shortcuts/24900f61ad4e42b5b4a4b9b16412eb93

**Build it manually** lists these actions if you would rather make the shortcut yourself:

1. Ask for Number, prompt **How much?**
2. List, containing your category names (the sheet lists the names currently in Tapbook)
3. Choose from List, prompt **Category**
4. Ask for Input, type Text, prompt **Note (optional)**
5. URL Encode the note
6. URL `tapbook://log?amount=[Provided Input]&category=[Chosen Item]&note=[URL Encoded Text]`
7. Open URLs
8. Wait 1 second
9. Go to Home Screen

Tapbook saves as soon as that link has an amount and a category it recognises. **Other** still needs a note. If something is missing, the keypad opens with the valid pieces filled in. A plain `tapbook://log` or `tapbook://log?amount=150` only opens the keypad.

Optional query items: `wallet` (matched by name, otherwise the default wallet), `date=today` or `date=yesterday`, and `credit=1`. Amounts can be `150`, `150.5`, or `150,5`.

If you rename or add a category, change the List inside the shortcut to match. The category section in Settings says the same thing.

Then attach the shortcut to Back Tap, the Lock Screen, or Siri using the rows under Quick launch.

## Back Tap, Siri, and the Lock Screen

Open Tapbook once after installing. The Quick launch steps are the ones to follow. The notes below are the same actions if you build a shortcut yourself.

**Siri.** Say “Log expense in Tapbook” or “Add expense in Tapbook”. Siri asks for the amount and category. The wallet and note are optional. The default wallet is used when you skip the wallet. Tapbook writes the expense without coming to the front and refreshes the widgets.

**Back Tap.**

1. In Shortcuts, make a shortcut that runs **Log Expense**.
2. On the iPhone: **Settings → Accessibility → Touch → Back Tap**.
3. Choose Double Tap or Triple Tap, then the shortcut.

**Widgets.** Touch and hold the Lock Screen or Home Screen and add Tapbook. The Lock Screen circle and rectangle show what is left of the budget, or the cycle spend when no budget is set. The Home Screen widgets show the cycle and a Log button. Tapping one opens `tapbook://log`.

**If Shortcuts never lists Tapbook’s App Intent.** That is expected after a sideload. Use the shortcut above. It talks to Tapbook with a link:

- `tapbook://log` opens the keypad
- `tapbook://log?amount=120` opens the keypad with 120 filled in
- `tapbook://log?amount=150&category=Food&note=Coffee` saves immediately
- add `&wallet=Cash`, `&date=yesterday`, or `&credit=1` when you need them

The same Settings page, **Back Tap, Siri & Lock Screen**, repeats these steps on the phone.

Settings → About shows whether the app and widget are sharing a folder, a keychain, or only the app’s private folder.

## For developers

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). It is not committed. The app target is iOS 17 and embeds a WidgetKit extension. Shared Swift lives in `Shared/Core`: SQLite, wallets, the salary-day calendar, analytics, CSV, the `.tapbook` archive, and the App Group / keychain discovery. The Mac unit-test bundle runs that code without a simulator.

GitHub Actions (`.github/workflows/build-ipa.yml`) runs on a Mac for pushes to `main`, pull requests, and manual runs. It runs the tests, builds Release with `CODE_SIGNING_ALLOWED=NO`, strips the Shortcuts files that are pinned to `app.tapbook.ios`, ad-hoc signs the widget and the app with `Shared/Tapbook.entitlements`, checks the App Group, keychain, Siri entitlement, iOS 17, and the Log Expense intent, then zips `Payload/` into `Tapbook.ipa`. The ad-hoc signature is not an Apple Developer signature. It only keeps the entitlements visible so a signer that supports App Groups can register `group.app.tapbook.shared`. Sideloadly replaces the signature. A push to `main`, or a manual run, also updates the **v1.0.0** GitHub Release.

On a Mac:

```bash
brew install xcodegen
bash scripts/build-ipa.sh
```

The icon can be redrawn with `python3 scripts/render-app-icon.py` if Pillow is installed. The PNG in the asset catalog is what the app ships.
