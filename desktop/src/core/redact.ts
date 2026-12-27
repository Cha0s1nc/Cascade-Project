// Hides sign-in tokens, keys and passwords in text meant to be pasted
// somewhere: the Developer tab's diagnostics, whose stream url carries the
// Jellyfin token as ?ApiKey=. The same rules as the Flutter app's log
// (flutter/lib/core/log.dart redact), so both apps hide the same things.

const HIDDEN = '<redacted>'

const PARAM = /([?&;#](?:api_?key|access_?token|refresh_?token|token|auth|password|passwd|pwd|pw|secret|x-emby-token|x-mediabrowser-token)=)[^&\s#"<>]+/gi
const TOKEN_HEADER = /((?:x-emby-token|x-mediabrowser-token)["']?\s*[:=]\s*["']?)[^\s,;"'}]+/gi
const BEARER = /(authorization["']?\s*[:=]\s*["']?(?:bearer|basic)\s+)[^\s,;"'}]+/gi
const QUOTED_TOKEN = /(\b(?:token|api_?key|access_?token)\s*=\s*")[^"]*"/gi
const JSON_FIELD = /("(?:access_?token|refresh_?token|api_?key|token|password|pw|secret)"\s*:\s*")[^"]*"/gi
const USERINFO = /([a-z][a-z0-9+.-]*:\/\/)[^/\s@:]+:[^/\s@]*@/gi

/** `text` with tokens, keys, passwords and sign-ins in addresses hidden. */
export function redactSecrets(text: string): string {
  return text
    .replace(PARAM, `$1${HIDDEN}`)
    .replace(TOKEN_HEADER, `$1${HIDDEN}`)
    .replace(BEARER, `$1${HIDDEN}`)
    .replace(QUOTED_TOKEN, `$1${HIDDEN}"`)
    .replace(JSON_FIELD, `$1${HIDDEN}"`)
    .replace(USERINFO, `$1${HIDDEN}@`)
}
