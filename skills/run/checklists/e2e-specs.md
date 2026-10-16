# Checklist: e2e specs (Playwright · Android/Compose UI tests · Flutter integration_test · XCUITest · Maestro)

BLOCK if the diff adds or changes an e2e spec that:
- Waits on time (`waitForTimeout`, `sleep`, `Thread.sleep`, `Future.delayed`, fixed delays) instead of a condition (auto-waiting locators, `waitForResponse`,
  `expect(…).toBeVisible()`, idling resources, `pumpAndSettle`, `waitForExistence`).
- Finds elements by layout or styling (CSS classes, XPath, nth-child, coordinates) where a test id, accessibility id or role + name is possible.
- Depends on another test's data or order, or on rows already in the database — each test creates or seeds what it needs.
- Is skipped, quarantined or given retries to turn green (`test.skip`, `test.fixme`, `@Ignore`, `skip:`, `retries`) — a flaky spec is a bug to fix, not to hide.
- Clicks through a flow without asserting its outcome (the saved value, the new row, the error shown).

Flag:
- Steps or selectors repeated across specs that the suite already wraps in a page object / helper — reuse it; add one only where the suite uses that pattern.
- Hard-coded base URLs or credentials instead of the suite's env/config and fixtures.
- Assertions on translated text without the locale the suite pins.
- A user flow this diff changes (`sdlc e2e plan` says NOSPEC) with no spec added or extended.
