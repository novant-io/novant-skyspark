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
}
