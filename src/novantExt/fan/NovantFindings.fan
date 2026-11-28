//
// Copyright (c) 2026, Novant LLC
// Licensed under the MIT License
//
// History:
//   28 Nov 2026  Andy Frank  Creation
//

using axon
using haystack
using hisExt
using skyarcd
using util

**
** NovantFindings builds Novant findings from SkySpark rule sparks:
** one row per rule per month, across every target of this connector
** with a spark in that month. See 'spec/findings.md'.
**
internal class NovantFindings
{

//////////////////////////////////////////////////////////////////////////
// Build
//////////////////////////////////////////////////////////////////////////

  ** Build the findings grid for given connector rec and optional span.
  static Grid build(Context cx, Dict conn, Obj? range)
  {
    // resolve span; default is first of last month to today
    tz := TimeZone.cur
    Obj span := range == null
      ? defSpan(Date.today(tz))
      : HisLib.toSpan(cx, range, tz)

    // find targets bound to this conn: its points and their equips
    targets := Ref:Dict[:]
    equipIds := Ref:Ref[:]
    cx.proj.readAllList("point and novantConnRef==${conn.id.toCode}").each |p|
    {
      targets[p.id] = p
      equipRef := p["equipRef"] as Ref
      if (equipRef != null) equipIds[equipRef] = equipRef
    }
    cx.proj.readByIdsList(equipIds.vals, false).each |e|
    {
      if (e != null) targets[e.id] = e
    }

    // short-circuit if conn has no targets
    if (targets.isEmpty) return toGrid(conn, Dict#.emptyList)

    // read sparks; resolve ruleSparks by name so we
    // do not take a pod dependency on ruleExt
    fn := cx.findTop("ruleSparks", false) ?: throw Err("Rule ext not enabled")
    Grid sparks := fn.call(cx, Obj?[targets.keys, span, null])

    // read the rules for sparks found
    ruleIds := Ref:Ref[:]
    sparks.each |s| { r := s["ruleRef"] as Ref; if (r != null) ruleIds[r] = r }
    rules := Ref:Dict[:]
    cx.proj.readByIdsList(ruleIds.vals, false).each |r|
    {
      if (r != null) rules[r.id] = r
    }

    // build rows
    list := Dict[,]
    sparks.each |s| { list.add(s) }
    return toGrid(conn, toRows(list, rules, targets))
  }

  ** Default span: first of last month through today.
  internal static DateSpan defSpan(Date today)
  {
    start := (today.firstOfMonth - 1day).firstOfMonth
    return DateSpan(start, today)
  }

//////////////////////////////////////////////////////////////////////////
// Push
//////////////////////////////////////////////////////////////////////////

  **
  ** Push a findings grid from 'build' to Novant using given client,
  ** and return a one-row grid of Novant's counts and the ids dropped
  ** because they are not in the project. Runs on the conn actor.
  **
  static Grid push(NovantClient client, Grid grid)
  {
    // key needs edit access to import findings
    access := client.proj["access"] as Str
    if (access == "read") throw IOErr("API key needs edit access to push findings")

    // ids in project; an unknown id rejects the whole import
    valid := Str:Bool[:]
    client.assets.each  |a| { valid[a["id"]] = true }
    client.sources.each |s| { valid[s["id"]] = true }

    // build csv; dropped collects ids not in project
    dropped := Str[,]
    csv := toCsv(grid, valid, dropped)

    // short-circuit if nothing to send
    Str:Obj? res := [:]
    if (!grid.isEmpty) res = client.importFindings(csv)

    return toResGrid(grid.size, res, dropped)
  }

  ** Result grid for a push.
  internal static Grid toResGrid(Int rows, Str:Obj? res, Str[] dropped)
  {
    gb := GridBuilder()
    gb.addColNames(["rows", "created", "updated", "unchanged", "skipped", "droppedIds"])
    gb.addRow([
      Number.makeInt(rows),
      toNum(res["created"]),
      toNum(res["updated"]),
      toNum(res["unchanged"]),
      toNum(res["skipped"]),
      dropped.isEmpty ? null : dropped.unique.join(","),
    ])
    return gb.toGrid
  }

  private static Number toNum(Obj? v)
  {
    v is Num ? Number.makeInt(((Num)v).toInt) : Number.makeInt(0)
  }

  **
  ** Write the import columns of given findings grid as CSV.
  ** Ids not in 'valid' are removed from the id lists and added
  ** to 'dropped'. A row whose ids are all dropped is still sent.
  **
  internal static Str toCsv(Grid grid, Str:Bool valid, Str[] dropped)
  {
    buf  := StrBuf()
    out  := CsvOutStream(buf.out)
    cols := importCols
    out.writeRow(cols)
    grid.each |row|
    {
      cells := cols.map |c->Str|
      {
        v := row[c]
        if (v == null) return ""
        if (c == "asset_ids" || c == "source_ids") return toValidIds(v, valid, dropped)
        if (v is Number) return ((Number)v).toInt.toStr
        return v.toStr
      }
      out.writeRow(cells)
    }
    out.close
    return buf.toStr
  }

  ** Filter a comma-separated id list to the ids in 'valid'.
  private static Str toValidIds(Obj v, Str:Bool valid, Str[] dropped)
  {
    ids := v.toStr.split(',').findAll |id|
    {
      if (id.isEmpty) return false
      if (valid.containsKey(id)) return true
      dropped.add(id)
      return false
    }
    return ids.join(",")
  }

//////////////////////////////////////////////////////////////////////////
// Rows
//////////////////////////////////////////////////////////////////////////

  **
  ** Roll up sparks into one row per rule per month. Sparks whose
  ** rule or target is not found are skipped (eg orphaned sparks,
  ** or targets bound to another connector).
  **
  internal static Dict[] toRows(Dict[] sparks, Ref:Dict rules, Ref:Dict targets)
  {
    acc := Str:FindingAcc[:] { it.ordered = true }
    sparks.each |s|
    {
      ruleRef   := s["ruleRef"]   as Ref
      targetRef := s["targetRef"] as Ref
      date      := s["date"]      as Date
      if (ruleRef == null || targetRef == null || date == null) return

      rule   := rules[ruleRef]
      target := targets[targetRef]
      if (rule == null || target == null) return

      month := date.firstOfMonth
      key   := "${ruleRef.id} ${month}"
      a := acc[key]
      if (a == null) acc[key] = a = FindingAcc(rule, month)
      a.add(target, date, toMinutes(s["dur"]), s["cost"] as Number)
    }

    rows := acc.vals.map |a->Dict| { a.toRow }
    return rows.sort |Dict x, Dict y->Int|
    {
      c := ((Str)x->month) <=> ((Str)y->month)
      if (c != 0) return c
      return ((Str)x->title) <=> ((Str)y->title)
    }
  }

  ** Convert spark 'dur' to minutes. Unitless is hours, per the
  ** 'dur' def; with a time unit convert via Duration.
  internal static Float toMinutes(Obj? dur)
  {
    n := dur as Number
    if (n == null) return 0f
    if (n.unit == null) return n.toFloat * 60f
    d := n.toDuration(false)
    if (d == null) return n.toFloat * 60f
    return d.toMillis.toFloat / 60_000f
  }

  ** Grid columns, in import CSV order, then debug columns.
  internal static const Str[] cols := [
    // import columns
    "inspector",
    "inspector_rule",
    "month",
    "severity",
    "title",
    "details",
    "recommendation",
    "asset_ids",
    "source_ids",
    "minutes",
    "avoidable_cost",
    // debug columns; not sent
    "ruleRef",
    "targetRefs",
    "unmapped",
  ]

  ** Import columns; the rest are for debugging in SkySpark.
  internal static Str[] importCols() { cols[0..<cols.index("ruleRef")] }

  ** Build grid; meta 'novantConnRef' is the conn the grid is
  ** for, so 'novantPushFindings' can take the grid alone.
  private static Grid toGrid(Dict conn, Dict[] rows)
  {
    gb := GridBuilder()
    gb.setMeta(Etc.makeDict(["novantConnRef":conn.id]))
    gb.addColNames(cols)
    gb.addDictRows(rows)
    return gb.toGrid
  }
}

**************************************************************************
** FindingAcc
**************************************************************************

** Accumulates the sparks of one rule in one month.
internal class FindingAcc
{
  new make(Dict rule, Date month)
  {
    this.rule  = rule
    this.month = month
  }

  Void add(Dict target, Date date, Float minutes, Number? cost)
  {
    targets[target.id] = target
    dates[date] = date
    tmins[target.id] = (tmins[target.id] ?: 0f) + minutes
    this.minutes += minutes
    if (cost != null) this.cost = (this.cost ?: 0f) + cost.toFloat
  }

  Dict toRow()
  {
    // map targets with novantId; others are listed as unmapped
    assetIds  := Str[,]
    sourceIds := Str[,]
    unmapped  := Ref[,]
    targets.each |t|
    {
      nid := (t["novantId"] as Str)?.trim
      if (nid != null && nid.startsWith("a.")) assetIds.add(nid)
      else if (nid != null && nid.startsWith("s.")) sourceIds.add(nid)
      else unmapped.add(t.id)
    }

    return Etc.makeDict([
      "inspector":      "skyspark",
      "inspector_rule": rule.id.id,
      "month":          month.toLocale("YYYY-MM"),
      "severity":       severity,
      "title":          trunc(rule.dis, 255),
      "details":        trunc(details, 10_000),
      "recommendation": trunc((rule["novantRecommendation"] as Str)?.trimToNull, 10_000),
      "asset_ids":      assetIds.isEmpty  ? null : assetIds.unique.join(","),
      "source_ids":     sourceIds.isEmpty ? null : sourceIds.unique.join(","),
      "minutes":        Number.makeInt(minutes.round.toInt),
      "avoidable_cost": cost == null ? null : Number.makeInt((cost * 100f).round.toInt),
      "ruleRef":        rule.id,
      "targetRefs":     targets.keys,
      "unmapped":       unmapped.isEmpty ? null : unmapped,
    ])
  }

  ** Rule 'novantSeverity' if valid, else 'medium'.
  private Str severity()
  {
    s := (rule["novantSeverity"] as Str)?.trim?.lower
    return severities.contains(s ?: "") ? s : "medium"
  }

  ** Evidence summary, then the rule's 'help'.
  private Str details()
  {
    // target with the most minutes
    Ref? worst
    tmins.each |m, id| { if (worst == null || m > tmins[worst]) worst = id }

    days := dates.size == 1 ? "1 day" : "${dates.size} days"
    wdis := targets[worst].dis
    wdur := toDur(tmins[worst])
    s := targets.size == 1
      ? "Seen on ${days} on ${wdis} (${wdur})."
      : "Seen on ${days} across ${targets.size} targets; most on ${wdis} (${wdur})."

    help := (rule["help"] as Str)?.trimToNull
    return help == null ? s : "${s}\n\n${help}"
  }

  ** Format minutes as hours, or minutes under an hour.
  private static Str toDur(Float mins)
  {
    m := mins.round.toInt
    return m < 60 ? "${m} min" : "${(mins / 60f).round.toInt} h"
  }

  private static Str? trunc(Str? s, Int max)
  {
    if (s == null || s.size <= max) return s
    return s[0..<max]
  }

  private static const Str[] severities := ["low", "medium", "high", "critical"]

  const Dict rule
  const Date month
  private Ref:Dict targets := Ref:Dict[:] { it.ordered = true }
  private Date:Date dates  := Date:Date[:]
  private Ref:Float tmins  := Ref:Float[:]
  private Float minutes    := 0f
  private Float? cost      := null
}
