// k6 browser scenario for __MODULE__ / __SCENARIO__ — run it with: bash ai-sdlc/bin/sdlc perf run __MODULE__ __SCENARIO__ --repeat 3
// Measures Web Vitals (p75) of a page load plus one interaction, in Chromium. BASE_URL comes from `sdlc perf run`; never write a host here.
// Chromium not found ⇒ K6_BROWSER_EXECUTABLE_PATH=<path>; running as root in a container ⇒ K6_BROWSER_ARGS=no-sandbox.
import { browser } from 'k6/browser';
import { check } from 'k6';

export const options = {
  scenarios: {
    ui: { executor: 'shared-iterations', vus: 1, iterations: 5, options: { browser: { type: 'chromium' } } },
  },
  thresholds: {
    // Google's "good" limits; replace them with the module's target when the user has one.
    browser_web_vital_lcp: ['p(75)<2500'],
    browser_web_vital_inp: ['p(75)<200'],
    browser_web_vital_cls: ['p(75)<0.1'],
  },
};

export default async function () {
  const page = await browser.newPage();
  try {
    await page.goto(`${__ENV.BASE_URL}/<path>`);
    // The interaction this scenario is about, by test id or role, e.g.:
    // await page.locator('[data-testid="save"]').click();
    // check(await page.locator('[data-testid="saved"]').isVisible(), { 'saved shown': (v) => v });
  } finally {
    await page.close();
  }
}
