import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_exception.dart';
import '../../../../core/services/device_service.dart';
import '../../../../core/session/session_manager.dart';

/// The two calls [ApiClient] does not offer for the staff content screens:
/// `PATCH` (subject approval) and a lesson upload that may take minutes (a
/// lecture video), with progress. Same headers as [ApiClient].
class StaffHttp {
  StaffHttp._();

  static Future<Map<String, String>> _headers({bool json = true}) async {
    final token = await SessionManager().currentToken();
    return {
      'Accept': 'application/json',
      'lang': ApiClient.locale,
      'X-Device-ID': await DeviceService.deviceId(),
      if (json) 'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  static Uri _uri(String path) {
    final base = ApiConstants.baseUrl.endsWith('/')
        ? ApiConstants.baseUrl.substring(0, ApiConstants.baseUrl.length - 1)
        : ApiConstants.baseUrl;
    return Uri.parse('$base${path.startsWith('/') ? path : '/$path'}');
  }

  static dynamic _handle(http.Response r, String fallback) {
    dynamic body;
    if (r.body.isNotEmpty) {
      try {
        body = jsonDecode(r.body);
      } catch (_) {
        body = null;
      }
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    throw ApiException.fromBody(r.statusCode, body, fallback: fallback);
  }

  static Never _transport(Object e) {
    if (e is ApiException) throw e;
    if (e is SocketException) throw ApiException(0, 'errors.no_internet'.tr());
    if (e is TimeoutException) throw ApiException(0, 'errors.request_failed'.tr());
    throw ApiException(0, e.toString());
  }

  static Future<dynamic> patch(String path, Map<String, dynamic> body) async {
    try {
      final r = await http
          .patch(_uri(path), headers: await _headers(), body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
      return _handle(r, 'errors.request_failed'.tr());
    } catch (e) {
      _transport(e);
    }
  }

  /// Multipart `POST` with local files ([files]: field name → path).
  /// [onProgress] gets the share sent, 0..1.
  static Future<dynamic> upload(
    String path, {
    Map<String, String> fields = const {},
    Map<String, String> files = const {},
    void Function(double progress)? onProgress,
  }) async {
    try {
      final request = _ProgressRequest('POST', _uri(path), onProgress);
      request.headers.addAll(await _headers(json: false));
      request.fields.addAll(fields);
      for (final f in files.entries) {
        request.files.add(await http.MultipartFile.fromPath(f.key, f.value, contentType: _type(f.value)));
      }
      // A video can take long on a phone connection; the server answers once it is stored.
      final streamed = await request.send().timeout(const Duration(hours: 2));
      final r = await http.Response.fromStream(streamed).timeout(const Duration(minutes: 10));
      return _handle(r, 'errors.request_failed'.tr());
    } catch (e) {
      _transport(e);
    }
  }

  static MediaType? _type(String path) {
    switch (path.split('.').last.toLowerCase()) {
      case 'pdf':
        return MediaType('application', 'pdf');
      case 'mp4':
      case 'm4v':
        return MediaType('video', 'mp4');
      case 'mov':
        return MediaType('video', 'quicktime');
      case 'webm':
        return MediaType('video', 'webm');
      case 'mkv':
        return MediaType('video', 'x-matroska');
      case 'avi':
        return MediaType('video', 'x-msvideo');
      case '3gp':
        return MediaType('video', '3gpp');
      default:
        return null;
    }
  }
}

class _ProgressRequest extends http.MultipartRequest {
  _ProgressRequest(super.method, super.url, this.onProgress);

  final void Function(double progress)? onProgress;

  @override
  http.ByteStream finalize() {
    final stream = super.finalize();
    final cb = onProgress;
    if (cb == null) return stream;
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(stream.transform(StreamTransformer.fromHandlers(handleData: (data, sink) {
      sent += data.length;
      if (total > 0) cb(sent / total);
      sink.add(data);
    })));
  }
}
