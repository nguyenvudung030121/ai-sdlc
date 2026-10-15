# Data-state map — MOCK vs REAL

> Only used when `SDLC_DATA_STATE=on`. The risk this guards: a UI that looks real while its data is mock.
> Update this table in the same change that audits an area (G7 warns when an UNKNOWN area is touched).

<!-- DATA-STATE-UNKNOWN: -->
<!-- ↑ G7 reads this line: space-separated path fragments of areas not audited yet. Empty = none. -->

States: **MOCK** (local data, no backend) · **REAL** (persisted model + API + client calls it) · **PARTIAL** (say which part) · **UNKNOWN** (audit before changing).

| Area | State | Evidence (call sites, not imports) |
|---|---|---|
