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
      throw Failure.from(e);
    }
    if (res.statusCode != 200) throw _bad('$path ${res.statusCode}', res.statusCode == 404 ? FailureKind.nothing : FailureKind.server);
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (e) {
      throw Failure.from(e);
    }
    if (body is Map && body['error'] != null) throw _bad('$path ${body['error']}', FailureKind.server);
    return body;
  }

  static Failure _bad(String detail, FailureKind kind) => Failure(detail, kind: kind)..log();
}
