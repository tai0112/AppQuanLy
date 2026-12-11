import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../core/config.dart';
import 'local_store.dart';

/// Lỗi API đã dịch sang thông điệp tiếng Việt.
class ApiException implements Exception {
  ApiException(this.message, {this.code, this.status, this.offline = false, this.canceled = false, this.fieldErrors = const {}, this.retryAfter});
  final String message;
  final String? code;
  final int? status;
  final bool offline;
  final bool canceled;
  final Map<String, String> fieldErrors;

  /// Header Retry-After (giây) của phản hồi 429 / 503.
  final Duration? retryAfter;

  /// Lỗi tạm thời — gửi lại sau là được (dữ liệu chưa bị máy chủ từ chối): mất mạng / timeout, huỷ, 408, 425, 429, 5xx.
  /// Ngược lại (4xx khác) là lỗi nghiệp vụ cần người dùng xử lý.
  bool get transient => offline || canceled || status == null || status == 408 || status == 425 || status == 429 || status! >= 500;
  @override
  String toString() => message;
}

/// Client REST: tự gắn JWT, tự refresh khi hết hạn, bóc ApiResponse {success,data,error}.
class ApiClient {
  ApiClient(this.store) {
    _dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 8), receiveTimeout: const Duration(seconds: 20)));
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          o.baseUrl = baseUrl;
          final t = accessToken;
          if (t != null) o.headers['Authorization'] = 'Bearer $t';
          h.next(o);
        },
        onError: (e, h) async {
          final req = e.requestOptions;
          if (e.response?.statusCode == 401 && refreshToken != null && req.extra['retried'] != true && !req.path.contains('/auth/')) {
            if (await _refresh()) {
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
    store.setMeta('accessToken', auth['accessToken'] as String);
    store.setMeta('refreshToken', auth['refreshToken'] as String);
    store.setMeta('user', jsonEncode(auth['user']));
  }

  void clearTokens() {
    store.setMeta('accessToken', null);
    store.setMeta('refreshToken', null);
  }

  Future<bool> _refresh() async {
    if (_refreshing != null) return _refreshing!.future;
    final c = _refreshing = Completer<bool>();
    var ok = false;
    try {
      final r = await Dio(BaseOptions(baseUrl: baseUrl)).post('/api/v1/auth/refresh', data: {'refreshToken': refreshToken});
      saveTokens((r.data as Map)['data'] as Map<String, dynamic>);
      ok = true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        clearTokens();
        onSessionExpired?.call();
      }
    }
    _refreshing = null;
    c.complete(ok);
    return ok;
  }

  Future<T> _call<T>(Future<Response<dynamic>> Function() send) async {
    try {
      final r = await send();
      final body = r.data as Map<String, dynamic>;
      return body['data'] as T;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        throw ApiException('Đã huỷ yêu cầu', canceled: true);
      }
      final ra = int.tryParse(e.response?.headers.value('retry-after')?.trim() ?? '');
      final retryAfter = ra == null || ra < 0 ? null : Duration(seconds: ra);
      final data = e.response?.data;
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
        }
        throw ApiException(msg, code: err['code'] as String?, status: e.response?.statusCode, fieldErrors: fields, retryAfter: retryAfter);
      }
      if (e.response?.statusCode == 403) throw ApiException('Bạn không có quyền dùng chức năng này', status: 403);
      if (e.response?.statusCode == 429) throw ApiException('Thao tác quá nhanh, vui lòng thử lại sau', status: 429, retryAfter: retryAfter);
      if (e.response == null) throw ApiException('Không kết nối được máy chủ', offline: true);
      throw ApiException('Lỗi máy chủ (${e.response?.statusCode})', status: e.response?.statusCode, retryAfter: retryAfter);
    }
  }

  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) =>
      _call<T>(() => _dio.get('/api/v1$path', queryParameters: query, cancelToken: cancelToken));
  Future<T> post<T>(String path, [Object? body]) => _call<T>(() => _dio.post('/api/v1$path', data: body ?? {}));
  Future<T> put<T>(String path, [Object? body]) => _call<T>(() => _dio.put('/api/v1$path', data: body ?? {}));
  Future<T> patch<T>(String path, [Object? body]) => _call<T>(() => _dio.patch('/api/v1$path', data: body ?? {}));
  Future<T> delete<T>(String path) => _call<T>(() => _dio.delete('/api/v1$path'));

  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name) {
    final parts = mime.split('/');
    final form = FormData.fromMap({'id': id, 'file': MultipartFile.fromBytes(bytes, filename: name, contentType: DioMediaType(parts.first, parts.last))});
    return _call<Map<String, dynamic>>(() => _dio.post('/api/v1/files', data: form));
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
