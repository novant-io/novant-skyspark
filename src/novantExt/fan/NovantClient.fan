//
// Copyright (c) 2021, Novant LLC
// Licensed under the MIT License
//
// History:
//   12 Nov 2021  Andy Frank  Creation
//    8 Dec 2022  Andy Frank  Update to Apollo
//

using util
using web

**
** NovantClient
**
class NovantClient
{
  ** Constructor.
  new make(Str apiKey)
  {
    this.apiKey = apiKey
    this.skyVer = Pod.find("skyarcd").version.toStr
    this.extVer = NovantExt#.pod.version.toStr
  }

  ** Request project metadata. Throws 'IOErr' if request fails.
  Str:Obj? proj()
  {
    invoke("project", [:])
  }

  ** Request zone list for project. Throws 'IOErr' if request fails.
  [Str:Obj?][] zones()
  {
    res := invoke("zones", [:])
    return res["zones"]
  }

  ** Request space list for project. Throws 'IOErr' if request fails.
  [Str:Obj?][] spaces()
  {
    res := invoke("spaces", [:])
    return res["spaces"]
  }

  ** Request asset list for project. Throws 'IOErr' if request fails.
  [Str:Obj?][] assets()
  {
    res := invoke("assets", [:])
    return res["assets"]
  }

  ** Request source list for project. Throws 'IOErr' if request fails.
  [Str:Obj?][] sources()
  {
    res := invoke("sources", [:])
    return res["sources"]
  }

  ** Request point list for given asset or source. Throws 'IOErr' if request fails.
  [Str:Obj?][] points(Str id)
  {
    req := id.startsWith("a.") ? ["asset_id":id] : ["source_id":id]
    res := invoke("points", req)
    return res["points"]
  }

  **
  ** Request current values for given sources, at most 'maxValsSources'
  ** per request. Throws 'IOErr' if request fails.
  **
  Str:Map vals(Str[] sourceIds, Str[]? pointIds := null)
  {
    args := ["source_ids":sourceIds.join(",")]
    if (pointIds != null) args["point_ids"] = pointIds.join(",")

    res := invoke("values", args)
    map := Str:Obj[:]
    List list := res["values"]
    list.each |Map r|
    {
      id := r["id"]
      map[id] = r
    }
    return map
  }

  ** Update a value for given point. Throws 'IOErr' if request fails.
  Void write(Str sourceId, Str pointId, Obj? val, Int? level := null)
  {
    args := [
      "source_id": sourceId,
      "point_id":  pointId,
      "value":     val?.toStr ?: "null",
    ]
    if (level != null) args["level"] = level.toStr
    invoke("write", args)
  }

  ** Request trend date for given date. Throws 'IOErr' if request fails.
  Void trendsEach(Date date, Str[] pointIds, TimeZone tz, |DateTime ts, Str pid, Obj? val| f)
  {
    args := [
      "date":      date.toStr,
      "point_ids": pointIds.join(","),
      "tz":        tz.name,
      // NOTE: for now always force requesting raw trend data
      // since we want to sync the exact data into SkySpark; but
      // if we ever add a general purpose trend query func we'll
      // need to allow adjust this
      "interval": "raw",
    ]

    res := invoke("trends", args)
    List trends := res["trends"]
    trends.each |Map tr|
    {
      ts := DateTime.fromIso(tr["ts"]).toTimeZone(tz)
      tr.each |v,k|
      {
        if (k == "ts") return
        f(ts, k, v)
      }
    }
  }

  **
  ** Import findings from given CSV and return the response,
  ** including the 'created', 'updated', 'unchanged', and
  ** 'skipped' counts. Throws 'IOErr' if request fails.
  **
  Str:Obj? importFindings(Str csv)
  {
    send("import/findings") |c|
    {
      c.reqHeaders["Content-Type"] = "text/csv; charset=utf-8"
      c.postStr(csv)
    }
  }

  ** Invoke form-encoded API request or throw IOErr if error.
  private Str:Obj? invoke(Str op, Str:Str args)
  {
    send(op) |c| { c.postForm(args) }
  }

  **
  ** Send API request using 'post' to write the request body,
  ** and return the json response. Throws IOErr if the request
  ** fails or the response is not valid json.
  **
  private Str:Obj? send(Str op, |WebClient c| post)
  {
    c := WebClient(`https://api.novant.io/v1/${op}`)
    try
    {
      c.reqHeaders["Authorization"] = "Basic " + "${apiKey}:".toBuf.toBase64
      c.reqHeaders["Accept-Encoding"] = "gzip"
      c.reqHeaders["User-Agent"] = "SkySpark/${skyVer} novantExt/${extVer}"
      post(c)

      // check status before parsing; error bodies may not be json
      body := c.resStr
      if (c.resCode != 200) throw NovantApiErr(c.resCode, toErrMsg(c.resCode, body))

      Str:Obj? json := [:]
      try json = JsonInStream(body.in).readJson
      catch (Err err) throw IOErr("Invalid response from Novant API", err)
      return json
    }
    finally c.close
  }

  **
  ** Error message for a non-200 response: the API's 'msg' if
  ** the body is json, else the HTTP status.
  **
  internal static Str toErrMsg(Int code, Str body)
  {
    try
    {
      msg := (JsonInStream(body.in).readJson as Map)?.get("msg") as Str
      if (msg != null) return "${msg} (HTTP ${code})"
    }
    catch (Err err) {}
    return code == 429
      ? "Rate limit exceeded (HTTP 429)"
      : "Request failed (HTTP ${code})"
  }

  ** Max sources per '/v1/values' request.
  static const Int maxValsSources := 10

  private static const Str:Obj? empty := [:]

  private const Str apiKey
  private const Str skyVer
  private const Str extVer
}

*************************************************************************
** NovantApiErr
*************************************************************************

** IOErr for a non-200 response from the Novant API.
const class NovantApiErr : IOErr
{
  ** Constructor.
  new make(Int code, Str msg, Err? cause := null) : super(msg, cause)
  {
    this.code = code
  }

  ** HTTP status code of the response.
  const Int code

  **
  ** Is this error specific to the request, eg an unknown source,
  ** rather than one that affects every request (bad key, rate
  ** limit, server down)?
  **
  Bool isReqErr() { code == 400 || code == 404 }
}
