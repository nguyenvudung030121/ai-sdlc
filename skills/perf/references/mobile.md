# Perf — mobile (Android / Flutter / iOS)

On-device numbers come from the platform tools; k6 measures only the API the app calls (backend reference). Always a release or profile build on the same
device or the same emulator image — debug builds are several times slower and hide the real bottlenecks. The user installs tools and starts devices.

## Measure
- **Android** — a Macrobenchmark module (`androidx.benchmark.macro`): `StartupTimingMetric` (cold/warm start) and `FrameTimingMetric` (frame duration,
  jank) for the flow, run with `./gradlew :<benchmark-module>:connectedCheck`. No module yet ⇒ adding one is a task (and a dependency: ask).
- **Flutter** — an `integration_test` that wraps the flow in `binding.traceAction(...)`, run with
  `flutter drive --profile --driver=test_driver/perf_driver.dart --target=integration_test/<flow>_perf_test.dart`; read
  `build/*timeline_summary.json`: average / 90th / 99th percentile frame build and raster time, missed frame budgets.
- **iOS** — a UI test with `measure(metrics: [XCTApplicationLaunchMetric(), XCTOSSignpostMetric.scrollDecelerationMetric, XCTClockMetric()])`, run with
  `xcodebuild test -scheme <S>UITests -destination '<device>' -only-testing:<test>`.
- Record each result as a row in the module file's Runs table by hand (label = metric, e.g. `baseline · cold start`), 3 runs, medians — same as k6.

## Find the cause
- Android: Perfetto / Android Studio profiler for main-thread work, layout and recomposition; StrictMode for disk and network on the main thread.
- Flutter: DevTools in profile mode — the frames over budget, then the build (UI thread) or raster (GPU) side; `const` widgets, rebuild scope, image cache size.
- iOS: Instruments — Time Profiler, Hitches, Allocations; main-actor work, large image decoding, layout passes.
- A slow screen that waits on the network is a backend scenario. Checklists with perf lines: `mobile-android`, `mobile-flutter`, `mobile-ios`.

## Typical fixes (each one is a task through ai-sdlc:run, measured again)
Move I/O and parsing off the main thread · narrow what rebuilds/recomposes · decode images at display size · paginate lists and lazy-load rows ·
Baseline Profiles (Android) for start-up · fewer, batched API calls.
