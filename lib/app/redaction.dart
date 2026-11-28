/// Removes credentials before diagnostics reach a screen, a log buffer or the console.
String redactCredentials(String text) => text
    .replaceAllMapped(RegExp(r'(https?://)[^/\s@]+@', caseSensitive: false), (m) => '${m[1]}***@')
    .replaceAllMapped(
      RegExp(r'''(["']?(?:api_?key|x-emby-token|(?:access_|refresh_)?token|password|client_secret)["']?\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^&\s,;}]+)''', caseSensitive: false),
      (m) => '${m[1]}***',
    )
    .replaceAllMapped(RegExp(r'((?:proxy-)?authorization\s*:\s*(?:basic|bearer)\s+)\S+', caseSensitive: false), (m) => '${m[1]}***');
