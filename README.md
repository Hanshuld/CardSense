# CardSense

An iPhone app that tells you which of your credit cards to use wherever you are. It shows the suggestion in the
Dynamic Island when you arrive at a store, tracks credits that reset weekly, monthly, quarterly, every six months
or yearly, and hands you off to Apple Wallet to pay.

**Presentation:** https://cardsense-pitch.netlify.app · **Demo video:** https://youtu.be/YIEsj3EaptY

Built during the Global AI Builder's Challenge (Nov 21–28, 2026).

## Features

- **Best card anywhere:** nearby places, or any city you search, each show which of your cards earns the most there.
- **Setup checklist:** every credit you must enroll in or link, and every bonus to activate, with a button to do it.
- **Credit reminders:** a heads-up before each credit resets, plus a last-day nudge. Used credits are skipped.
- **Ask in your own words:** questions like "which card for new kicks?" are read by Apple's on-device AI
  (Foundation Models). Fixed rules pick the card, so different wordings get the same answer. Keyword rules take over
  if Apple Intelligence is unavailable or slow, and the app labels which one answered.
- **Earned vs. missed:** each purchase compared with the best card you own for that store.

## AI accuracy

`tools/ai-accuracy/` runs 40 test questions (8 situations × 5 wordings) through Apple's on-device model and the
keyword rules. Results are saved next to the script.

| Setup | Correct |
|---|---|
| Keyword rules alone | 73% (29/40) |
| + Apple on-device AI | 85% (34/40) |
| Looser safety filter | 90% (36/40) |
| After teaching it what isn't a purchase | 32/33 when the AI answered; non-purchase 1/5 → 4/5 |

Measured on a Mac with the same Apple model; about 1 second per answer on iPhone. The same 40 questions were used to
tune and to score, so treat these as development numbers. Run it with `tools/ai-accuracy/run.sh`.

## AI disclosure

- **In the app:** Apple's on-device Foundation Models (Ask tab). Nothing leaves the phone.
- **Card data:** benefits were extracted from issuer pages with Claude (`pipeline/`), checked by a validator, and
  approved by a person.
- **Development:** built with Claude Code. Features were tested by a person on a real iPhone and changed when they
  didn't hold up (for example, the Ask screen couldn't be closed, and a simulated payment prototype was removed).

## How it works around iOS limits

| iOS limit | What CardSense does instead |
|---|---|
| Apps can't pay in stores or pick a card inside Apple Wallet | **Wallet hand-off:** the Dynamic Island and the Pay screen show the best card; one tap opens Wallet, and you choose the card there (iOS has no way for a third-party app to open Wallet on a specific card; only the card's issuer can). **Restaurants near you:** when you reach a new area, CardSense alerts you with nearby restaurants and the card for each; tapping one, or the alert's *Open Wallet* button, shows that card in the Dynamic Island and switches to Wallet. |
| Card companies don't publish benefits as data | **Own database** (`CardSense/Resources/benefits.json`), kept up to date by an **AI pipeline** (`pipeline/`) that reads issuers' public pages with Claude, validates the result, shows what changed, and waits for a person to approve it. The app silently refreshes from a hosted copy of the feed (set `BenefitsFeedURL` in `project.yml`; there is no in-app UI for it) and rejects any feed that fails validation. |
| Card numbers shouldn't be stored | Cards are identified by **bank connection (Plaid)**, by **scanning only the card's name** (all digits are removed on the phone), or **from the list**. Only the product, an optional nickname and the last 4 digits are kept. |

Bank transactions (Plaid, or the built-in demo data) also **mark credits as used automatically** and **teach the
app how each store is really categorized**, which beats Apple Maps' guess.

## Run the app

Requires Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
open CardSense.xcodeproj
```

Pick an iPhone simulator and press Run. To try it without a real location:

1. **Wallet → +** and add a few cards ("Choose from the list", or "Scan your card" and type a card name).
2. **Nearby → Use a sample location (San Francisco)**.
3. Swipe a place and tap **Arrive** to simulate walking in. You get the alert and, with the app open, the Live
   Activity. Tap it to open the Pay screen.
4. **Settings → Load demo transactions** to see credits get used up automatically.

On a real iPhone, set your signing team in Xcode. Geofence alerts with the app closed need **Always** location access.

Tests: `xcodebuild test -scheme CardSense -destination 'platform=iOS Simulator,name=iPhone 17'`

## Plaid sandbox (optional)

```bash
export PLAID_CLIENT_ID=...   # free sandbox keys from dashboard.plaid.com
export PLAID_SECRET=...
python3 backend/plaid_server.py
```

Then **Wallet → + → Connect your bank**. The simulator reaches the server at `http://localhost:8787`; on a
phone, set your Mac's address in **Settings → Plaid server URL**. Plaid's test bank uses generic card names, so
they won't be recognized, and the app falls back to the card list (that fallback is intentional).

## Benefits pipeline

```bash
pip install -r pipeline/requirements.txt
export ANTHROPIC_API_KEY=...
python3 pipeline/extract_benefits.py --card-id amex-gold            # writes pipeline/proposals/amex-gold.json
python3 pipeline/extract_benefits.py --card-id amex-gold --approve  # after you've reviewed it
```

Every extracted benefit carries an exact quote from the page as evidence. If an issuer's page needs a browser to
render, save its text and pass `--text-file`. Check each site's terms before fetching pages automatically.

To measure extraction accuracy, hand-label a few cards in `pipeline/gold/<card-id>.json`, run the extraction for
each, then `python3 pipeline/evaluate.py` for precision and recall.

## Important

- **The seed benefits data has not been verified.** Every card shows "Not yet verified" until it has been run
  through the pipeline and approved. The Freedom Flex rotating category is a labeled placeholder.
- The "Open Wallet" button uses Wallet's `shoebox://` URL scheme, which Apple doesn't document; it may stop
  working, and the on-screen steps are the fallback. Remove it if App Review objects.
- A Live Activity can only start while the app is open. A background arrival sends a notification first. Starting
  the Dynamic Island with no tap at all needs a server sending ActivityKit push-to-start notifications (not built).
- Credit periods follow the calendar; credits that reset on your card anniversary aren't modeled yet.
