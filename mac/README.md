# Paigram for Apple Silicon

This overlay extends the native [TelegramSwift](https://github.com/overtake/TelegramSwift) client at commit `579cebbf0c01fd41b712eff3647fa7f69db9665d`. Use a dedicated checkout with its recursive submodules. The patch adapts the upstream build for Xcode 26 and removes the upstream automatic updater, share extension and Firebase dependencies. The checkout needs access to its pinned submodule repositories.

Use `mac/build.sh /path/to/TelegramSwift` from the Paigram repository. The build uses CMake, Ninja, Meson, NASM, Yasm, the installed Xcode toolchain and the local `build-system/paigram.json` configuration. It writes a local, non-notarized app to `~/Applications/Paigram.app` and refuses to overwrite an existing app. Keep the bundle private because it contains the local Telegram API configuration. The package script selects a local Developer ID identity when available. Set `PAIGRAM_MAC_IDENTITY` to override it.

## Using Paigram

On first launch, sign in to Pai to open the Telegram inbox already linked to Messages. This path also includes email, WhatsApp, LinkedIn, Viber, Datovka, agents, requests and system controls. On a Mac already linked to Pai for development, you can explicitly select the existing account. Otherwise the system authentication session links this Mac and saves its device credential in Keychain.

The linked Messages inbox is read-only. **Reply in Messages** opens the conversation in the signed-in web client. Choose **Connect native Telegram** for the full Telegram client, including direct sends and calls. The client uses its own Telegram authorization and keeps local data in Application Support/Paigram. It leaves the installed Telegram app and default link handler alone.

If Telegram is already authorized, use **Pai** in the floating bottom tabs. The sliders in Pai open system controls. Changes to agent state and global pause require confirmation.

## Checks without desktop input

Run `mac/dev.sh` for fixture checks. An optional output directory saves offscreen PNGs of the real SwiftUI views with synthetic conversations. The command uses an invisible window, switches the app model directly and never activates Paigram. Run `mac/dev.sh live` for GET-only checks with the Mac’s existing linked Pai development account. It prints aggregate counts and never sends messages or changes agent state. The development entry point is excluded from the shipped app.

The TelegramSwift code and these modifications are covered by the [upstream GPL license](https://github.com/overtake/TelegramSwift/blob/579cebbf0c01fd41b712eff3647fa7f69db9665d/LICENSE).
