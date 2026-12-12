import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_platform_service.dart';
import 'sync_backup_models.dart';
import 'webdav_service.dart';

typedef ExportAppData = Future<Map<String, Object?>> Function();
typedef ImportAppData = Future<void> Function(Map<String, Object?> data);

/// Runs `guard` immediately before replacing local data after async preparation.
typedef GuardedImportAppData =
    Future<void> Function(Map<String, Object?> data, void Function() guard);
typedef LocalBackupExporter =
    Future<bool> Function(String fileName, Uint8List bytes);

enum InitialSyncMode { merge, useRemote, useLocal }

class WebDavInitialSyncRequired implements Exception {
  const WebDavInitialSyncRequired();

  @override
  String toString() => '云端已有数据，请选择首次同步方式';
}

class WebDavSyncManager extends ChangeNotifier {
  WebDavSyncManager({LocalBackupExporter? localBackupExporter})
    : _localBackupExporter =
          localBackupExporter ??
          ((fileName, bytes) => createAppPlatformService().exportBackupFile(
            fileName: fileName,
            bytes: bytes,
          ));

  static const _syncFile = 'current.json';
  static const _passwordKey = 'tomatolog_webdav_password';
  static const _urlKey = 'webdav_url';
  static const _usernameKey = 'webdav_username';
  static const _deviceKey = 'webdav_device_id';
  static const _baseKey = 'webdav_sync_base';
  static const _syncPreferencesKey = 'webdav_sync_preferences';
  static const _backupPreferencesKey = 'webdav_backup_preferences';
  static const _localChangedAtKey = 'webdav_local_changed_at';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final LocalBackupExporter _localBackupExporter;
  ExportAppData? _exportData;
  ImportAppData? _importData;
  GuardedImportAppData? _importDataGuarded;
  int Function()? _readLocalRevision;
  bool Function()? _canApplyRemote;
  int _localChangeGeneration = 0;
  Timer? _autoSyncTimer;
  bool _autoSyncPending = false;
  int? _applyingRemoteRevision;
  bool _busy = false;

  String serverUrl = '';
  String username = '';
  bool hasSavedPassword = false;
  String deviceId = '';
  SyncPreferences syncPreferences = const SyncPreferences();
  BackupPreferences backupPreferences = const BackupPreferences();
  DateTime? remoteDataUpdatedAt;
  DateTime _localChangedAt = DateTime.now().toUtc();
  List<BackupEntry> backups = const [];

  bool get configured =>
      serverUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      hasSavedPassword;
  bool get busy => _busy;

  void attach({
    required ExportAppData exportData,
    required ImportAppData importData,
    int Function()? localRevision,
    bool Function()? canApplyRemote,
    GuardedImportAppData? importDataGuarded,
  }) {
    _exportData = exportData;
    _importData = importData;
    _readLocalRevision = localRevision;
    _canApplyRemote = canApplyRemote;
    _importDataGuarded = importDataGuarded;
  }

  Future<void> load() async {
    final preferences = await SharedPreferences.getInstance();
    serverUrl = preferences.getString(_urlKey) ?? '';
    username = preferences.getString(_usernameKey) ?? '';
    deviceId = preferences.getString(_deviceKey) ?? _newDeviceId();
    await preferences.setString(_deviceKey, deviceId);
    hasSavedPassword = (await _secureStorage.read(key: _passwordKey)) != null;
    syncPreferences = _decodePreferences(
      preferences.getString(_syncPreferencesKey),
      SyncPreferences.fromJson,
      const SyncPreferences(),
    );
    backupPreferences = _decodePreferences(
      preferences.getString(_backupPreferencesKey),
      BackupPreferences.fromJson,
      const BackupPreferences(),
    );
    _localChangedAt =
        DateTime.tryParse(
          preferences.getString(_localChangedAtKey) ?? '',
        )?.toUtc() ??
        DateTime.now().toUtc();
    notifyListeners();
  }

  Future<void> saveConnection({
    required String url,
    required String user,
    String? password,
  }) async {
    final normalizedUrl = _normalizeUrl(url);
    final normalizedUser = user.trim();
    if (normalizedUser.isEmpty) throw const FormatException('请输入 WebDAV 用户名');
    WebDavClient(
      baseUrl: Uri.parse(normalizedUrl),
      username: normalizedUser,
      password: password ?? '',
    ).close();
    _checkCredentials(normalizedUrl, password);
    final endpointChanged =
        normalizedUrl != serverUrl || normalizedUser != username;
    if (password != null && password.isNotEmpty) {
      await _secureStorage.write(key: _passwordKey, value: password);
      hasSavedPassword = true;
    }
    serverUrl = normalizedUrl;
    username = normalizedUser;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_urlKey, serverUrl);
    await preferences.setString(_usernameKey, username);
    if (endpointChanged) {
      await preferences.remove(_baseKey);
      syncPreferences = SyncPreferences(enabled: syncPreferences.enabled);
      remoteDataUpdatedAt = null;
      backups = const [];
      await _saveSyncPreferences(preferences);
    }
    notifyListeners();
  }

  void _checkCredentials(String url, String? secret) {
    if (secret != null && secret.isNotEmpty) return;
    if (!hasSavedPassword ||
        serverUrl.isEmpty ||
        Uri.parse(url).origin != Uri.parse(serverUrl).origin) {
      throw const FormatException('请为该服务器输入 WebDAV 密码');
    }
  }

  Future<void> testConnection({
    required String url,
    required String user,
    String? password,
  }) async {
    final normalizedUrl = _normalizeUrl(url);
    _checkCredentials(normalizedUrl, password);
    final secret = await _passwordFor(password);
    final client = WebDavClient(
      baseUrl: Uri.parse(normalizedUrl),
      username: user.trim(),
      password: secret,
    );
    try {
      await client.testConnection();
    } finally {
      client.close();
    }
  }

  Future<void> syncNow({
    InitialSyncMode? initialMode,
  }) => _runExclusive(() async {
    final export = _requireExport();
    final preferences = await SharedPreferences.getInstance();
    final client = await _configuredClient();
    try {
      await client.ensureAppDirectories();
      final revision = _localRevision;
      final data = await export();
      _checkLocalRevision(revision);
      final local = SyncDocument(
        updatedAt: _localChangedAt,
        deviceId: deviceId,
        data: data,
      );
      final path = [...client.syncPath, _syncFile];
      WebDavFile? remoteFile;
      try {
        remoteFile = await client.getFile(path);
      } on WebDavException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
      _checkLocalRevision(revision);
      if (remoteFile == null) {
        await client.put(path, utf8.encode(local.encode()), ifNoneMatch: '*');
        await _saveSuccessfulSync(
          preferences,
          local,
          DateTime.now().toUtc(),
          revision,
        );
        return;
      }

      final remote = SyncDocument.decode(utf8.decode(remoteFile.bytes));
      final baseSource = preferences.getString(_baseKey);
      final base = baseSource == null ? null : SyncDocument.decode(baseSource);
      if (base == null && initialMode == null) {
        throw const WebDavInitialSyncRequired();
      }
      if (base == null && initialMode == InitialSyncMode.useRemote) {
        if (!_sameData(local.data, remote.data)) {
          await _applyRemote(remote.data, revision);
        }
        await _saveSuccessfulSync(
          preferences,
          remote,
          DateTime.now().toUtc(),
          revision,
        );
        return;
      }
      if (base == null && initialMode == InitialSyncMode.useLocal) {
        final result = SyncDocument(
          updatedAt: DateTime.now().toUtc(),
          deviceId: deviceId,
          data: local.data,
        );
        await client.put(
          path,
          utf8.encode(result.encode()),
          ifMatch: _requireStrongEtag(remoteFile),
        );
        await _saveSuccessfulSync(
          preferences,
          result,
          DateTime.now().toUtc(),
          revision,
        );
        return;
      }
      final mergeLocal = base == null
          ? SyncDocument(
              updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              deviceId: local.deviceId,
              data: local.data,
            )
          : local;
      final merged = SyncMerger.merge(
        local: mergeLocal,
        remote: remote,
        base: base,
      );
      final now = DateTime.now().toUtc();
      var result = SyncDocument(
        updatedAt: now,
        deviceId: deviceId,
        data: merged.data,
      );
      final needsLocalUpdate = !_sameData(local.data, merged.data);
      if (needsLocalUpdate) _checkCanApplyRemote(revision);
      if (_sameData(merged.data, remote.data)) {
        result = remote;
      } else {
        await client.put(
          path,
          utf8.encode(result.encode()),
          ifMatch: _requireStrongEtag(remoteFile),
        );
      }
      if (needsLocalUpdate) await _applyRemote(result.data, revision);
      await _saveSuccessfulSync(preferences, result, now, revision);
    } on WebDavException catch (error) {
      if (error.statusCode == 412) {
        throw const WebDavException('云端数据刚刚发生变化，请重新同步');
      }
      rethrow;
    } finally {
      client.close();
    }
  });

  String _requireStrongEtag(WebDavFile file) {
    final etag = file.etag?.trim();
    if (etag == null ||
        etag.length < 2 ||
        !etag.startsWith('"') ||
        etag.indexOf('"', 1) != etag.length - 1) {
      throw const WebDavException('服务器未提供强 ETag，无法安全覆盖云端数据');
    }
    return etag;
  }

  Future<void> createBackup() => _runExclusive(() async {
    final snapshot = BackupSnapshot(
      createdAt: DateTime.now().toUtc(),
      data: await _requireExport()(),
    );
    final client = await _configuredClient();
    try {
      await client.ensureAppDirectories();
      await client.put(
        [...client.backupsPath, snapshot.fileName],
        utf8.encode(snapshot.encode()),
        ifNoneMatch: '*',
      );
      backupPreferences = BackupPreferences(
        enabled: backupPreferences.enabled,
        frequency: backupPreferences.frequency,
        lastBackupAt: snapshot.createdAt.toLocal(),
      );
      final preferences = await SharedPreferences.getInstance();
      await _saveBackupPreferences(preferences);
      await _refreshBackupsWith(client);
    } finally {
      client.close();
    }
  });

  Future<bool> exportLocalBackup() => _runExclusive(() async {
    final snapshot = BackupSnapshot(
      createdAt: DateTime.now().toUtc(),
      data: await _requireExport()(),
    );
    return _localBackupExporter(
      snapshot.fileName,
      Uint8List.fromList(utf8.encode(snapshot.encode())),
    );
  });

  Future<void> refreshRemoteState() => _runExclusive(() async {
    final client = await _configuredClient();
    try {
      await client.ensureAppDirectories();
      try {
        final file = await client.getFile([...client.syncPath, _syncFile]);
        remoteDataUpdatedAt = SyncDocument.decode(
          utf8.decode(file.bytes),
        ).updatedAt.toLocal();
      } on WebDavException catch (error) {
        if (error.statusCode != 404) rethrow;
        remoteDataUpdatedAt = null;
      }
      await _refreshBackupsWith(client);
    } finally {
      client.close();
    }
  });

  Future<void> restoreBackup(BackupEntry entry) => _runExclusive(() async {
    final revision = _localRevision;
    _checkCanApplyRemote(revision);
    final client = await _configuredClient();
    try {
      final bytes = await client.get([...client.backupsPath, entry.fileName]);
      final snapshot = BackupSnapshot.decode(utf8.decode(bytes));
      await _applyRemote(snapshot.data, revision);
      _localChangedAt = DateTime.now().toUtc();
      await _saveLocalChangedAt();
    } finally {
      client.close();
    }
  });

  Future<void> deleteBackup(BackupEntry entry) => _runExclusive(() async {
    final client = await _configuredClient();
    try {
      await client.delete([...client.backupsPath, entry.fileName]);
      await _refreshBackupsWith(client);
    } finally {
      client.close();
    }
  });

  Future<void> setAutoSync(bool enabled) async {
    syncPreferences = SyncPreferences(
      enabled: enabled,
      lastSyncedAt: syncPreferences.lastSyncedAt,
    );
    await _saveSyncPreferences(await SharedPreferences.getInstance());
    notifyListeners();
  }

  Future<void> setAutoBackup(bool enabled) async {
    backupPreferences = BackupPreferences(
      enabled: enabled,
      frequency: backupPreferences.frequency,
      lastBackupAt: backupPreferences.lastBackupAt,
    );
    await _saveBackupPreferences(await SharedPreferences.getInstance());
    notifyListeners();
    if (enabled && configured && _backupDue()) await createBackup();
  }

  Future<void> setBackupFrequency(BackupFrequency frequency) async {
    backupPreferences = BackupPreferences(
      enabled: backupPreferences.enabled,
      frequency: frequency,
      lastBackupAt: backupPreferences.lastBackupAt,
    );
    await _saveBackupPreferences(await SharedPreferences.getInstance());
    notifyListeners();
  }

  void markLocalChanged() {
    if (_applyingRemoteRevision == _localRevision) return;
    _localChangeGeneration++;
    _localChangedAt = DateTime.now().toUtc();
    unawaited(_saveLocalChangedAt());
    _scheduleAutomaticSync();
  }

  void _scheduleAutomaticSync() {
    if (!syncPreferences.enabled || !configured) return;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer(const Duration(seconds: 3), () {
      if (_busy) {
        _autoSyncPending = true;
        return;
      }
      if (syncPreferences.enabled && configured) {
        unawaited(syncNow().catchError((Object _) {}));
      }
    });
  }

  Future<void> runAutomaticTasks() async {
    if (!configured) return;
    if (backupPreferences.enabled && _backupDue()) {
      try {
        await createBackup();
      } on Object {
        // Automatic work is retried next time the app opens.
      }
    }
    if (syncPreferences.enabled) {
      try {
        await syncNow();
      } on Object {
        // Manual actions surface errors; automatic work stays non-blocking.
      }
    }
  }

  bool _backupDue() {
    final last = backupPreferences.lastBackupAt;
    if (last == null) return true;
    final interval = backupPreferences.frequency == BackupFrequency.daily
        ? const Duration(days: 1)
        : const Duration(days: 7);
    return DateTime.now().difference(last) >= interval;
  }

  Future<void> _refreshBackupsWith(WebDavClient client) async {
    final entries = await client.list(client.backupsPath);
    backups =
        entries
            .where(
              (entry) => !entry.isCollection && entry.name.endsWith('.json'),
            )
            .map((entry) {
              final namedTime = _backupTimeFromName(entry.name);
              return BackupEntry(
                fileName: entry.name,
                createdAt: namedTime.millisecondsSinceEpoch == 0
                    ? entry.modifiedAt ?? namedTime
                    : namedTime,
                sizeBytes: entry.size ?? 0,
              );
            })
            .toList()
          ..sort((left, right) => right.createdAt.compareTo(left.createdAt));
    notifyListeners();
  }

  Future<WebDavClient> _configuredClient() async {
    if (!configured) throw StateError('请先配置 WebDAV');
    return WebDavClient(
      baseUrl: Uri.parse(serverUrl),
      username: username,
      password: await _passwordFor(null),
    );
  }

  Future<String> _passwordFor(String? password) async {
    if (password != null && password.isNotEmpty) return password;
    final saved = await _secureStorage.read(key: _passwordKey);
    if (saved == null) throw StateError('请填写 WebDAV 密码');
    return saved;
  }

  ExportAppData _requireExport() =>
      _exportData ?? (throw StateError('WebDAV 尚未连接应用数据'));
  int get _localRevision =>
      _readLocalRevision?.call() ?? _localChangeGeneration;

  void _checkLocalRevision(int revision) {
    if (_localRevision != revision) {
      throw StateError('同步期间本机数据有更新，请重新同步');
    }
  }

  void _checkCanApplyRemote(int revision) {
    _checkLocalRevision(revision);
    if (_canApplyRemote?.call() == false) {
      throw StateError('请先结束当前计时，再应用云端数据');
    }
  }

  Future<void> _applyRemote(Map<String, Object?> data, int revision) async {
    void guard() => _checkCanApplyRemote(revision);
    guard();
    final import = _importData ?? (throw StateError('WebDAV 尚未连接应用数据'));
    final guarded = _importDataGuarded;
    _applyingRemoteRevision = revision;
    try {
      if (guarded == null) {
        await import(data);
      } else {
        await guarded(data, guard);
      }
    } finally {
      _applyingRemoteRevision = null;
    }
  }

  Future<void> _saveSuccessfulSync(
    SharedPreferences preferences,
    SyncDocument document,
    DateTime syncedAt,
    int revision,
  ) async {
    await preferences.setString(_baseKey, document.encode());
    if (_localRevision == revision) {
      _localChangedAt = document.updatedAt;
      await preferences.setString(
        _localChangedAtKey,
        _localChangedAt.toIso8601String(),
      );
    }
    syncPreferences = SyncPreferences(
      enabled: syncPreferences.enabled,
      lastSyncedAt: syncedAt.toLocal(),
    );
    remoteDataUpdatedAt = document.updatedAt.toLocal();
    await _saveSyncPreferences(preferences);
    notifyListeners();
  }

  Future<void> _saveSyncPreferences(SharedPreferences preferences) =>
      preferences.setString(
        _syncPreferencesKey,
        jsonEncode(syncPreferences.toJson()),
      );
  Future<void> _saveBackupPreferences(SharedPreferences preferences) =>
      preferences.setString(
        _backupPreferencesKey,
        jsonEncode(backupPreferences.toJson()),
      );
  Future<void> _saveLocalChangedAt() async =>
      (await SharedPreferences.getInstance()).setString(
        _localChangedAtKey,
        _localChangedAt.toIso8601String(),
      );

  Future<T> _runExclusive<T>(Future<T> Function() action) async {
    if (_busy) throw StateError('另一项 WebDAV 操作正在进行');
    _busy = true;
    notifyListeners();
    try {
      return await action();
    } finally {
      _busy = false;
      if (_autoSyncPending) {
        _autoSyncPending = false;
        _scheduleAutomaticSync();
      }
      notifyListeners();
    }
  }

  static T _decodePreferences<T>(
    String? source,
    T Function(Map<String, Object?> json) decode,
    T fallback,
  ) {
    if (source == null) return fallback;
    try {
      final value = jsonDecode(source);
      return value is Map ? decode(value.cast<String, Object?>()) : fallback;
    } on Object {
      return fallback;
    }
  }

  static String _normalizeUrl(String value) {
    final trimmed = value.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('请输入正确的 HTTP(S) WebDAV 地址');
    }
    return uri
        .replace(path: uri.path.endsWith('/') ? uri.path : '${uri.path}/')
        .toString();
  }

  static bool _sameData(
    Map<String, Object?> left,
    Map<String, Object?> right,
  ) => jsonEncode(_canonical(left)) == jsonEncode(_canonical(right));

  /// The merger emits id-sorted lists while the store keeps logs newest-first,
  /// so a plain jsonEncode comparison never matched and every sync re-uploaded.
  static Object? _canonical(Object? value) {
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key.toString(): _canonical(entry.value),
      };
    }
    if (value is List) {
      final items = value.map(_canonical).toList();
      final isIdList = items.every(
        (item) => item is Map && item['id'] is String,
      );
      if (isIdList) {
        items.sort(
          (a, b) => ((a as Map)['id'] as String).compareTo(
            (b as Map)['id'] as String,
          ),
        );
      }
      return items;
    }
    return value;
  }

  static DateTime _backupTimeFromName(String name) {
    final match = RegExp(
      r'^backup-(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})',
    ).firstMatch(name);
    if (match == null) return DateTime.fromMillisecondsSinceEpoch(0);
    return DateTime.utc(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6)!),
    ).toLocal();
  }

  static String _newDeviceId() {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return '${DateTime.now().microsecondsSinceEpoch}-${base64UrlEncode(bytes)}';
  }

  @override
  void dispose() {
    _disposed = true;
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }
}
