//
// Copyright (c) 2019, Novant LLC
// Licensed under the MIT License
//
// History:
//   18 Nov 2019  Andy Frank   Creation
//    8 Dec 2022  Andy Frank  Update to Apollo
//

using axon
using concurrent
using connExt
using folio
using haystack
using hisExt
using skyarcd

**
** Axon functions for novant
**
const class NovantLib
{
  **
  ** Perform a synchronous learn read on the given connector.
  ** Following columns are returned:
  **   - 'dis': display name of point
  **   - 'point': point marker
  **   - 'kind': point kind
  **   - 'novantCur': address to read live data for point
  **   - 'novantWrite': address to write values back for point
  **   - 'novantHis': address to sync trend data for point
  **
  @Axon { admin = true }
  static Grid novantLearn(Obj conn, Obj? arg := null)
  {
    NovantExt.cur.connActor(conn).learn(arg)
  }

  **
  ** Asynchronously sync given points with the current values.
  ** The proxies may be any value suppored by `toRecList`.
  **
  @Axon { admin = true }
  static Obj? novantSyncCur(Obj points)
  {
    NovantExt.cur.syncCur(points)
  }

  **
  ** Import the latest historical data from one or more external
  ** points. The proxies may be any value suppored by `toRecList`.
  **
  ** Each proxy record must contain:
  **  - `novantConnRef`: references the haystack connector
  **  - `novantHis`: Str identifier of the Novant point id
  **  - `his`: all the standard historized point tags
  **
  ** If the range is unspecified, then an attempt is made to
  ** synchronize any data after 'hisEnd' (last timestamp read).
  **
  ** This method is designed to be run in the context of a
  ** job via the `ext-job::doc`.
  **
  @Axon { admin = true }
  static Void novantSyncHis(Obj proxies, Obj? range := null)
  {
    // batch all points by conn and send entire batch;
    // conn will handle optimizing batching by source_id
    cx := Context.cur
    NovantUtil.eachConn(proxies) |conn, connPoints|
    {
      // short-circuit if nothing todo
      if (connPoints.isEmpty) return

      // resolve range in axon context if non-null
      // before we pass onto conn actor
      Span? span
      if (range != null)
      {
        tz := TimeZone(connPoints.first->tz)
        span = HisLib.toSpan(cx, range, tz)
      }

      // dispatch to conn actor
      msg  := ConnMsg("novant_batch_sync_his", connPoints, span)
      NovantExt.cur.connActor(conn).send(msg)
    }
  }

  **
  ** Build Novant findings from the rule sparks of the targets bound
  ** to the given connector: one row per rule per month. The span is
  ** any value supported by `toSpan`; if null, the first of last month
  ** through today. Nothing is sent to Novant; see `novantPushFindings`.
  **
  ** Columns 'inspector' through 'avoidable_cost' are the Novant
  ** import columns. Columns 'ruleRef', 'targetRefs', and 'unmapped'
  ** (targets without a 'novantId') are for checking only.
  **
  @Axon { admin = true }
  static Grid novantFindings(Obj conn, Obj? span := null)
  {
    cx  := Context.cur
    rec := cx.proj.readById(Etc.toId(conn))
    if (rec.missing("novantConn")) throw ArgErr("Not a novantConn: ${rec.id}")
    return NovantFindings.build(cx, rec, span)
  }

  **
  ** Push a findings grid from `novantFindings` to Novant, to the
  ** connector in the grid's 'novantConnRef' meta. Returns a one-row
  ** grid of Novant's counts ('created', 'updated', 'unchanged',
  ** 'skipped') and 'droppedIds', the ids not found in the project.
  ** The API key needs 'edit' access. Example:
  **
  **   read(novantConn).novantFindings.novantPushFindings
  **
  @Axon { admin = true }
  static Grid novantPushFindings(Grid findings)
  {
    conn := findings.meta["novantConnRef"] as Ref
      ?: throw ArgErr("Grid missing 'novantConnRef' meta; use novantFindings()")
    return NovantExt.cur.connActor(conn).send(ConnMsg("novant_push_findings", findings)).get
  }

  ** Request project information for given connector from the backing Novant project.
  @Axon { admin = true }
  static Grid novantProj(Obj conn)
  {
    NovantExt.cur.connActor(conn).send(ConnMsg("novant_proj")).get
  }

  ** Request zone list for given connector from the backing Novant project.
  @Axon { admin = true }
  static Grid novantZones(Obj conn)
  {
    NovantExt.cur.connActor(conn).send(ConnMsg("novant_zones")).get
  }

  ** Request space list for given connector from the backing Novant project.
  @Axon { admin = true }
  static Grid novantSpaces(Obj conn)
  {
    NovantExt.cur.connActor(conn).send(ConnMsg("novant_spaces")).get
  }

  ** Request asset list for given connector from the backing Novant project.
  @Axon { admin = true }
  static Grid novantAssets(Obj conn)
  {
    NovantExt.cur.connActor(conn).send(ConnMsg("novant_assets")).get
  }

  ** Request source list for given connector from the backing Novant project.
  @Axon { admin = true }
  static Grid novantSources(Obj conn)
  {
    NovantExt.cur.connActor(conn).send(ConnMsg("novant_sources")).get
  }

  ** Request source list for given connector from the backing Novant project.
  @Axon { admin = true }
  static Grid novantPoints(Obj conn, Str sourceId)
  {
    NovantExt.cur.connActor(conn).send(ConnMsg("novant_points", sourceId)).get
  }
}

