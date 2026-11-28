//
// Copyright (c) 2026, Novant LLC
// Licensed under the MIT License
//
// History:
//   28 Nov 2026  Andy Frank  Creation
//

*************************************************************************
** NovantClientTest
*************************************************************************

class NovantClientTest : Test
{
  Void testErrMsg()
  {
    // json with msg
    verifyEq(NovantClient.toErrMsg(403, Str<|{"msg":"API key does not have required permissions."}|>),
      "API key does not have required permissions. (HTTP 403)")
    verifyEq(NovantClient.toErrMsg(429, Str<|{"msg":"Monthly usage limit exceeded."}|>),
      "Monthly usage limit exceeded. (HTTP 429)")

    // json without msg
    verifyEq(NovantClient.toErrMsg(500, Str<|{"err":"x"}|>), "Request failed (HTTP 500)")
    verifyEq(NovantClient.toErrMsg(500, Str<|["x"]|>), "Request failed (HTTP 500)")

    // not json
    verifyEq(NovantClient.toErrMsg(502, "<html><body>Bad Gateway</body></html>"), "Request failed (HTTP 502)")
    verifyEq(NovantClient.toErrMsg(503, ""), "Request failed (HTTP 503)")
    verifyEq(NovantClient.toErrMsg(429, ""), "Rate limit exceeded (HTTP 429)")
    verifyEq(NovantClient.toErrMsg(429, "<html>Too Many Requests</html>"), "Rate limit exceeded (HTTP 429)")
  }

  Void testApiErr()
  {
    verifyEq(NovantApiErr(400, "x").isReqErr, true)
    verifyEq(NovantApiErr(404, "x").isReqErr, true)
    verifyEq(NovantApiErr(401, "x").isReqErr, false)
    verifyEq(NovantApiErr(403, "x").isReqErr, false)
    verifyEq(NovantApiErr(429, "x").isReqErr, false)
    verifyEq(NovantApiErr(502, "x").isReqErr, false)
    verify(NovantApiErr(404, "x") is IOErr)
    verifyEq(NovantApiErr(404, "Not found (HTTP 404)").msg, "Not found (HTTP 404)")
  }
}
