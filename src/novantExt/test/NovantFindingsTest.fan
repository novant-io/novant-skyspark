//
// Copyright (c) 2026, Novant LLC
// Licensed under the MIT License
//
// History:
//   28 Nov 2026  Andy Frank  Creation
//

using haystack

*************************************************************************
** NovantFindingsTest
*************************************************************************

class NovantFindingsTest : Test
{
  Void testDefSpan()
  {
    s := NovantFindings.defSpan(Date("2026-11-28"))
    verifyEq(s.start, Date("2026-10-01"))
    verifyEq(s.end,   Date("2026-11-28"))

    s = NovantFindings.defSpan(Date("2026-01-01"))
    verifyEq(s.start, Date("2025-12-01"))
    verifyEq(s.end,   Date("2026-01-01"))
  }

  Void testToMinutes()
  {
    verifyEq(NovantFindings.toMinutes(null), 0f)
    verifyEq(NovantFindings.toMinutes(n(2f)), 120f)
    verifyEq(NovantFindings.toMinutes(n(1.5f, "hr")), 90f)
    verifyEq(NovantFindings.toMinutes(n(30f, "min")), 30f)
  }

  Void testRows()
  {
    r1 := rec("r1", ["dis":"Reheat open while cooling", "help":"Reheat is open.",
                     "novantSeverity":"High", "novantRecommendation":"Check valve."])
    r2 := rec("r2", ["dis":"AHU no SAT"])
    rules := [r1.id:r1, r2.id:r2]

    t1 := rec("t1", ["dis":"VAV-1", "novantId":"a.12"])
    t2 := rec("t2", ["dis":"VAV-2", "novantId":"a.13"])
    t3 := rec("t3", ["dis":"Meter", "novantId":"s.7"])
    t4 := rec("t4", ["dis":"VAV-4"])
    targets := [t1.id:t1, t2.id:t2, t3.id:t3, t4.id:t4]

    sparks := [
      // r1 Nov: t1 twice, t2, t3, t4 (unmapped); one cost missing
      spark(r1, t1, "2026-11-02", 2f,   1.5f),
      spark(r1, t1, "2026-11-03", 3f,   2.25f),
      spark(r1, t2, "2026-11-03", 0.5f, null),
      spark(r1, t3, "2026-11-04", 1f,   1f),
      spark(r1, t4, "2026-11-04", 1f,   null),
      // r1 Oct: separate month
      spark(r1, t1, "2026-10-31", 0.25f, null),
      // r2 Nov: no cost, unmapped only
      spark(r2, t4, "2026-11-10", 0.5f, null),
      // skipped: unknown rule and unknown target
      spark(rec("rx", [:]), t1, "2026-11-10", 1f, null),
      spark(r1, rec("tx", [:]), "2026-11-10", 1f, null),
    ]

    rows := NovantFindings.toRows(sparks, rules, targets)
    verifyEq(rows.size, 3)

    // sorted by month then title
    oct := rows[0]
    verifyEq(oct->month, "2026-10")
    verifyEq(oct->inspector_rule, "r1")
    verifyEq(oct->minutes, n(15f))
    verifyEq(oct["avoidable_cost"], null)
    verifyEq(oct->details, "Seen on 1 day on VAV-1 (15 min).\n\nReheat is open.")

    nov2 := rows[1]
    verifyEq(nov2->month, "2026-11")
    verifyEq(nov2->inspector_rule, "r2")
    verifyEq(nov2->severity, "medium")
    verifyEq(nov2->title, "AHU no SAT")
    verifyEq(nov2["asset_ids"], null)
    verifyEq(nov2["source_ids"], null)
    verifyEq(nov2["recommendation"], null)
    verifyEq(nov2->unmapped, [t4.id])
    verifyEq(nov2->details, "Seen on 1 day on VAV-4 (30 min).")

    nov1 := rows[2]
    verifyEq(nov1->inspector, "skyspark")
    verifyEq(nov1->inspector_rule, "r1")
    verifyEq(nov1->severity, "high")
    verifyEq(nov1->title, "Reheat open while cooling")
    verifyEq(nov1->recommendation, "Check valve.")
    verifyEq(nov1->asset_ids, "a.12,a.13")
    verifyEq(nov1->source_ids, "s.7")
    verifyEq(nov1->minutes, n(450f))
    verifyEq(nov1->avoidable_cost, n(475f))
    verifyEq(nov1->ruleRef, r1.id)
    verifyEq(nov1->targetRefs, Ref[t1.id, t2.id, t3.id, t4.id])
    verifyEq(nov1->unmapped, [t4.id])
    verifyEq(nov1->details,
      "Seen on 3 days across 4 targets; most on VAV-1 (5 h).\n\nReheat is open.")
  }

  private static Dict rec(Str id, Str:Obj tags)
  {
    Etc.makeDict(tags.dup.set("id", Ref(id)))
  }

  private static Dict spark(Dict rule, Dict target, Str date, Float dur, Float? cost)
  {
    Etc.makeDict([
      "spark":     Marker.val,
      "ruleRef":   rule.id,
      "targetRef": target.id,
      "date":      Date(date),
      "dur":       n(dur),
      "cost":      cost == null ? null : n(cost, "\$"),
    ])
  }

  private static Number n(Float v, Str? u := null)
  {
    Number(v, u == null ? null : Unit.fromStr(u))
  }
}
