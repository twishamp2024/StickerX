import 'dart:convert';

Map<String, Object?> jsonDecodeMap(String s) => (jsonDecode(s) as Map).cast<String, Object?>();
String jsonEncodeMap(Map<String, Object?> m) => jsonEncode(m);
