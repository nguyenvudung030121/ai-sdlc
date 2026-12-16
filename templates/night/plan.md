# Night run plan

<!--
Filled by /ai-sdlc:night together with the user. One section per task, headed "## <ID> <title>"; tasks run in this order.
The night agent reads only its own section and cannot ask anything, so each section must stand on its own:
every question INTAKE would ask is asked before the night and its answer written under "Decided before the night".
Any edit after `sdlc night approve` needs a new approve (the run refuses a plan that changed).
Optional per-task overrides (override SDLC_NIGHT_* defaults for that task only):
  - CLI: claude | gemini
  - Model: sonnet | opus | haiku | gemini-2.5-pro | gemini-2.5-flash | <model id>
  - Budget: <usd>        (claude --max-budget-usd)
  - Turns: <count>       (claude --max-turns)
  - Minutes: <minutes>   (wall-clock timeout)
  - Memory: <MiB|off>    (OS hard RAM cap via sdlc memcap: Linux cgroup v2 / Windows Job Objects)
Copy the example section below for each task and delete the example.
-->

## N1 <short title>
- Branch: feat/<slug>
- Level: LIGHT
- Goal: <what the user wants, in business words>
- Acceptance:
  - <criterion — how it is checked: test file and layer (unit / integration / e2e)>
- Plan:
  - <files or areas to change, tests to write, in order>
- Decided before the night:
  - <question> → <the user's answer>
- Not to touch: <paths, behaviors — or "nothing beyond the plan">
