# NovantExt Spec

**Status:** Current as of 0.43. Last updated 2026-11-28.

The `novantExt` is a SkySpark connector for Novant. It reads live values,
writes values back, and syncs trend data from a Novant project into
SkySpark, using the Novant REST API (`https://api.novant.io/v1`).

Optional features have their own specs:

| Spec                         | Feature                                     |
| ---------------------------- | ------------------------------------------- |
| [findings.md](findings.md)   | Roll up SkySpark rule sparks into Novant findings |

## 1. Connectors

Each `novantConn` maps 1:1 to a Novant project. An API key belongs to
one project, so the key selects the project; no project id is stored.

```
novantConn
dis: "My Building"
novantApiKey: "ak_..."
```

| Tag            | Notes                                                     |
| -------------- | --------------------------------------------------------- |
| `novantConn`   | Marker                                                    |
| `novantApiKey` | Password; stored in the project password store            |
| `novantProj`   | Transient; the project name, set on each ping (`/v1/project`) |

- A connector reaches its project only through its key. Changing the key
  points every record bound to the connector at the new key's project.
- `onOpen` and `onClose` do nothing; each request builds a new
  `NovantClient` from the key.

## 2. Points

A point binds to a connector with `novantConnRef` and to a Novant point
with a scoped point id, `s.{sourceId}.{pointId}`:

```
point
dis: "My Point"
novantConnRef: @conn
novantCur: "s.1.5"
novantWrite: "s.1.5"
novantHis: "s.1.5"
kind: "Number"
unit: "kW"
```

| Tag             | Notes                                     |
| --------------- | ----------------------------------------- |
| `novantConnRef` | Ref to the parent `novantConn`            |
| `novantCur`     | Point id for current values               |
| `novantWrite`   | Point id for writes                       |
| `novantHis`     | Point id for history sync                 |

- `kind` is `Bool` or `Number`; any other kind is a point fault.
- Novant values arrive as `Float`. `Bool` points read `0` as false and
  anything else as true. A non-`Float` value is a fault.

## 3. Cur

- Polling mode is `buckets`. `onSyncCur` is throttled to at most once
  per minute per connector.
- Points are grouped by source (`NovantUtil.eachSource`), and up to 10
  sources are one `/v1/values` request (`source_ids`) for their points.
- A request that fails with 400 or 404 (eg a source deleted in Novant)
  faults only its points. A failed request with several sources is
  retried one source at a time, so only the missing source's points
  fault. Any other error (bad key, rate limit, server down) closes the
  connector.
- A point whose value has a status other than `ok` is set to fault.
- `hisCollectCov` and `hisCollectInterval` are not allowed on a Novant
  point; a point with either is set to fault (Section 5).

## 4. Write

- `onWrite` converts the value to a `Float` (`Bool` as `1`/`0`; null
  stays null) and calls `/v1/write` with the source and point ids from
  `novantWrite`.
- The SkySpark level is clamped to 1 to 16 and passed as `level`. For
  protocols with priority (BACnet) it is the priority array level; for
  others (Modbus) Novant ignores it.

## 5. His

SkySpark's connector framework syncs history one point at a time, which
would be one Novant request per point per day. The connector syncs in
batches instead.

- `onSyncHis` is not supported and throws. `hisCollect` is not supported.
- `novantSyncHis(points, range)` groups points by `novantConnRef` and
  sends each group to its connector as one `novant_batch_sync_his`
  message.
- The connector groups the points by source. Per source:
  - The span is `range` if given; otherwise from the oldest `hisEnd`
    plus 1 min to now, or the last 5 days if no point has `hisEnd`.
  - One `/v1/trends` request per day, `interval=raw`, in the points'
    `tz`, 500 ms apart to stay under the API rate limit.
  - Null and invalid values are skipped, and so is anything at or
    before a point's `hisEnd`.
- `hisStatus` is set transiently to `pending`, then `syncing`, then the
  framework's result. A failed source is logged and the rest continue.

## 6. Learn

| Level        | Rows                                                   |
| ------------ | ------------------------------------------------------ |
| Root         | `Assets`, `Sources`                                    |
| `assets`     | One row per asset (`/v1/assets`), learn id `a.N`       |
| `sources`    | One row per source (`/v1/sources`), learn id `s.N`     |
| `a.N`, `s.N` | The points of that asset or source (`/v1/points`)      |

- A point row sets `point`, `kind`, `unit`, `pointAddr`, `novantCur`
  and `novantHis`, and `novantWrite` if the point is writable.
- Haystack tags from the Novant ontology are added as markers to asset
  and point rows, without clobbering tags already on the row.

## 7. Axon Functions

All are `admin` only.

| Function                     | Purpose                                         |
| ---------------------------- | ----------------------------------------------- |
| `novantLearn(conn, arg)`     | Synchronous learn                               |
| `novantSyncCur(points)`      | Sync current values now                         |
| `novantSyncHis(points, range)` | Batch history sync (Section 5)                |
| `novantProj(conn)`           | Project, from `/v1/project`                     |
| `novantZones(conn)`          | Zones, from `/v1/zones`                         |
| `novantSpaces(conn)`         | Spaces, from `/v1/spaces`                       |
| `novantAssets(conn)`         | Assets, from `/v1/assets`                       |
| `novantSources(conn)`        | Sources, from `/v1/sources`                     |
| `novantPoints(conn, id)`     | Points of an asset (`a.N`) or source (`s.N`)    |
| `novantFindings(conn, span)` | Findings from rule sparks ([findings.md](findings.md)) |
| `novantPushFindings(grid)`   | Push findings to Novant ([findings.md](findings.md)) |

- The list functions return a grid with one row per entity. API fields
  become tags; `props` are flattened into the row and `ontology` is
  reduced to its `haystack` tags.

## 8. NovantClient

- Every request is a `POST` to `https://api.novant.io/v1/{op}` with
  form-encoded args, Basic auth with the API key as the user,
  `Accept-Encoding: gzip`, and `User-Agent: SkySpark/{ver} novantExt/{ver}`.
- A response other than 200 throws `IOErr` with the API's `msg`.
- Requests run on the connector's actor, so one connector makes one
  request at a time.
