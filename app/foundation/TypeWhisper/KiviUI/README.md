# Kivi source map

Kivi adds a SwiftUI interface to the TypeWhisper foundation. All files compile into the existing app target.

| Folder | Responsibility |
| --- | --- |
| `App/` | App model, navigation, onboarding preview and presentation-state persistence |
| `Shared/` | Theme and reusable Kivi controls/panels |
| `Services/` | Isolated local-editor runtime and persistent Incognito session |
| `Features/Home/` | Recording page, saved-take entry points and recovery feedback |
| `Features/History/` | Saved-take queries, search, filtering and library pages |
| `Features/Insights/` | Usage summaries, charts and sharing |
| `Features/Dictionary/` | Dictionary import, matching previews and correction-learning review |
| `Features/Styles/` | Writing groups, global rules and destination-style routing |
| `Features/Settings/` | Settings screens, navigation and keyboard-shortcut controls |
| `Features/ForYou/` | Conversation UI, planning, preview/save orchestration and change history |

Views use the existing app model and foundation services; dictation, insertion and recovery remain in `TypeWhisper/Services/` and `TypeWhisper/ViewModels/`. Keep shared controls in `Shared/` only when multiple features use them.

For You keeps separate roles: `KiviTalkPage`/`Composer`/`HistoryView` render the UI, `KiviTalkConversation` owns session state, `KiviTalkService` plans/validates preferences, and `KiviTalkChangeHistory` owns the settings-change journal. Opening a chat does not replay a settings transaction.

After adding, removing or moving a Swift file, run `python3 app/scripts/register_ui.py` from the repository root. Registration is recursive, removes stale owned references and retains existing Xcode IDs when folders change; Swift filenames must remain unique within KiviUI. Build/test scripts run it automatically. Check registration with `python3 app/scripts/test_register_ui.py`.

## Controls and tokens

`Shared/Theme.swift` holds the design system. Use it instead of one-off values:

- **Type:** `KiviType` roles — `caption` 12, `footnote` 13, `body` 14, `callout` 16 (each with a `…Strong` medium weight), `title`/`titleRegular` 18, `headline`/`headlineRegular` 22 and `display` (serif 28). Use a role, not `KiviTheme.body(n)`; the welcome demo, share card and Insights hero number keep bespoke sizes.
- **Spacing:** `KiviSpace.s2…s64` (2, 4, 6, 8, 12, 16, 20, 24, 32, 40, 48, 64). Keep a literal only for tuned geometry (switch knob, collapsed-rail icon centring, sidebar footer alignment, inset dividers) and comment why.
- **Tokens:** `KiviRadius` (`control` 8, `card` 12, `panel` 16), `KiviTint` (neutral fill strengths) and the colours `KiviTheme.danger`, `wash` and `onPrimary`.
- **`KiviButton(kind, size:, tint:)`** is the only button. Kinds: `.primary` (one main action per view), `.secondary` (soft tint, no border), `.quiet` (cancel, dismiss, show more, details), `.destructive` (a `role: .destructive` button gets it automatically) and `.row` (list items and menu choices). Sizes: `.regular` (32 pt) and `.small` (26 pt); settings rows make their buttons small through the `kiviButtonSize` environment value. `tint: .ink` is the monochrome primary used on For You.
- **Selections** use `KiviChoiceGroup` with `KiviChoiceStyle(selected:)`, never a primary button.
- **Icon-only actions** use `IconButton` or `KiviIconButtonStyle`; trash icons hover in `KiviTheme.danger`.

`KiviComponentGallery` shows every control in every state. To review it and the main pages as PNGs:

```
TEST_RUNNER_KIVI_GALLERY_DIR=/path/to/dir zsh app/scripts/test.sh --all -only-testing:TypeWhisperTests/KiviDesignGallerySnapshotTests -only-testing:TypeWhisperTests/KiviPageSnapshotTests
```

Offscreen rendering draws the background grain as bright static, so snapshots hide the grain; the live app always shows it.
