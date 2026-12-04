import 'dart:convert';

Map<String, dynamic> decodeWebViewState(Object result) {
  final value = jsonDecode(result as String);
  // Android WebView JSON-encodes returned JavaScript strings. WebKit unwraps them.
  return (value is String ? jsonDecode(value) : value) as Map<String, dynamic>;
}
