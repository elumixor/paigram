# Paigram for Apple Silicon

This overlay extends the native [TelegramSwift](https://github.com/overtake/TelegramSwift) client at commit `579cebbf0c01fd41b712eff3647fa7f69db9665d`. Use a dedicated checkout with its recursive submodules. The patch adapts the upstream build for Xcode 26 and removes the upstream automatic updater, share extension and Firebase dependencies. The checkout needs access to its pinned submodule repositories.

Use `mac/build.sh /path/to/TelegramSwift` from the Paigram repository. The build uses CMake, Ninja, Meson, NASM, Yasm, the installed Xcode toolchain and the local `build-system/paigram.json` configuration. It writes a local, non-notarized app to `~/Applications/Paigram.app` and refuses to overwrite an existing app. Keep the bundle private because it contains the local Telegram API configuration. The package script selects a local Developer ID identity when available. Set `PAIGRAM_MAC_IDENTITY` to override it.

## Using Paigram

On first launch, sign in to Pai to open the Telegram inbox already linked to Messages. This path also includes email, WhatsApp, LinkedIn, Viber, Datovka, agents, requests and system controls. On a Mac already linked to Pai for development, you can explicitly select the existing account. Otherwise the system authentication session links this Mac and saves its device credential in Keychain.

The linked Messages inbox is read-only. **Reply in Messages** opens the conversation in the signed-in web client. Choose **Connect native Telegram** for the full Telegram client, including direct sends and calls. The client uses its own Telegram authorization and keeps local data in Application Support/Paigram. It leaves the installed Telegram app and default link handler alone.

Open **Chats**. The first folder, **All Chats**, combines Telegram, agents, requests and linked message sources. Scroll the folder strip below Search for individual sources, Muted, Spam and your Telegram folders. To choose which sources appear in All Chats, right-click its name. You can also exclude muted conversations or show unread conversations only. Open **Agents** for the group chat and Pai controls. Right-click any source folder to connect Pai or open controls.

Telegram uses its native account, folders and actions when authorized. Swipe a row partway to reveal actions. A deeper swipe invokes the outer action. Supported trackpads give feedback at both thresholds. Right-click a linked conversation to pin, mute, archive, mark read or move it to Spam. Archived and spam conversations leave the inbox. Open Archived Chats or Spam to restore them.

Linked inboxes read provider state through Pai. Each source loads up to 100 recent conversations, with separate pages of up to 100 for archived, muted and spam conversations. The Mac stores your changes to linked rows and All Chats filters locally for the active account. These changes do not modify provider settings, silence notifications on other devices or submit spam reports. Changes to agent state and global pause require confirmation.

## Checks without desktop input

Run `mac/dev.sh` for fixture checks. An optional output directory saves offscreen PNGs of the real SwiftUI views with synthetic conversations. The command uses an invisible window, switches the app model directly and never activates Paigram. Run `mac/dev.sh live` for GET-only checks with the Mac’s existing linked Pai development account. It prints aggregate counts and never sends messages or changes agent state. Run `mac/dev.sh native [output.png]` after a Mac build to exercise the compiled Telegram folder strip, the floating tab controller, full-height layout and animated swipe actions in a separate background-only process. The check inspects the built app for the reflection metadata Combine uses to deliver changes. It exercises every folder with synthetic conversations and system tab icons. To see the selected folder at a particular sidebar width, use `mac/dev.sh native /tmp/paigram-email.png email 330`. Set `PAIGRAM_MAC_CHECKOUT` to the absolute path of your patched TelegramSwift checkout if it is outside `../paigram-mac` relative to the repository root. It does not open a Telegram session or simulate trackpad hardware. The development entry points are excluded from the shipped app.

The TelegramSwift code and these modifications are covered by the [upstream GPL license](https://github.com/overtake/TelegramSwift/blob/579cebbf0c01fd41b712eff3647fa7f69db9665d/LICENSE).
