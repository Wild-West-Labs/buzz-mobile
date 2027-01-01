# Companion workspace

Buzz Mobile can host one optional companion workspace alongside Buzz in the
same Flutter app. When configured at build time, the companion workspace is
opened from Buzz's existing top-level community menu (without adding a permanent
tab or header switch). Web and fixture modes provide an accessible **Back to
Buzz** header action; native mode renders edge-to-edge without a redundant
wrapper header so the linked native host owns its OS safe areas, native
navigation, and accessible return-to-Buzz control.

When no companion workspace defines are supplied, the feature stays disabled
and adds no navigation entry, settings section, or shake sensor overhead.

## Configuration

Pass build-time `--dart-define` values (or `--dart-define-from-file`):

| Define | Purpose |
| --- | --- |
| `BUZZ_COMPANION_WORKSPACE_MODE` | `live` (default when URL is set), `fixture` (built-in offline workspace), or `native` (optional build-linked native platform workspace) |
| `BUZZ_COMPANION_WORKSPACE_NAME` | Visible workspace label (defaults to `Workspace`) |
| `BUZZ_COMPANION_WORKSPACE_URL` | HTTPS origin/URL for the live web workspace (`http://localhost` / `http://127.0.0.1` permitted in debug builds) |
| `BUZZ_COMPANION_WORKSPACE_ALLOWED_HOSTS` | Optional comma-separated DNS domains (for example SSO identity providers) allowed inside the embedded WebView alongside the workspace host |
| `BUZZ_COMPANION_WORKSPACE_NATIVE_VIEW_TYPE` | Optional platform view identifier for `native` mode (defaults to `buzz/native_companion_workspace`) |

### Offline fixture mode (no server required)

```bash
flutter run \
  --dart-define=BUZZ_COMPANION_WORKSPACE_MODE=fixture \
  --dart-define=BUZZ_COMPANION_WORKSPACE_NAME="Ops Workspace"
```

### Live web workspace mode

```bash
flutter run \
  --dart-define=BUZZ_COMPANION_WORKSPACE_MODE=live \
  --dart-define=BUZZ_COMPANION_WORKSPACE_NAME="Ops Workspace" \
  --dart-define=BUZZ_COMPANION_WORKSPACE_URL=https://workspace.example.org \
  --dart-define=BUZZ_COMPANION_WORKSPACE_ALLOWED_HOSTS=auth.example.org,accounts.example.org
```

The embedded WebView (`WKWebView` on iOS, `android.webkit.WebView` on Android)
keeps persistent web cookies so existing web sign-in flows stay signed in
across workspace swaps. Links to hosts outside the configured workspace origin
and `BUZZ_COMPANION_WORKSPACE_ALLOWED_HOSTS` open in the system browser.

### Native platform workspace mode (optional build-time host)

```bash
flutter run \
  --dart-define=BUZZ_COMPANION_WORKSPACE_MODE=native \
  --dart-define=BUZZ_COMPANION_WORKSPACE_NAME="Ops Workspace"
```

On iOS, `NativeCompanionWorkspaceHost` registers the
`buzz/native_companion_workspace` Flutter platform view and lifecycle channel.
`CompanionWorkspacePage` omits the Flutter wrapper top bar in `native` mode so
the hosted native `UIViewController` fills the full viewport with authentic OS
safe areas and renders its own accessible return-to-Buzz control wired to the
supplied `onReturnToBuzz` callback. Distributors can optionally link a local
Swift package exposing module `CompanionWorkspaceNativePlugin` with a
`@MainActor` type `CompanionWorkspaceNativeHost` (`makeViewController`,
`setVisible`, `canSwapViaShake`, `resetSession`). The container attaches the
hosted `UIViewController` (for example a SwiftUI `UIHostingController`) as a
proper child view controller and preserves the instance across offstage swaps
until Buzz resets the session on sign-out or age restriction. When no provider
package is linked, Buzz Mobile builds cleanly with zero external dependencies
and displays a generic fallback message with a **Back to Buzz** button if
`native` mode is enabled.

## Workspace switching and state preservation

- Both Buzz and the companion workspace remain mounted once visited (with the
  inactive workspace offstage, paused via `TickerMode`, and excluded from focus
  and semantics), so swapping returns each workspace to the exact tab, thread,
  detail screen, scroll offset, or web page where the user left off.
- Incoming Buzz notifications and deep links automatically return to Buzz and
  navigate directly to the target channel or thread while preserving companion
  workspace state for the next swap.
- Signing out or triggering an age restriction resets the companion workspace
  so a subsequent account starts fresh in Buzz.

## Shake-to-swap

- Defaults **on** when a companion workspace is configured, and can be toggled
  in **Settings -> Workspace** or from the companion workspace's options sheet.
- Suppressed while editing text or whenever the soft keyboard is visible (to
  avoid interfering with typing or OS Shake-to-Undo), during active calls
  (huddles), while recording a voice note, while a modal dialog/sheet is open,
  when backgrounded, or during a 1.2s cooldown window.
- On Android, the accelerometer listener is only registered while shake-to-swap
  is enabled and the app is resumed. On iOS, shake detection hooks into UIKit's
  `motionEnded(.motionShake)` without interfering with `UITextInput`
  first-responder undo handling.
