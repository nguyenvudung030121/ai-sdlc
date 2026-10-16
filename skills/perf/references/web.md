# Perf — web (React / Next.js / Vite) with k6 browser

## Scenario
- Measure a production build served locally (`next build && next start`, `vite build && vite preview`) — dev-mode numbers mean nothing. The user starts it.
- One page load plus the interaction the feature is about (`browser` template), ≥ 5 iterations, `--repeat 3`. Metrics are p75, as Google reports them:
  LCP, INP, CLS (plus FCP, TTFB). Google's "good" limits: LCP ≤ 2.5 s · INP ≤ 200 ms · CLS ≤ 0.1 — use the module's own target when the user has one.
- Mobile-like conditions when the users are on phones: `page.throttleCPU({ rate: 4 })` and `page.throttleNetwork(networkProfiles['Slow 3G'])`
  (`import { networkProfiles } from 'k6/browser'`), stated in the module file so later runs use the same.
- Chromium: k6 finds a local Chrome; otherwise `K6_BROWSER_EXECUTABLE_PATH`. As root in a container: `K6_BROWSER_ARGS=no-sandbox`.
- The API behind the page is a backend scenario (backend reference): a slow TTFB or a waterfall of slow calls is fixed there, not in the page.

## Find the cause
- What the page ships: the `next build` route table (First Load JS per route) or the Vite build report; a bundle analyzer only if the project has one
  (adding one is a dependency: ask).
- LCP: the LCP element (k6 browser / DevTools Performance panel) — a late hero image, render-blocking CSS/fonts, data fetched on the client after hydration.
- CLS: images and embeds without width/height, content injected above existing content, late fonts.
- INP: long tasks on the interaction — React Profiler render counts and durations, large lists without virtualization, heavy work in handlers or effects.
- Checklists with perf lines: `web-react-next`.

## Typical fixes (each one is a task through ai-sdlc:run, measured again)
Load heavy components with dynamic `import()` · size, prioritize and lazy-load images (`next/image`) · reserve space for late content · fetch data on the
server or earlier · memoize only what the profiler shows re-rendering · virtualize long lists · move third-party scripts out of the critical path.
