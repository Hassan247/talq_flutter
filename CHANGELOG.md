## 2.0.0

- The chat is now a native one: Swift on iPhone, Kotlin on Android, each with
  its own phone's look and gestures. It opens over your app, in the workspace's
  own colour, and has photos, files, voice notes, replies, reactions, ratings
  and help articles. Needs iOS 15, or Android 7 (API 24) and Kotlin 2.0 or
  later in `android/settings.gradle`.
- `TalqSdkScope`, `TalqInitializeRequested`, `RoomsListView` and `TalqFAB` keep
  working as they are. New: `TalqChat.open(context)`, which also takes a
  `roomId`, `TalqChat.close(context)` and `TalqChat.roomIdFrom(pushData)`.
- `TalqController` no longer holds messages, rooms or articles; the
  native chat does. Apps that build their own chat pages from it can keep the
  Dart one with `TalqSdkScope(useNativeChat: false)`.
- New: agents can see which screen of your app a customer is on, and the ones
  they opened before. Add a `TalqScreenObserver`, or call
  `TalqChat.screen(context, 'Send money')`. Only names are sent.
- New: signed-in customers. `TalqSdkScope(identityToken: ...)` is asked for a
  token your server signed, so a customer has the same chats on every device.
- Messages sent without a connection wait and send themselves; signing in,
  reconnecting and switching customers are more reliable on both.

## 1.2.1

- Chat images that fail to load now retry by themselves after 1s, 3s and 8s,
  and a download that stalls for 20s is treated as failed and retried instead
  of spinning forever. If an image still can't load, the bubble shows "Tap to
  retry"; tapping retries instead of opening an empty viewer. A failed image
  also retries when the app returns to the foreground. Applies to the chat
  bubble and the full-screen viewer.

## 1.2.0

- Fix messages from one conversation appearing inside another (thread and cache
  were keyed on the wrong room).
- Deleted messages keep their deleted state after a refetch; hollow bubble, no tail.
- Long-press menu matches the agent app: blurred thread, reaction bar, Reply / Copy text.
- Reactions render below the bubble as pills with the reactor's avatar; one
  reaction per person.
- Keyboard opens on every swipe-to-quote; system notices can't be quoted.
- Greeting stays visible above the keyboard on a new chat.
- Talq logo in the "Powered by" attribution.
- Conversation list no longer spins forever at the end.
- Quoted-message panel restyled to match the dashboard.
- "edited" marker on messages the agent has rewritten.

## 1.1.0

- Fixed visitors losing their chat history on a new device or app version: the
  user's email never reached the backend after the first run, so each install
  stayed pinned to its own device id and the backend's merge-by-email never ran.
- Fixed conversations sometimes opening empty until you backed out and reopened.
- The closed / rating banner now appears immediately on open instead of after a
  network round-trip.
- Added swipe-right-to-reply: the bubble tracks your finger with a reply glyph
  and haptic, and the quote bar is now a flush strip that focuses the keyboard.
  Quoting is disabled once a conversation is closed.
- Added message reactions: long-press an agent message for quick emojis plus a
  full picker. Visitors can only react to agent messages.
- Redesigned deleted messages as a hollow outlined bubble.
- The rated / closed banner now follows the workspace brand colour instead of a
  fixed green, and chat bubbles use a flatter, less shadowed style.
- The welcome greeting stays visible when the keyboard is open.
- Added a "Powered by Talq" line to the chat home screen.

## 0.1.1

- Made `TalqClient` API-key-first: only `apiKey` is required for standard integration.
- Added internal default Talq endpoints managed inside the SDK.
- Simplified example and docs to require only `TALQ_API_KEY`.

## 0.1.0

- Added centralized networking with Dio, including upload/download helpers and request timeouts.
- Introduced BLoC support (`TalqBloc`, events, and state) while preserving provider compatibility.
- Added `TalqSdkScope` to provide controller and optional bloc wiring for host apps.
- Hardened token/device handling and removed sensitive debug output paths.
- Refactored SDK internals to layered architecture (`workflows`, `data/repositories`, `data/sources`).
- Updated example app to use `--dart-define` for configuration instead of hardcoded credentials.
- Applied naming cleanup (`ui`, `sources`, `workflows`) and deprecated API usage fixes.
