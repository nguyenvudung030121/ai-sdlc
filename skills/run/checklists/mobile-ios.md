# Checklist: iOS (Swift / SwiftUI / UIKit)

BLOCK if:
- UI updated off the main actor; blocking work on the main thread.
- Retain cycles: escaping closures capturing `self` strongly in long-lived objects (use `[weak self]`), delegates not `weak`.
- Secrets in source, `Info.plist`, xcconfig committed with real values; tokens in `UserDefaults` instead of Keychain.
- New privacy-sensitive API without its `Info.plist` usage description (camera, photos, location, contacts…) — App Store rejection/crash.
- Token Keychain items readable while the device is locked (`kSecAttrAccessibleAlways*`) or synced (`kSecAttrSynchronizable`); tokens put on `UIPasteboard.general`.
- A universal link / URL scheme handler (`onOpenURL`, `application(_:open:)`, `scene(_:continue:)`) acting without validating host and path.
- ATS exceptions (`NSAllowsArbitraryLoads`) added without justification.
- Force unwraps / `try!` / `as!` on data from network or user input.
- An `assert` guarding a check that must hold in release builds (asserts are stripped) — use `precondition` or `throw`.
- Core Data / SwiftData model changed without a new model version + migration.

Flag:
- SwiftUI: `@StateObject` vs `@ObservedObject` misuse (object recreated on every render); heavy work in `body`.
- Swift concurrency: unstructured `Task {}` without cancellation; `@MainActor` missing on view models; state assumed unchanged across an `await` inside an actor (reentrancy).
- `default:` in a switch over an enum that will grow (use `@unknown default` for system enums, explicit cases for your own).
- Dynamic Type, dark mode, safe areas not respected.
- XCTest / Swift Testing coverage for new view models and services.
