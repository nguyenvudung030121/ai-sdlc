# Checklist: Flutter / Dart

BLOCK if:
- `BuildContext` used after an `await` without a `mounted` check; `setState` after dispose.
- Controllers/streams/subscriptions/animation controllers not disposed.
- Heavy work in `build()` (I/O, parsing, creating controllers); futures created in `build` and passed to `FutureBuilder`; `.listen()` started in `build()`.
- State mutated in place, or state classes without value equality, where the project's state solution compares states (the UI does not update).
- Secrets in Dart code, `--dart-define` committed values, or bundled assets/.env.
- Tokens in `shared_preferences` instead of `flutter_secure_storage` (or the project's secure store).
- `webview_flutter` with a `JavaScriptChannel` or unrestricted JavaScript on a page that can navigate to remote content.
- Null-safety escapes (`!`) on values that can really be null (API/JSON fields).
- Platform channel / plugin call without handling `PlatformException` and missing-permission paths.
- State management pattern of the project (Bloc/Riverpod/Provider/…) bypassed with ad-hoc global state.

Flag:
- Missing `const` constructors on static widgets; large widgets that should be split.
- Async UI state as separate `isLoading`/`isError` flags where the project uses sealed/union states (impossible states); list items without stable keys.
- `pubspec.yaml` dependency added without version constraint; generated files (`*.g.dart`, `*.freezed.dart`) not regenerated.
- Layout overflow on small screens / large text scale.
- Widget tests for new screens; unit tests for business logic outside widgets.
