import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'session.dart';

/// Small on-device cache for Bilibili/Douyin DMs. Bilibili files are scoped
/// by Bilibili uid; Douyin message files are scoped by the owner uid and
/// conversation. Cache failures never break the inbox.
class DmCache {
  static const int maxMessages = 300;

  static int? get _uid => BilibiliSession.uid;

  static Future<File> _file(String name) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$name');
  }

  static Future<Object?> _read(String name) async {
    try {
      final file = await _file(name);
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  static Future<void> _write(String name, Object value) async {
    try {
      final file = await _file(name);
      await file.writeAsString(jsonEncode(value));
    } catch (_) {
      // Cache failures must never break the inbox.
    }
  }

  static Future<List<Map<String, dynamic>>?> _readList(String name) async {
    final value = await _read(name);
    if (value is! List) return null;
    return value
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  static String _sessionsName(int uid, bool mutual) =>
      'bili_dm_sessions_${uid}_${mutual ? 'mutual' : 'all'}.json';

  static String _messagesName(int uid, BigInt talkerId, int sessionType) =>
      'bili_dm_messages_${uid}_${talkerId}_${sessionType}.json';

  static String _profilesName(int uid) => 'bili_dm_profiles_$uid.json';

  static String _safePart(String value) =>
      value.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  static String _douyinMessagesName(
    String ownerUid,
    String conversationId,
    int conversationType,
  ) =>
      'douyin_dm_messages_${_safePart(ownerUid.isEmpty ? 'unknown' : ownerUid)}_${_safePart(conversationId)}_$conversationType.json';

  static Future<List<Map<String, dynamic>>?> loadSessions({
    required bool mutual,
  }) async {
    final uid = _uid;
    if (uid == null) return null;
    return _readList(_sessionsName(uid, mutual));
  }

  static Future<void> saveSessions({
    required bool mutual,
    required List<Map<String, dynamic>> sessions,
  }) async {
    final uid = _uid;
    if (uid == null) return;
    await _write(_sessionsName(uid, mutual), sessions);
  }

  static Future<Map<String, dynamic>?> loadProfiles() async {
    final uid = _uid;
    if (uid == null) return null;
    final value = await _read(_profilesName(uid));
    if (value is! Map) return null;
    return value.cast<String, dynamic>();
  }

  static Future<void> saveProfiles({
    required Map<String, dynamic> profiles,
  }) async {
    final uid = _uid;
    if (uid == null) return;
    await _write(_profilesName(uid), profiles);
  }

  static Future<List<Map<String, dynamic>>?> loadDouyinMessages({
    required String ownerUid,
    required String conversationId,
    required int conversationType,
  }) async {
    return _readList(
      _douyinMessagesName(ownerUid, conversationId, conversationType),
    );
  }

  static Future<void> saveDouyinMessages({
    required String ownerUid,
    required String conversationId,
    required int conversationType,
    required List<Map<String, dynamic>> messages,
  }) async {
    final trimmed = messages.length > maxMessages
        ? messages.sublist(messages.length - maxMessages)
        : messages;
    await _write(
      _douyinMessagesName(ownerUid, conversationId, conversationType),
      trimmed,
    );
  }

  static Future<List<Map<String, dynamic>>?> loadMessages({
    required BigInt talkerId,
    required int sessionType,
  }) async {
    final uid = _uid;
    if (uid == null) return null;
    return _readList(_messagesName(uid, talkerId, sessionType));
  }

  static Future<void> saveMessages({
    required BigInt talkerId,
    required int sessionType,
    required List<Map<String, dynamic>> messages,
  }) async {
    final uid = _uid;
    if (uid == null) return;
    final trimmed = messages.length > maxMessages
        ? messages.sublist(messages.length - maxMessages)
        : messages;
    await _write(_messagesName(uid, talkerId, sessionType), trimmed);
  }

  static String get _noticesName => 'interaction_notices.json';

  static Future<List<Map<String, dynamic>>?> loadInteractionNotices() {
    return _readList(_noticesName);
  }

  static Future<void> saveInteractionNotices(
    List<Map<String, dynamic>> items,
  ) async {
    final kept = items.length > 200 ? items.sublist(items.length - 200) : items;
    await _write(_noticesName, kept);
  }

  static Future<void> clearPlatformCache({required String platform}) async {
    final prefix = platform == 'douyin' ? 'douyin_dm_' : 'bili_dm_';
    try {
      final dir = await getApplicationDocumentsDirectory();
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty
            ? ''
            : entity.uri.pathSegments.last;
        if (name.startsWith(prefix)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<void> clearInteractionNotices({
    required String platform,
  }) async {
    final items = await _readList(_noticesName);
    if (items == null) return;
    await _write(
      _noticesName,
      items.where((item) => '${item['platform'] ?? ''}' != platform).toList(),
    );
  }

  static const _douyinReadStateName = 'douyin_dm_read_state.json';

  static Future<Map<String, dynamic>> loadDouyinReadState() async {
    final value = await _read(_douyinReadStateName);
    if (value is! Map) return <String, dynamic>{};
    return value.cast<String, dynamic>();
  }

  static Future<void> saveDouyinReadState(Map<String, dynamic> state) async {
    await _write(_douyinReadStateName, state);
  }
}
