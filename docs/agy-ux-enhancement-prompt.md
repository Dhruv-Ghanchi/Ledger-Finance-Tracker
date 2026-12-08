# Prompt for agy: Ledger UI/UX motion and depth pass (web + mobile)

Paste everything below the line into agy. It is written for write mode (agy edits files), not the read-only review recipe.

---

You are the frontend engineer on **Ledger**, an Indian personal + business expense tracker (INR, Indian FY). Repo root: `d:\expense tracker`, branch `v2`. The backend works and is out of scope. Your job is to make both frontends feel alive and tactile **without changing the brand**. Work in the existing files listed below, reuse the components that are already there, and keep every test passing.

## 0. Hard rules (do not break)

1. **Theme is frozen.** Do not change any colour token, font family, radius or brand hue.
   - Web tokens live in `app/frontend/src/index.css` (`--background`, `--card`, `--personal` `#0F52BA`, `--business` `#F59E0B`, `--income`, `--expense`, `--chart-1..8`, `--radius: 0.375rem`). Fonts: IBM Plex Sans (body), Space Grotesk (`.font-display`), JetBrains Mono (`.font-mono` / `.tabular`).
   - Mobile tokens live in `app/mobile/lib/core/theme/app_theme.dart` and `app/mobile/lib/core/utils/app_fonts.dart` (Outfit display, IBM Plex Sans body, JetBrains Mono numbers).
   - You may **add** derived tokens (shadow levels, glow, glass tint, motion durations) **built from the existing hues with alpha**. You may not introduce new hues.
2. **Light mode only.** Neither app ships dark mode. Do not add one.
3. **No backend or API changes.** `app/backend/` is off-limits. Do not change request payloads, endpoints or data shapes in `app/frontend/src/lib/api.js` or `app/mobile/lib/core/network/api_client.dart`.
4. **Keep behaviour and test hooks.** Keep every `data-testid` on web and every widget `Key` / visible label that tests use. Keep the mobile sheet discard flow in `app/mobile/lib/core/widgets/luxury_sheet.dart` (`_DragToDismiss`: dragging down a half-filled sheet asks "Discard changes?"). Your new spring and drag physics must go through that check, not around it.
5. **Accessibility is not optional.**
   - Web: honour `prefers-reduced-motion` via framer-motion `useReducedMotion()` / `<MotionConfig reducedMotion="user">`. Reduced motion means instant state changes and no count-up, shimmer or parallax.
   - Mobile: honour `MediaQuery.disableAnimationsOf(context)`. Same fallbacks.
   - Touch targets stay at least 48×48 dp on mobile and 44×44 px on web. Amber used as **text** on light surfaces must be `#B45309` (already used on web, `index.css` around line 115). Raw `#F59E0B` is for fills, borders and badges only.
   - Every gesture action (swipe to delete, swipe to edit) also needs a visible, focusable or tappable alternative.
6. **Dependency budget.**
   - Web: use what is already installed: `framer-motion@11.18`, `recharts@3.6`, `vaul@1.1.2` (drawer), `sonner`, `tailwindcss-animate`, `lucide-react`, the shadcn/Radix primitives in `src/components/ui/` (`skeleton.jsx`, `drawer.jsx`, `dialog.jsx`, `progress.jsx`, `toggle-group.jsx`, …). **Add no new web packages.**
   - Mobile: built-in Flutter is the default (`AnimationController`, `SpringSimulation`, `TweenAnimationBuilder`, `AnimatedSwitcher`, `ImplicitlyAnimatedWidget`, `Dismissible`, `BackdropFilter`, `HapticFeedback`). You may add **only** `flutter_animate` if it clearly cuts code, and you must justify it in your summary. No Lottie or Rive. Draw illustrations with `CustomPainter` / inline SVG, not image assets.
7. **Performance.**
   - Web: animate only `transform` and `opacity`. Limit `backdrop-filter` to at most 3 layers on screen (sticky header, open dialog or drawer overlay, chat panel).
   - Mobile: limit `BackdropFilter` to the bottom nav, sheet scrim and sticky headers. Wrap repainting animations in `RepaintBoundary`. No jank on the Pixel_7 emulator.
8. **Do not commit or push.** Leave changes uncommitted and give a per-file summary.

## 1. Shared motion system (build this first; everything else uses it)

**Web.** Create `app/frontend/src/lib/motion.js` exporting:
- springs: `snappy` `{type:"spring", stiffness:500, damping:30}`, `gentle` `{stiffness:260, damping:26}`, `sheet` `{stiffness:320, damping:34}`
- durations: `fast` 120 ms, `base` 200 ms, `slow` 320 ms
- variants: `fadeUp`, `scaleIn`, `listItem` (stagger children 0.03 s), `pressable` (`whileTap: {scale:0.97}`, `whileHover: {y:-1}`)
- `useCountUp(value, {duration})`

Wrap the app root (`src/App.js`) in `<MotionConfig reducedMotion="user">`.

**Mobile.** Create `app/mobile/lib/core/theme/motion.dart` with:
- `AppMotion` durations and curves (`Curves.easeOutCubic`, `Curves.easeOutBack` for pops)
- `SpringDescription` presets (snappy, gentle, sheet)
- `AppHaptics`: `tap()` → `selectionClick`, `confirm()` → `lightImpact`, `success()` → `mediumImpact`, `destructive()` → `heavyImpact`. No-op when animations are disabled.

**Depth tokens, both platforms.** Add elevation levels e0–e3 as layered soft shadows using `--foreground` at 4–10% alpha. Add `glass` (card colour at 72% alpha + 16 px blur + 1 px inner border in white at 60%), `innerBorder` (1 px inset highlight), and `glow(hue)` (a 24–40 px blurred shadow of `--personal` / `--business` / `--income` at 12–18% alpha).
- Web: CSS custom properties plus utility classes in `index.css`, or a Tailwind `extend.boxShadow` in `tailwind.config.js`.
- Mobile: `AppDepth` in `app_theme.dart`.

## 2. Micro-interactions and tactile feedback

**Web**
- `src/components/ui/button.jsx`: make it a `motion.button` (keep `asChild` via Slot working) with the `pressable` spring. Keep the cva variants unchanged.
- Cards in `OverviewSection.jsx`, `DailyEntriesTab.jsx`, `DebtsTab.jsx`, `MonthlySummaryTab.jsx`, `YearlySummaryTab.jsx`: hover lift (e1 to e2, y −2 px, spring). List rows enter with a `listItem` stagger and leave with `AnimatePresence` (height collapse + fade).
- Rows in `DailyEntriesTab.jsx` and `DebtsTab.jsx`: on pointer-coarse devices, swipe left for Delete (expense red) and swipe right for Edit, using framer-motion `drag="x"` with `dragConstraints`, rubber-band and a snap threshold at 35% width. Keep the current buttons visible on all devices. The IOU actions are hover-only today and invisible on touch; fix that.
- Dialogs (`AddEntryDialog`, `AddDebtDialog`, `SettleDebtDialog`, `ExportModal`, `ImportModal`, `BatchReviewModal`, `PremiumUpgradeModal`): spring scale-in (0.96 to 1) with a blurred overlay. Below 640 px, render `AddEntryDialog`, `AddDebtDialog` and `SettleDebtDialog` as a `vaul` bottom drawer (`ui/drawer.jsx`) using the `sheet` spring. Share one form body between both shells.
- Tabs (`ui/tabs.jsx` as used in `pages/Dashboard.jsx`): a sliding active indicator with `layoutId`.
- Personal/Business scope toggle: a sliding pill with `layoutId`. The colour crossfades between personal blue and business amber.

**Mobile**
- `core/widgets/luxury_controls.dart`:
  - `LuxuryPrimaryButton`: press scale 0.97 with a spring release, plus `AppHaptics.confirm()`.
  - `LuxurySegmentedToggle`: a sliding thumb (`AnimatedAlign` or spring) plus `AppHaptics.tap()`.
- `features/dashboard/dashboard_screen.dart` bottom nav:
  - an animated active pill behind the icon, and an icon scale-pop on select with `AppHaptics.tap()`;
  - the centre `+` rotates 45° while `action_choice_sheet.dart` is open, with `AppHaptics.confirm()`;
  - glass background with `BackdropFilter`.
- `core/widgets/luxury_sheet.dart`: drive open, close and snap-back with `SpringSimulation` (sheet preset) instead of linear tweens. Keep `_DragToDismiss` and the discard dialog exactly as they behave today.
- `features/dashboard/tabs/daily_entries_tab.dart` and `debts_tab.dart`: `Dismissible` (or a custom `Slidable`-style row built from primitives). End-to-start deletes, with a red background, a trash icon that scales with drag progress, `AppHaptics.destructive()` at the threshold, then an undo snackbar through `core/utils/snackbar_utils.dart`. Start-to-end opens the edit sheet. Keep the existing tap and icon actions.
- Pull to refresh: keep `RefreshIndicator`, and fire `AppHaptics.tap()` when the refresh triggers.

## 3. Dynamic data storytelling

**Web** (`src/components/OverviewSection.jsx`, `MonthlySummaryTab.jsx`, `YearlySummaryTab.jsx`, `src/lib/chartTheme.js`)
- **Rolling counters.** Every headline money figure (income, expense, net, IOU totals) uses `useCountUp` and renders through the existing `formatINR` in `src/lib/format.js`, in `.tabular` font so digits don't shift width. Animate from the previous value, not from 0, when the scope, month or FY changes.
- **Bar chart.** Bars grow from the baseline with a stagger. A custom `<Tooltip content>` uses the glass style. The `cursor` is a soft column highlight. The hovered bar keeps full opacity and the other bars dim to 40%.
- **Line chart.** Convert the net line to an `<Area>` with a vertical gradient fill from the stroke colour (20% to 0%).
- **Scrubbing.** Add an active dot with a glow, and a sticky readout above the chart that shows the scrubbed month's value, updated on `onMouseMove` / touch. Default to the latest month.
- **Pie chart.** Convert it to a donut. The hovered slice pops out with `activeShape` (outerRadius + 6) and the centre label counts to that category's amount and share. A legend click toggles the slice.
- **Chart colours.** Every colour still comes from `CHART` / `PIE_COLORS` in `chartTheme.js`. Add only gradient ids and glow filters there.

**Mobile** (`features/analytics/screens/analytics_screen.dart` with `fl_chart`, and `features/dashboard/screens/home_screen.dart`)
- Balance and totals on Home: an `AnimatedCount` widget (`TweenAnimationBuilder<double>` plus the existing INR formatter in `core/utils/formatters.dart`, JetBrains Mono tabular figures).
- Bar chart: set `BarTouchData` with a styled tooltip, the touched rod widening and others dimming, `AppHaptics.tap()` each time the touched group changes, and `swapAnimationDuration` / `curve` on data changes.
- Pie chart: `PieTouchData` with touched-section radius +8 and a centre label that counts to the touched value, from a `Stack` over the chart.
- Add a scrubbable line or area chart of daily net for the selected month (`LineTouchData` with a vertical indicator line, glow dot and haptic tick per day).
- **Progress rings.** Ledger has **no budgets feature**, and you must not invent one. Put fluid animated rings (a `CustomPainter` arc on mobile, an SVG `motion.circle` `pathLength` on web) on data that already exists:
  - IOU settlement progress per person (settled ÷ total) in the debts tabs;
  - each top category's share of the month's spend on Home and Overview;
  - progress through the current Indian FY (Apr–Mar) next to the yearly summary.
  Rings animate from the previous value with the gentle spring.

## 4. Visual depth and hierarchy

- **Layers.** Base surface (`--background`), then content cards (e1 plus inner border), then the hero balance card (e2 plus an ambient glow in the active scope hue: personal blue or business amber, switching with the toggle), then floating chrome (glass: sticky dashboard header, bottom nav, chat panel and FAB).
- **Gradients.** Add one subtle radial glow behind the hero balance card on each platform. No other decorative gradients. Keep it minimal: if a card doesn't need depth, leave it flat.
- **Web files:**
  - `ui/card.jsx`: add an `elevation` prop (0–3) and an optional `glass` prop. The default stays visually identical to today.
  - `pages/Dashboard.jsx`: the sticky header turns glass after the page scrolls 8 px.
  - `AIChatAssistant.jsx`: the panel turns glass. `AnimatedRobot.jsx` and `RobotFaceIcon.jsx` stay as they are.
- **Mobile files:**
  - `home_screen.dart`: hero card.
  - `luxury_sheet.dart`: grabber area and header get an inner border; the scrim blurs at 8 px.
  - `ai_chat_sheet.dart`: glass composer.

## 5. Skeleton, empty and loading states

- **Web.**
  - Replace every `Loader2` / `animate-spin` and blank first paint with skeletons built on `ui/skeleton.jsx` that match each layout: stat cards, the chart block, list rows (avatar circle plus two lines plus an amount block) and the summary tables. The files with spinners today are `AddEntryDialog`, `AIChatAssistant`, `BatchReviewModal`, `ExportModal`, `ImportModal`, `Landing`, `ProfileSettings` and `Subscription`.
  - The dashboard (`Dashboard.jsx`, `OverviewSection.jsx`) has no loading or error state today; add both.
  - Shimmer is a CSS gradient sweep keyframe in `index.css`; under reduced motion it is static.
  - Keep spinners **inside buttons** during submits, but swap them for a morphing button: the label crossfades to a spinner, then to a check, then back.
- **Mobile.**
  - Upgrade `core/widgets/state_views.dart`: `LoadingView` becomes a configurable `SkeletonList` / `SkeletonCard` with a shimmer from a single `AnimationController` and `ShaderMask`.
  - `EmptyView` gets a `CustomPainter` illustration slot, a title, a one-line prompt and a primary action.
  - `ErrorView` uses the theme greys instead of `Colors.grey`.
  - Use these views on Home, Activity (both tabs), Analytics and Debts.
- **Empty-state copy.** Slightly playful, short, always with an action, and no emoji:
  - no entries: "A clean slate. Log your first expense." with an [Add entry] action;
  - no IOUs: "Nobody owes anybody. Nice." with an [Add IOU] action;
  - no analytics data: "Charts need a few entries to draw." with an [Add entry] action;
  - search with no results: "Nothing matches '{q}'." with a [Clear search] action.
- **Illustrations.** Monochrome line art in `--foreground` at 20% alpha, with one accent stroke in the active scope hue. Each idles with a gentle 4 s float, which turns off under reduced motion.

## 6. "Add Expense" flow: fast, fluid, rewarding

Files: web `src/components/AddEntryDialog.jsx`; mobile `features/entries/add_entry_sheet.dart`. Apply the same patterns to `AddDebtDialog.jsx` / `add_debt_sheet.dart` and `SettleDebtDialog.jsx` / `settle_debt_sheet.dart` where they fit.

1. **Amount first.**
   - Autofocus a large amount field in JetBrains Mono at about 40 px, with the ₹ prefix and live Indian digit grouping as the user types (1,00,000).
   - Each typed digit gets a small vertical tick-in.
   - Decimal input only, up to 2 places. On mobile use `FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))` and `TextInputType.numberWithOptions(decimal: true)`.
2. **Type and scope** as two sliding segmented toggles (expense/income, personal/business). The accent colour animates between hues, and the sheet's top edge glow follows the scope.
3. **Category pills.**
   - A horizontally scrollable (mobile) or wrapping (web) row of pills replaces the category select. The most recent categories come first, from data already loaded.
   - On select, the pill fills with a spring scale pop (1 to 1.08 to 1), with `AppHaptics.tap()` on mobile.
   - Pills enter staggered. A "+ More" pill opens the full list.
   - Keep the free-plan rule: free users see only `is_preset` categories (web already filters at `AddEntryDialog.jsx` around line 48; make mobile match).
4. **Date** defaults to today and shows as quick chips (Today, Yesterday, Pick…). **Note** is collapsed behind "Add note".
5. **Inline validation.**
   - Errors appear under the field with a 6 px horizontal shake and expense-red text, on web and mobile. On mobile, wrap the fields in a `Form` with validators; no top-toast-only errors.
   - Save stays enabled. Pressing it with errors shakes and focuses the first invalid field.
6. **Save feedback.**
   - The button morphs to a spinner, then a check. Then the sheet or dialog closes with the sheet spring.
   - The new row slides into the list with a 600 ms highlight flash in the scope hue.
   - The affected totals roll to their new values.
   - Mobile fires `AppHaptics.success()`.
   - "Save and add another" keeps the sheet open and resets the amount with a quick fade.
7. Keep the keyboard flow: `TextInputAction.next` / Enter moves amount → category → save, and ⌘/Ctrl+Enter saves on web.

## 7. Verification (must pass before you report done)

Run these from the repo root and paste the summary lines:

```
cd app/frontend && CI=true npm test          # currently 21/21; keep it green
cd app/mobile && flutter analyze && flutter test   # currently 31/31, analyze clean
```

Add tests for:
- `useCountUp` under reduced motion (it returns the final value immediately);
- `AnimatedCount` (it settles on the formatted value);
- category pill selection (keyboard and tap);
- swipe-to-delete with undo on mobile (a `WidgetTester` drag on `Dismissible`).

Manual check on the Android emulator `Pixel_7`. The sandbox setup is in `tools/sandbox/README.md`. Build with:

```
flutter build apk --debug --dart-define=BACKEND_URL=http://10.0.2.2:8765/api --dart-define=FIREBASE_AUTH_EMULATOR=10.0.2.2:9099
```

Then check each of these:
- adding an expense end to end;
- swipe delete and undo;
- dragging a half-filled sheet still asks "Discard changes?";
- chart scrubbing gives haptic ticks;
- turning on **Remove animations** in Developer options gives instant transitions and no shimmer.

## 8. Report back

Give me:
- a table of the files you changed, with one line on each;
- any dependency you added and why;
- any rule in section 0 you could not keep, and why;
- before/after screenshots of Home, Add Entry, Analytics and the web Dashboard.

Do not commit.
