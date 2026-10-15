# Checklist: iOS (Swift / SwiftUI / UIKit)

BLOCK if:
- UI updated off the main actor; blocking work on the main thread.
- Retain cycles: escaping closures capturing `self` strongly in long-lived objects (use `[weak self]`), delegates not `weak`.
- Secrets in source, `Info.plist`, xcconfig committed with real values; tokens in `UserDefaults` instead of Keychain.
- New privacy-sensitive API without its `Info.plist` usage description (camera, photos, location, contacts…) — App Store rejection/crash.
- ATS exceptions (`NSAllowsArbitraryLoads`) added without justification.
- Force unwraps / `try!` on data from network or user input.
- Core Data / SwiftData model changed without a new model version + migration.

Flag:
- SwiftUI: `@StateObject` vs `@ObservedObject` misuse (object recreated on every render); heavy work in `body`.
- Swift concurrency: unstructured `Task {}` without cancellation; `@MainActor` missing on view models.
- Dynamic Type, dark mode, safe areas not respected.
- XCTest / Swift Testing coverage for new view models and services.
