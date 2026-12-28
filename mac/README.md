# Paigram for Apple Silicon

This overlay extends the native [TelegramSwift](https://github.com/overtake/TelegramSwift) client at commit `579cebbf0c01fd41b712eff3647fa7f69db9665d`. Use a dedicated checkout with its recursive submodules. The patch adapts the upstream build for Xcode 26 and removes the upstream automatic updater, share extension and Firebase dependencies. The checkout needs access to its pinned submodule repositories.

Use `mac/build.sh /path/to/TelegramSwift` from the Paigram repository. The build uses CMake, Ninja, Meson, NASM, Yasm, the installed Xcode toolchain and the local `build-system/paigram.json` configuration. It writes a local, non-notarized app to `~/Applications/Paigram.app` and refuses to overwrite an existing app. Keep the bundle private because it contains the local Telegram API configuration. The package script selects a local Developer ID identity when available. Set `PAIGRAM_MAC_IDENTITY` to override it.

## Using Paigram

On first launch, sign in to Pai to open the Telegram inbox already linked to Messages. This path also includes email, WhatsApp, LinkedIn, Viber, Datovka, agents, requests and system controls. On a Mac already linked to Pai for development, you can explicitly select the existing account. Otherwise the system authentication session links this Mac and saves its device credential in Keychain.

Right-click a linked inbox tab to choose Unread Only, Mark All as Read, or Manage Accounts. Mark All as Read updates the loaded conversations in Paigram on this Mac. It leaves the provider’s read state unchanged.

Open Datovka Accounts to enable, pause, or retry each box separately. Enabled boxes sync every ten minutes. Signing in can deliver official messages and start deadlines. Open Viber Accounts to pair Viber Desktop with your phone using the QR code.

Use the chat’s More menu to translate a conversation, change language, or show the original.

Hover over an email and click the open envelope beside its bubble to read the original HTML or plain text. The reader keeps scripts off. Embedded images appear automatically. **Load Remote Images** contacts the sender’s servers for this message only. Press Escape to return to the conversation.

Linked email, WhatsApp, LinkedIn, Viber and Telegram chats start with a new message. A new email goes only to the correspondent and takes its subject from the first line. To reply, double-click a message, right-click and choose **Reply**, or swipe left. Close the reply preview to keep the draft as a new message. Email replies use Reply All. LinkedIn and Viber deliver plain text without a provider quote. The paperclip attaches one file with a message in email, WhatsApp and linked Telegram. The Telegram media picker is available in native Telegram chats.

On the first send, sign in to Desk in the app and press Send again. This session lasts until you quit or disconnect. A Pai device credential alone cannot send messages. Datovka is read-only. Choose **Connect native Telegram** for the full Telegram client, including direct sends and calls. The client uses its own Telegram authorization and keeps local data in Application Support/Paigram. It leaves the installed Telegram app and default link handler alone.

Use the profile photo at the top to open Settings. The magnifying glass after Contacts and Calls opens Search. Press Escape to return to the full list. The first folder, **All Chats**, combines Telegram, agents, requests and linked message sources. Scroll the folder strip across the top of the window for individual sources, Muted, Spam and your Telegram folders. Press **⌘K**, type a source or folder name and press Return. You can also search for “emails”, “mail”, “linked in”, “tg” or “wa”. To choose which sources appear in All Chats, right-click its name. You can also exclude muted conversations or show unread conversations only. Open **Agents** for the group chat and Pai controls. Right-click any source folder to connect Pai or open controls.

Click the emoji or sticker button in a native Telegram chat to keep Emoji, Stickers and GIFs open on the right. Click again to close. When the chat area is narrower than 730 points, the picker opens in a popover. The sidebar returns when there is room.

The Dock badge combines Telegram’s count with unread messages and pending requests in the loaded inboxes. It follows Telegram’s badge settings for muted conversations and counting messages or chats. Linked spam and archived conversations stay out of the total. Changing the All Chats filters leaves the badge unchanged. If notification alerts are declined and badges remain enabled, Paigram draws the count on its own Dock tile. The tile returns to the regular icon at zero.

Telegram uses its native account, folders and actions when authorized. Swipe a row partway to reveal actions. A deeper swipe invokes the outer action. Supported trackpads give feedback at both thresholds. Right-click a linked conversation to pin, mute, archive, mark read or move it to Spam. Archived and spam conversations leave the inbox. Open Archived Chats or Spam to restore them.

Linked inboxes read provider state through Pai. Each source loads up to 100 recent conversations, with separate pages of up to 100 for archived, muted and spam conversations. The Mac stores your changes to linked rows and All Chats filters locally for the active account. These changes do not modify provider settings, silence notifications on other devices or submit spam reports. Changes to agent state and global pause require confirmation.

## Checks without desktop input

Run `mac/dev.sh` for fixture checks. An optional output directory saves offscreen PNGs of the real SwiftUI views with synthetic conversations. The command uses an invisible window, switches the app model directly and never activates Paigram. Run `mac/dev.sh live-folders` to check aggregate inbox totals without opening a thread. Run `mac/dev.sh live` for GET-only checks with the Mac’s existing linked Pai development account. It prints aggregate counts and never sends messages or changes agent state. Run `mac/dev.sh native [output.png]` after a Mac build to exercise the compiled Telegram folder strip, the top bar layout and tab controller, full-height layout, sidebar resizing, source badges, chat surfaces and animated swipe actions in a separate background-only process. The check inspects the built app for the reflection metadata Combine uses to deliver changes. It exercises every folder with synthetic conversations and system tab icons. To see the selected folder at a particular window width, use `mac/dev.sh native /tmp/paigram-email.png email 980`. Set `PAIGRAM_MAC_CHECKOUT` to the absolute path of your patched TelegramSwift checkout if it is outside `../paigram-mac` relative to the repository root. It does not open a Telegram session or simulate trackpad hardware. The development entry points are excluded from the shipped app.

Use `mac/dev.sh switcher /tmp/paigram-build.log /tmp/switcher` to check ⌘K after a Mac build. Supply the complete log from your own local Xcode build including compilation and linking. This command replays build flags, so only use trusted logs. It compiles the native Quick Switcher with fixture rows, checks selection, scrolling, row bounds and footer placement, and saves two offscreen PNGs. The fixture runs without an account or desktop input.

The TelegramSwift code and these modifications are covered by the [upstream GPL license](https://github.com/overtake/TelegramSwift/blob/579cebbf0c01fd41b712eff3647fa7f69db9665d/LICENSE).
