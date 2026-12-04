# Checklist: Android (Kotlin / Compose / Views)

BLOCK if:
- Network/DB/disk work on the main thread; coroutine launched in `GlobalScope`; `runBlocking` in UI code.
- `CancellationException` caught and not rethrown (a broad `catch (e: Exception)` in a coroutine swallows cancellation).
- A `StateFlow`/`MutableState` holding a mutable collection that is changed in place (no new value is emitted).
- Collecting flows without lifecycle awareness (`collectAsStateWithLifecycle` / `repeatOnLifecycle`) → leaks/crashes in background.
- Context/Activity/View leaked into a ViewModel, singleton or long-lived callback.
- Secrets/API keys in `BuildConfig`, `strings.xml`, or committed `gradle.properties`.
- Room schema changed without bumping the version + a `Migration` (or explicit destructive fallback approved for dev-only).
- New permission without a runtime request flow and a denied-path UI; new exported component without reason.
- Cleartext traffic allowed, a permissive `TrustManager`/hostname verifier, or a WebView `addJavascriptInterface` reachable by remote pages.
- Auth tokens in plain `SharedPreferences`/DataStore where the project has an encrypted store, or in files `allowBackup`/`dataExtractionRules` back up.
- A `PendingIntent` without `FLAG_IMMUTABLE`, or wrapping an implicit intent (another app can fill it in).
- Release-only code paths broken by R8/ProGuard (reflection/serialization classes without keep rules).

Flag:
- State not surviving rotation/process death (use `SavedStateHandle`/`rememberSaveable`).
- Compose: unstable params causing recomposition; side effects outside `LaunchedEffect`/`DisposableEffect`; `LazyColumn` items without stable `key`.
- Hard-coded dimensions/colors instead of theme; missing dark-mode handling.
- Unit tests for ViewModels with a test dispatcher; UI tests for critical flows.
