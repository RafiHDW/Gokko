import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../cloud_adapter.dart';
import '../../sync_models.dart';
import 'gdrive_folders.dart';

class GDriveFiles {
  final Dio _dio;

  final Map<String, String> _fileIdCache = {};
  final GDriveFolders _folders;
  final Future<String> Function() _getAccessToken;

  GDriveFiles(this._folders, this._getAccessToken, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 120),
            ),
          );

  void clearFileIdCache() => _fileIdCache.clear();

  static const _versionFields = 'id,md5Checksum';

  static String? _versionIn(Object? file) =>
      file is Map ? file['md5Checksum'] as String? : null;

  /// The checksum of the file at [path]; null when there is none. Looks the
  /// file up again: another device may have put a new one there.
  Future<String?> versionOf(String path) async {
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    final parentId = await _folders.findFolder(
      '/${parts.sublist(0, parts.length - 1).join('/')}',
    );
    if (parentId == null) return null;
    final file = await _findFile(parts.last, parentId, await _getToken());
    final id = file?['id'];
    if (id is! String) {
      _fileIdCache.remove(path);
      return null;
    }
    _fileIdCache[path] = id;
    return _versionIn(file);
  }

  Future<String> _getToken() async => await _getAccessToken();

  /// Writes the file and returns its version, see [versionOf].
  Future<String?> upload(String path, String data) async {
    final token = await _getToken();
    final parentId = await _folders.resolvePathToParent(path);
    final fileName = path.split('/').last;
    final cacheKey = path;

    final existingId = _fileIdCache[cacheKey];
    if (existingId != null) {
      try {
        final response = await _dio.patch<Map<String, dynamic>>(
          'https://www.googleapis.com/upload/drive/v3/files/$existingId?uploadType=media&fields=$_versionFields',
          data: data,
          options: Options(
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
          ),
        );
        return _versionIn(response.data);
      } on DioException catch (e) {
        if (e.response?.statusCode != 404) rethrow;
        _fileIdCache.remove(cacheKey);
      }
    }

    final fileId = await _findFileByName(fileName, parentId, token);
    if (fileId != null) {
      final response = await _dio.patch<Map<String, dynamic>>(
        'https://www.googleapis.com/upload/drive/v3/files/$fileId?uploadType=media&fields=$_versionFields',
        data: data,
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
        ),
      );
      _fileIdCache[cacheKey] = fileId;
      return _versionIn(response.data);
    }

    final boundary = 'glaze_boundary_${DateTime.now().millisecondsSinceEpoch}';
    final metadata = jsonEncode({
      'name': fileName,
      'parents': [parentId],
    });

    final body =
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json\r\n\r\n'
        '$data\r\n'
        '--$boundary--';

    final response = await _dio.post<Map<String, dynamic>>(
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=$_versionFields',
      data: body,
      options: Options(
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'multipart/related; boundary=$boundary',
        },
      ),
    );
    final newId = response.data?['id'] as String?;
    if (newId != null) _fileIdCache[cacheKey] = newId;
    return _versionIn(response.data);
  }

  Future<void> uploadBinary(String path, Uint8List data) async {
    final token = await _getToken();
    final parentId = await _folders.resolvePathToParent(path);
    final fileName = path.split('/').last;

    final existingId =
        _fileIdCache[path] ?? await _findFileByName(fileName, parentId, token);
    if (existingId != null) {
      await _dio.patch<void>(
        'https://www.googleapis.com/upload/drive/v3/files/$existingId?uploadType=media',
        data: Stream.fromIterable([data]),
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/octet-stream',
          },
          contentType: 'application/octet-stream',
        ),
      );
      _fileIdCache[path] = existingId;
      return;
    }

    final metaResponse = await _dio.post<Map<String, dynamic>>(
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable',
      data: jsonEncode({
        'name': fileName,
        'parents': [parentId],
      }),
      options: Options(
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      ),
    );
    final location = metaResponse.headers['location']?.first;
    if (location == null) throw Exception('No resumable upload URL');

    final uploadResponse = await _dio.put<Map<String, dynamic>>(
      location,
      data: Stream.fromIterable([data]),
      options: Options(
        headers: {'Content-Length': data.length.toString()},
        contentType: 'application/octet-stream',
      ),
    );
    final newId = uploadResponse.data?['id'] as String?;
    if (newId != null) _fileIdCache[path] = newId;
  }

  Future<String> download(String path) async {
    final token = await _getToken();
    final fileId = await _resolveFileId(path, token);
    final response = await _dio.get<String>(
      'https://www.googleapis.com/drive/v3/files/$fileId?alt=media',
      options: Options(
        headers: {'Authorization': 'Bearer $token'},
        responseType: ResponseType.plain,
      ),
    );
    return response.data ?? '';
  }

  Future<Uint8List> downloadBinary(String path) async {
    final token = await _getToken();
    final fileId = await _resolveFileId(path, token);
    final response = await _dio.get<List<int>>(
      'https://www.googleapis.com/drive/v3/files/$fileId?alt=media',
      options: Options(
        headers: {'Authorization': 'Bearer $token'},
        responseType: ResponseType.bytes,
      ),
    );
    return Uint8List.fromList(response.data ?? []);
  }

  Future<void> deleteFile(String path) async {
    final token = await _getToken();
    final fileId = await _resolveFileId(path, token);
    await _dio.delete<void>(
      'https://www.googleapis.com/drive/v3/files/$fileId',
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );
    _fileIdCache.remove(path);
  }

  /// Moves the file or folder at [path] to Drive's own trash, from where the
  /// user can bring it back for 30 days.
  Future<void> trash(String path) async {
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    if (!path.startsWith('$cloudBase/') || parts.length < 2) {
      throw ArgumentError.value(path, 'path', 'is not in the sync folder');
    }
    final token = await _getToken();
    final parentId = await _folders.findFolder(
      '/${parts.sublist(0, parts.length - 1).join('/')}',
    );
    final id = parentId == null
        ? null
        : await _findFileByName(parts.last, parentId, token);
    if (id == null) throw CloudFileNotFoundException(path);
    await _dio.patch<void>(
      'https://www.googleapis.com/drive/v3/files/$id',
      data: jsonEncode({'trashed': true}),
      options: Options(
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      ),
    );
    _folders.forget(path);
    _fileIdCache.removeWhere(
      (key, _) => key == path || key.startsWith('$path/'),
    );
  }

  /// Null only when Drive answers that there is no such file. A failed lookup
  /// throws: reported as a missing file, it would let a push treat the cloud
  /// as empty and write over data it never read.
  Future<String?> _findFileByName(
    String name,
    String parentId,
    String token,
  ) async => (await _findFile(name, parentId, token))?['id'] as String?;

  Future<Map<String, dynamic>?> _findFile(
    String name,
    String parentId,
    String token,
  ) async {
    try {
      final query = "name='$name' and '$parentId' in parents and trashed=false";
      final response = await _dio.get<Map<String, dynamic>>(
        'https://www.googleapis.com/drive/v3/files',
        queryParameters: {
          'q': query,
          'fields': 'files($_versionFields)',
          // Two devices can create a file of the same name at the same moment.
          // All of them then use the first one.
          'orderBy': 'createdTime',
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final files = response.data?['files'] as List? ?? [];
      return files.isEmpty ? null : files.first as Map<String, dynamic>;
    } on DioException catch (e) {
      // The parent folder itself is gone.
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<String> _resolveFileId(String path, String token) async {
    final cached = _fileIdCache[path];
    if (cached != null) return cached;

    final parentId = await _folders.resolvePathToParent(path);
    final fileName = path.split('/').last;
    final fileId = await _findFileByName(fileName, parentId, token);
    if (fileId == null) throw CloudFileNotFoundException(path);
    _fileIdCache[path] = fileId;
    return fileId;
  }
}
