# DB design — <task>

Status: draft        <!-- approved <yyyy-mm-dd> once the user said ok -->

## 1. Queries
| # | Screen / job / endpoint | Filter | Sort · limit | Rows after a year | How often | Served by index |
|---|---|---|---|---|---|---|
| Q1 | <…> | <…> | <…> | <…> | <…> | <…> |

## 2. Tables
One row of `<table>` = <what it means>.
| Column | Type | Null · default | Rule in the database (unique, check, FK) |
|---|---|---|---|

## 3. Relations
| Child.column → parent | When the parent is deleted | Index that starts with it |
|---|---|---|

## 4. Changed by two requests at once
<row> — protected by <unique key / atomic update / version / lock>; lock order: <table → table, by id>. Or: none, because <…>.

## 5. Migration
Existing rows: <…> · steps: <…> · locks on a large table: <…> · way back: <…>

## 6. Decisions
- <chosen> instead of <other>, because <…>
- Asked the user: <question> → <answer>
