# Findings

**Status:** Draft. Last updated 2026-11-28.

An optional feature: the connector rolls up SkySpark rule sparks into
Novant **findings**, so faults found in SkySpark show up on the Novant
project next to the equipment they are about.

A finding is one rule in one month: the equipment it fired on, how
long it was active, and what it cost. Raw sparks stay in SkySpark; the
connector sends the monthly rollup. See the Novant API docs
(`https://docs.novant.io/api`) for how Novant stores and shows them.

## 1. Principles

1. **Every spark rule is a finding.** A rule with sparks in a month is
   one finding for that month. Rules are not filtered; a rule's
   severity defaults to `medium`.
2. **One finding per rule per month**, across all its targets: one
   finding for a rule on 100 VAVs, not 100 findings.
3. **Read, never decide.** The connector reads the sparks SkySpark
   already has. It does not run rules, and does not judge severity
   beyond a tag on the rule.
4. **Build and push are separate.** `novantFindings` builds the
   findings as a grid, with no requests to Novant, so they can be
   checked in the Shell. `novantPushFindings` sends a grid and returns
   Novant's counts. A job runs both on a schedule, and its log keeps
   the results.
5. **Nothing is removed.** A push adds or updates findings; it never
   deletes. Rules are assumed not to change after the fact, so a
   month's sparks only grow.

## 2. Tags

### 2.1 Rules

| Tag                    | Notes                                                       |
| ---------------------- | ----------------------------------------------------------- |
| `novantSeverity`       | `low`, `medium`, `high`, `critical`. Default `medium`        |
| `novantRecommendation` | Markdown: what to do about it                               |

- Both are optional. An invalid `novantSeverity` is treated as `medium`.
- The defs omit `tagOn: ^rule`, since the `rule` def exists only when
  the rule ext is enabled.

### 2.2 Targets

```
equip
vav
dis: "VAV-3"
novantId: "a.5"
```

| Tag        | Notes                                                    |
| ---------- | -------------------------------------------------------- |
| `novantId` | The Novant scoped id this record is: `a.N` or `s.N`      |

- `a.` is a Novant asset; `s.` is a Novant source (eg a meter that is
  only a source in Novant). Other values are ignored.
- `novantId` says what the record is, and nothing more. It does not
  turn on cur, write, or his; those stay on the point tags.
- A target without `novantId` is still part of its rule's finding (its
  minutes and cost count), but adds no id. A finding whose targets
  have none is sent with no ids.

## 3. Mapping

### 3.1 Targets

The targets of a connector are its points
(`point and novantConnRef==conn`) and the equips they reference by
`equipRef`. Only sparks on those targets are read; sparks on other
records, or whose rule no longer exists, are skipped.

### 3.2 Fields

One row per rule and month with at least one spark:

| Field            | From                                                              |
| ---------------- | ----------------------------------------------------------------- |
| `inspector`      | `skyspark`                                                        |
| `inspector_rule` | The rule's record id, without `@`                                 |
| `month`          | `YYYY-MM` of the spark's `date`                                   |
| `severity`       | The rule's `novantSeverity`, else `medium`                        |
| `title`          | `dis(rule)`; at most 255 characters                               |
| `details`        | A summary of the sparks, then the rule's `help` (Section 3.3)     |
| `recommendation` | The rule's `novantRecommendation`                                 |
| `asset_ids`      | The targets' `novantId` values that are `a.N`                     |
| `source_ids`     | The targets' `novantId` values that are `s.N`                     |
| `minutes`        | Sum of spark `dur` across targets, in minutes                     |
| `avoidable_cost` | Sum of spark `cost` across targets, in cents; empty if no `cost`  |

- **`inspector_rule` is the rule's id.** Rule records have no unique
  name, and `ruleFunc` is not unique: one function can back several
  rules. The id is unique and the same every month. It changes only if
  the rule is recreated, which starts a new condition in Novant.
- **`dur`** is hours when unitless; a time unit is converted.
- **`cost`** is set by the rule engine on sparks of rules with
  `ruleCost`. It is taken as the Novant project's currency.
- **The id lists are the month's full list**, so every push sends all
  of a month's targets, not just the new ones.

### 3.3 Details

A one-line summary, then the rule's `help` if any, at most 10,000
characters:

```
Seen on 14 days across 23 targets; most on VAV-3-12 (41 h).
```

or for one target:

```
Seen on 3 days on VAV-3 (5 h).
```

Days are distinct spark dates; the target named is the one with the
most minutes. Durations under an hour are shown in minutes.

### 3.4 Debug columns

The grid's meta has `novantConnRef`, the connector it was built for,
so a push needs only the grid. The grid also has columns for checking
in the Shell, which are not sent:

| Column       | Notes                                   |
| ------------ | --------------------------------------- |
| `ruleRef`    | The rule                                |
| `targetRefs` | Every target with a spark in the month  |
| `unmapped`   | Targets without a valid `novantId`      |

## 4. Months

- A finding belongs to the month of its sparks' dates. Spark dates are
  already local dates, so no timezone conversion is done.
- **The default span** is the first of last month through today, in
  the host's timezone. Resending last month covers the month boundary
  (the push on the 1st carries the last day of the month before) and
  history that arrived late.
- **Never earlier by default.** Under Principle 5, sparks in older
  months do not change, so there is nothing to resend.
- **Backfill:** pass a longer span; Novant keeps 12 months. Each month
  in the span is its own set of rows. Backfill by hand when:
  - a connector is first set up;
  - a rule is added, since SkySpark computes it back to its start date;
  - old history is synced late, so older sparks are computed.
- **No push state.** Each push rebuilds and sends the whole span. The
  totals and id lists replace what Novant has, so a row built only
  from sparks since the last push would undercount. Unchanged rows
  write nothing in Novant, so resending is cheap.
- A month with no sparks for a rule sends no row for it; a finding
  already in Novant for that month is left as it is.

## 5. Axon Functions

All are `admin` only.

| Function                          | Purpose                                                     |
| --------------------------------- | ----------------------------------------------------------- |
| `novantFindings(conn, span)`      | Build the findings grid; no requests to Novant              |
| `novantPushFindings(grid)`        | Send a findings grid to Novant (Section 6)                  |

- `span` is any value accepted by `toSpan`, or null for the default
  (Section 4).
- `novantFindings` calls `ruleSparks` by name, so the pod has no
  dependency on `ruleExt`. It throws if the rule ext is not enabled.

## 6. Push

`novantPushFindings(grid)` sends to the connector in the grid's
`novantConnRef` meta, on the connector's actor:

1. Reads the project's access from `/v1/project`. A key without
   `edit` access throws, and nothing is sent.
2. Reads the project's assets and sources (`/v1/assets`,
   `/v1/sources`) and drops ids that are not in the project, since an
   unknown id rejects the whole import.
3. Writes the grid's import columns (Section 3.2) as CSV and sends one
   import:

   ```
   POST /v1/import/findings
   Content-Type: text/csv

   inspector,inspector_rule,month,severity,title,details,recommendation,asset_ids,source_ids,minutes,avoidable_cost
   skyspark,2c4f9a1e-8a3b1c22,2026-11,medium,Reheat open while cooling,"Seen on 6 days across 2 targets; most on VAV-3 (31 h).",Check the reheat valve actuators.,"a.12,a.13",,2280,15300
   ```

4. Returns the result (Section 6.1).

- Novant upserts each row by inspector, rule, and month: a new row
  creates a finding, a changed row updates it, and an unchanged row
  writes nothing. Rows for months Novant no longer keeps are skipped.
- One push is one import, plus the three reads above. An empty grid
  sends no import.
- Cells are written with standard CSV quoting; empty cells are written
  as `""`, which Novant reads as empty.

### 6.1 Result

A one-row grid: `rows` sent, Novant's counts (`created`, `updated`,
`unchanged`, `skipped`), and `droppedIds`, the ids not found in the
project. Any
error throws. Nothing is stored on the connector; the job log keeps
each push's result.

## 7. Scheduling

A SkySpark job runs the push, daily after the rule engine has
refreshed yesterday's sparks:

```
read(novantConn).novantFindings.novantPushFindings
```

- A job shows its status and logs, and is turned off by disabling it.
- A backfill is the same call with a span, eg
  `read(novantConn).novantFindings(2025-12-01..2026-11-30).novantPushFindings`.
- The connector has no schedule of its own: nothing is sent until a
  job is set up.

## 8. Code

| File                       | Contents                                               |
| -------------------------- | ------------------------------------------------------ |
| `NovantFindings.fan`       | Read sparks, roll up per rule and month, build grid    |
| `NovantFindings.fan`       | Also: push, CSV, id checks, result grid                |
| `NovantLib.fan`            | `novantFindings`, `novantPushFindings`                 |
| `NovantClient.fan`         | `importFindings(csv)`: a `text/csv` POST               |
| `NovantConn.fan`           | `novant_push_findings` message                         |
| `lib/findings.trio`        | Defs for `novantId`, `novantSeverity`, `novantRecommendation` |
| `test/NovantFindingsTest.fan` | Default span, `dur` conversion, rollup, CSV, result |

## 9. Not Done Yet

1. `novantFindings` and `novantPushFindings` tested on a real site.
2. Readme: what is sent, the job to set up, and that the key needs
   `edit` access.

## 10. Open Questions

1. **Cost units.** What unit does spark `cost` carry, and does it need
   converting to the project's currency?
2. **`dur` units.** Confirm `dur` is unitless hours on 3.1, or carries
   a unit.
3. **Read time.** How long does a 12-month `ruleSparks` read take on a
   large site?
4. **Timezones.** The default span uses the host's timezone; should it
   use the Novant project's (`/v1/project`) when they differ?
5. **No ids.** Novant must accept a finding with no ids, for rules
   whose targets have no `novantId`.
