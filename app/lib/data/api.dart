import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/config.dart';
import 'local_store.dart';

/// Nhóm lỗi để quyết định gửi lại hay không (kế hoạch bảo mật §2.1 / P0.4).
///  - [offline]: không tới được máy chủ (mất mạng, timeout kết nối) → chờ có mạng, không tính vào số lần thử.
///  - [canceled]: người dùng / app huỷ.
///  - [temporary]: máy chủ trả 408 / 425 / 429 / 5xx (kể cả trang HTML 502 / 503 của proxy) → thử lại có giới hạn, theo Retry-After.
///  - [permanent]: 4xx còn lại — 413 (kể cả 413 HTML của proxy), 415, 422, 403, 404… → KHÔNG tự gửi lại; giữ bản nháp để người dùng sửa.
enum ErrorKind { offline, canceled, temporary, permanent }

/// Lỗi API đã dịch sang thông điệp tiếng Việt.
class ApiException implements Exception {
  ApiException(this.message, {this.code, this.status, this.offline = false, this.canceled = false, this.fieldErrors = const {}, this.retryAfter});
  final String message;
  final String? code;
  final int? status;
  final bool offline;
  final bool canceled;
  final Map<String, String> fieldErrors;

  /// Header Retry-After (giây hoặc HTTP-date) của phản hồi 429 / 503; không có header thì lấy `details.retryAfterSeconds`.
  final Duration? retryAfter;

  static ErrorKind classify({int? status, bool offline = false, bool canceled = false}) {
    if (canceled) return ErrorKind.canceled;
    if (offline) return ErrorKind.offline;
    if (status == null) return ErrorKind.temporary; // phản hồi hỏng / không đọc được → coi như tạm thời
    if (status == 408 || status == 425 || status == 429 || status >= 500) return ErrorKind.temporary;
    return ErrorKind.permanent;
  }

  ErrorKind get kind => classify(status: status, offline: offline, canceled: canceled);

  /// Lỗi tạm thời — gửi lại sau là được (dữ liệu chưa bị máy chủ từ chối): mất mạng / timeout, huỷ, 408, 425, 429, 5xx.
  /// Ngược lại (4xx khác) là lỗi nghiệp vụ cần người dùng xử lý.
  bool get transient => kind != ErrorKind.permanent;
  @override
  String toString() => message;
}

/// Đọc Retry-After: số giây hoặc HTTP-date (RFC 7231, vd "Wed, 23 Dec 2026 17:00:00 GMT"). Sai định dạng / âm → null.
Duration? parseRetryAfter(String? raw, {DateTime? now}) {
  final v = raw?.trim();
  if (v == null || v.isEmpty) return null;
  final secs = int.tryParse(v);
  if (secs != null) return secs < 0 ? null : Duration(seconds: secs);
  final m = RegExp(r'^[A-Za-z]{3}, (\d{1,2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$').firstMatch(v);
  if (m == null) return null;
  const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  final mon = months.indexOf(m.group(2)!.toLowerCase());
  if (mon < 0) return null;
  final at = DateTime.utc(int.parse(m.group(3)!), mon + 1, int.parse(m.group(1)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!));
  final d = at.difference((now ?? DateTime.now()).toUtc());
  return d.isNegative ? Duration.zero : d;
}

/// Lỗi khi phản hồi KHÔNG phải ApiResponse JSON (trang HTML / rỗng của NGINX, Cloudflare, IIS…): câu báo + mã ổn định theo mã HTTP.
ApiException nonJsonError(int status, {Duration? retryAfter}) => switch (status) {
  413 => ApiException(
    'Dữ liệu gửi lên quá lớn so với giới hạn máy chủ. Hãy bớt ảnh hoặc rút ngắn nội dung rồi gửi lại.',
    code: 'PAYLOAD_TOO_LARGE',
    status: 413,
  ),
  415 => ApiException('Định dạng tệp không được hỗ trợ', code: 'UNSUPPORTED_MEDIA_TYPE', status: 415),
  403 => ApiException('Bạn không có quyền dùng chức năng này', status: 403),
  404 => ApiException('Không tìm thấy dữ liệu', code: 'NOT_FOUND', status: 404),
  429 => ApiException('Thao tác quá nhanh, vui lòng thử lại sau', code: 'RATE_LIMITED', status: 429, retryAfter: retryAfter),
  502 || 503 || 504 => ApiException('Máy chủ tạm thời chưa sẵn sàng, sẽ tự thử lại sau', code: 'BUSY', status: status, retryAfter: retryAfter),
  _ => ApiException('Lỗi máy chủ ($status)', status: status, retryAfter: retryAfter),
};

/// Client REST: tự gắn JWT, tự refresh khi hết hạn, bóc ApiResponse {success,data,error}.
class ApiClient {
  ApiClient(this.store) {
    _dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 8), receiveTimeout: const Duration(seconds: 20)));
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          o.baseUrl = baseUrl;
          o.extra['loginEpoch'] ??= _loginEpoch;
          final t = accessToken;
          if (t != null) o.headers['Authorization'] = 'Bearer $t';
          h.next(o);
        },
        onError: (e, h) async {
          final req = e.requestOptions;
          // Chỉ làm mới / gửi lại trong CÙNG lượt đăng nhập đã gửi yêu cầu: đã đăng xuất rồi đăng nhập tài khoản khác thì không dùng token của
          // người mới cho yêu cầu cũ (vd. lệnh dừng chia sẻ vị trí của tài khoản trước).
          bool sameLogin() => req.extra['loginEpoch'] == _loginEpoch;
          if (e.response?.statusCode == 401 && refreshToken != null && req.extra['retried'] != true && !req.path.contains('/auth/') && sameLogin()) {
            if (await _refresh() && sameLogin()) {
              req.extra['retried'] = true;
              req.headers['Authorization'] = 'Bearer $accessToken';
              try {
                return h.resolve(await _dio.fetch(req));
              } on DioException catch (e2) {
                return h.next(e2);
              }
            }
          }
          h.next(e);
        },
      ),
    );
  }

  final LocalStore store;
  late final Dio _dio;
  Completer<bool>? _refreshing;

  /// Tăng mỗi khi rời một lượt đăng nhập (xoá token) hoặc bắt đầu lượt mới từ trạng thái chưa đăng nhập. Làm mới token không đổi số này.
  int _loginEpoch = 0;

  /// Chỉ dùng trong test: thay đường truyền HTTP bằng bản giả.
  set testAdapter(HttpClientAdapter adapter) => _dio.httpClientAdapter = adapter;

  /// Gọi khi phiên đăng nhập hết hạn hẳn.
  void Function()? onSessionExpired;

  String get baseUrl => store.meta('apiUrl') ?? AppConfig.defaultApiUrl();
  set baseUrl(String v) => store.setMeta('apiUrl', v.trim().replaceAll(RegExp(r'/+$'), ''));

  String? get accessToken => store.meta('accessToken');
  String? get refreshToken => store.meta('refreshToken');
  bool get isLoggedIn => refreshToken != null;

  String fileUrl(String fileId) => '$baseUrl/files/$fileId';

  /// Header khi tải ảnh `/files/{id}` trực tiếp (Image.network): máy chủ dùng token để kiểm tra quyền xem ảnh.
  Map<String, String>? get fileHeaders {
    final t = accessToken;
    return t == null ? null : {'Authorization': 'Bearer $t'};
  }

  void saveTokens(Map<String, dynamic> auth) {
    if (refreshToken == null) _loginEpoch++;
    store.setMeta('accessToken', auth['accessToken'] as String);
    store.setMeta('refreshToken', auth['refreshToken'] as String);
    store.setMeta('user', jsonEncode(auth['user']));
  }

  void clearTokens() {
    _loginEpoch++;
    store.setMeta('accessToken', null);
    store.setMeta('refreshToken', null);
  }

  Future<bool> _refresh() async {
    if (_refreshing != null) return _refreshing!.future;
    final c = _refreshing = Completer<bool>();
    final epoch = _loginEpoch;
    var ok = false;
    try {
      final r = await Dio(BaseOptions(baseUrl: baseUrl)).post('/api/v1/auth/refresh', data: {'refreshToken': refreshToken});
      // Trong lúc chờ đã đăng xuất / đăng nhập tài khoản khác → bỏ kết quả, không ghi đè token của lượt đăng nhập mới.
      if (epoch == _loginEpoch) {
        saveTokens((r.data as Map)['data'] as Map<String, dynamic>);
        ok = true;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && epoch == _loginEpoch) {
        clearTokens();
        onSessionExpired?.call();
      }
    }
    _refreshing = null;
    c.complete(ok);
    return ok;
  }

  Future<T> _call<T>(Future<Response<dynamic>> Function() send) async {
    final Response<dynamic> r;
    try {
      r = await send();
    } on DioException catch (e) {
      throw toApiException(e);
    }
    final body = r.data;
    // Trang HTML / rỗng trả 200 (cổng wifi, proxy lỗi cấu hình) → lỗi tạm thời, không làm hỏng luồng bằng TypeError.
    if (body is! Map) throw ApiException('Phản hồi không hợp lệ từ máy chủ', code: 'BAD_RESPONSE');
    return body['data'] as T;
  }

  /// Dịch lỗi Dio sang [ApiException] (ApiResponse JSON hoặc trang lỗi không phải JSON của proxy).
  @visibleForTesting
  static ApiException toApiException(DioException e) {
    if (e.type == DioExceptionType.cancel) return ApiException('Đã huỷ yêu cầu', canceled: true);
    final res = e.response;
    if (res == null) return ApiException('Không kết nối được máy chủ', offline: true);
    final status = res.statusCode ?? 0;
    var retryAfter = parseRetryAfter(res.headers.value('retry-after'));
    final data = res.data;
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      final details = err['details'];
      var msg = err['message'] as String? ?? 'Có lỗi xảy ra';
      final fields = <String, String>{};
      if (details is Map && details.isNotEmpty) {
        for (final e in details.entries) {
          fields[e.key.toString()] = e.value.toString();
        }
        msg = details.values.first.toString();
        final ras = details['retryAfterSeconds'];
        if (retryAfter == null && ras is num && ras >= 0) retryAfter = Duration(seconds: ras.toInt());
      }
      return ApiException(msg, code: err['code'] as String?, status: status, fieldErrors: fields, retryAfter: retryAfter);
    }
    return nonJsonError(status, retryAfter: retryAfter);
  }

  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) =>
      _call<T>(() => _dio.get('/api/v1$path', queryParameters: query, cancelToken: cancelToken));
  Future<T> post<T>(String path, [Object? body]) => _call<T>(() => _dio.post('/api/v1$path', data: body ?? {}));
  Future<T> put<T>(String path, [Object? body, CancelToken? cancelToken]) =>
      _call<T>(() => _dio.put('/api/v1$path', data: body ?? {}, cancelToken: cancelToken));
  Future<T> patch<T>(String path, [Object? body]) => _call<T>(() => _dio.patch('/api/v1$path', data: body ?? {}));
  Future<T> delete<T>(String path) => _call<T>(() => _dio.delete('/api/v1$path'));

  /// Tải một ảnh lên (trường `id` gửi TRƯỚC `file`). [onProgress] nhận (đã gửi, tổng) byte; [cancelToken] để người dùng huỷ.
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) {
    final parts = mime.split('/');
    final form = FormData.fromMap({'id': id, 'file': MultipartFile.fromBytes(bytes, filename: name, contentType: DioMediaType(parts.first, parts.last))});
    return _call<Map<String, dynamic>>(() => _dio.post('/api/v1/files', data: form, onSendProgress: onProgress, cancelToken: cancelToken));
  }

  /// Tải nội dung ảnh từ server (để lưu vào tệp trên máy). null = server không còn ảnh này.
  Future<({Uint8List bytes, String mime})?> download(String fileId) async {
    try {
      final r = await _dio.get<List<int>>(
        fileUrl(fileId),
        options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 60)),
      );
      return (bytes: Uint8List.fromList(r.data ?? const []), mime: r.headers.value('content-type') ?? 'image/jpeg');
    } on DioException catch (e) {
      if (e.response == null) throw ApiException('Không kết nối được máy chủ', offline: true);
      if (e.response!.statusCode == 404 || e.response!.statusCode == 403) return null;
      throw ApiException('Lỗi tải ảnh (${e.response!.statusCode})', status: e.response!.statusCode);
    }
  }

  /// Tải bytes qua kênh đã xác thực (`/api/v1$path`, tự gắn/làm mới token). Ném [DioException] để bên gọi phân loại lỗi.
  Future<Response<List<int>>> getBytes(String path, {CancelToken? cancelToken, ProgressCallback? onReceiveProgress, Duration? timeout}) =>
      _dio.get<List<int>>(
        '/api/v1$path',
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
        options: Options(responseType: ResponseType.bytes, receiveTimeout: timeout ?? const Duration(seconds: 60)),
      );

  Future<bool> ping() async {
    try {
      final r = await Dio(BaseOptions(connectTimeout: const Duration(seconds: 3))).get('$baseUrl/health');
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
