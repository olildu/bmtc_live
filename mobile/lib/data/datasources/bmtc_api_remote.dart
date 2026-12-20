import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/failure.dart';

class BmtcApiRemote {
  static const base = 'https://bmtc.olildu.dpdns.org';
  final http.Client client;
  BmtcApiRemote(this.client);

  Future<dynamic> get(String path, Map<String, String> query) async {
    final uri = Uri.parse('$base$path').replace(queryParameters: query);
    final http.Response res;
    try {
      res = await client.get(uri).timeout(const Duration(seconds: 25));
    } catch (e) {
      throw Failure('Network error: $e');
    }
    if (res.statusCode != 200) throw Failure('Server error ${res.statusCode}');
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (body is Map && body['error'] != null) throw Failure('${body['error']}');
    return body;
  }
}
