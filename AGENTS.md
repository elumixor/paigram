# Paigram iOS
Consult CLAUDE.md for the applicable Bazel build, test, simulator installation and view ownership details. Check package.json and scripts/sim.ts before running bun run sim.

- Start with the corresponding Telegram controller, list item and existing PaiUI integration. Reuse native navigation, search, row layout, gestures and accessibility. Keep one coherent path to a conversation across channels, agents, requests and notification taps.
- Trace missing avatars, repeated notifications and slow history through the service response, local cache and rendering lifecycle. Test cold launch and warm updates with representative data.
- Verify that the simulator runs the rebuilt app. Inspect relevant screens with realistic content, check transitions and return navigation, and compare with adjacent Telegram screens. Distinguish simulator results from physical-device delivery and notification tests.
