# OAuth token fixtures

`oauth-token.json` is a real `POST /api/v1/oauth/token` response
(`grant_type=authorization_code`) captured from a disposable local Vikunja
2.3.0 server (`scripts/real_server.sh start v1`) on 2026-12-20.
`oauth-token-v2.json` is the same exchange through `POST /api/v2/oauth/token`
on Vikunja 2.9.1 (`scripts/real_server.sh start v2`), which adds `$schema`.

Both servers were throwaway instances with a test-only user, deleted right
after capture, so the tokens are not valid anywhere. The same captures
confirmed that the refresh token is accepted by the existing
`/user/token/refresh` endpoint (v1 and v2), so OAuth sessions renew through
`PasswordSessionRefresher` unchanged.
