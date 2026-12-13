import 'dart:async';

import 'http_client.dart';

/// A stored file, as the gateway describes it.
class FileInfo {
  const FileInfo({
    required this.id,
    required this.name,
    required this.contentType,
    required this.size,
    required this.access,
    required this.path,
  });

  factory FileInfo.fromJson(Map<String, Object?> json) => FileInfo(
        id: json['id'].toString(),
        name: json['name']?.toString() ?? '',
        contentType: json['contentType']?.toString() ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        access: json['access']?.toString() ?? 'public',
        path: json['path']?.toString() ?? '',
      );

  final String id;
  final String name;
  final String contentType;

  /// Size in bytes after the gateway's checks (it may be a little smaller than what you sent).
  final int size;

  /// `public` or `private`.
  final String access;

  bool get private => access == 'private';

  /// Address on the gateway, for example `/v1/files/<connection>/<id>`.
  final String path;
}

/// Files of one connection. Get it with `client.files(connectionId)`.
///
/// The gateway checks the type, sniffs the content, strips metadata and enforces
/// storage limits. It rejects anything it does not allow with a standard error.
class Files {
  Files(this._http, String connectionId)
      : _base = '/v1/connections/${Uri.encodeComponent(connectionId)}/files';

  final ApiHttp _http;
  final String _base;

  /// Uploads [bytes]. [contentType] must be one the gateway allows (for example
  /// `image/png`). Files are public unless [private] is set.
  Future<FileInfo> upload(
    List<int> bytes, {
    required String contentType,
    required String name,
    bool private = false,
  }) async {
    final body = await _http.request(
      'POST',
      _base,
      bytes: bytes,
      contentType: contentType,
      headers: {
        'X-File-Name': Uri.encodeComponent(name),
        'X-File-Access': private ? 'private' : 'public',
      },
    );
    final data = body is Map<String, Object?> ? body['data'] : null;
    return FileInfo.fromJson(
      data is Map<String, Object?> ? data : <String, Object?>{},
    );
  }

  /// Deletes a file.
  Future<void> delete(String fileId) async {
    await _http.request('DELETE', '$_base/${Uri.encodeComponent(fileId)}');
  }
}
