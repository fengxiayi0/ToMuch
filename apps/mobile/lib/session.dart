import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:archipelago/src/rust/api/simple.dart';

/// Incremented whenever a platform login state is loaded, saved, or cleared.
/// Pages that display session-dependent data can rebuild/reload from this.
final ValueNotifier<int> sessionRevision = ValueNotifier<int>(0);

void _bumpSessionRevision() {
  sessionRevision.value++;
}

class BilibiliSession {
  static String? cookie;
  static String? csrf;
  static String? accessKey;
  static String? refreshToken;

  static bool get isLoggedIn => cookie != null && cookie!.isNotEmpty;
  static bool get canWrite => isLoggedIn && csrf != null && csrf!.isNotEmpty;

  static int? get uid {
    final c = cookie;
    if (c == null) return null;
    final value = cookieField(c, 'DedeUserID');
    return value == null ? null : int.tryParse(value);
  }

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/bili_session.json');
  }

  static Future<void> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final decoded =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final c = (decoded['cookie'] ?? '').toString();
      final t = (decoded['csrf'] ?? '').toString();
      if (c.isNotEmpty) {
        cookie = c;
        csrf = t.isEmpty ? null : t;
        final a = (decoded['accessKey'] ?? '').toString();
        accessKey = a.isEmpty ? null : a;
        final r = (decoded['refreshToken'] ?? '').toString();
        refreshToken = r.isEmpty ? null : r;
      }
    } catch (_) {
      // Corrupt or unavailable storage: keep logged out.
    }
    _bumpSessionRevision();
  }

  static Future<void> logout() async {
    cookie = null;
    csrf = null;
    accessKey = null;
    refreshToken = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Local state is still cleared below.
    }
    _bumpSessionRevision();
  }

  static Future<void> save({
    required String cookie,
    String? csrf,
    String? accessKey,
    String? refreshToken,
  }) async {
    BilibiliSession.cookie = cookie;
    BilibiliSession.csrf = csrf;
    BilibiliSession.accessKey = accessKey;
    BilibiliSession.refreshToken = refreshToken;
    try {
      final file = await _file();
      await file.writeAsString(
        jsonEncode({
          'cookie': cookie,
          'csrf': csrf ?? '',
          'accessKey': accessKey ?? '',
          'refreshToken': refreshToken ?? '',
        }),
      );
    } catch (_) {
      // Keep the in-memory session even if disk persistence fails.
    }
    _bumpSessionRevision();
  }
}

String? cookieField(String cookie, String key) {
  for (final part in cookie.split(';')) {
    final idx = part.indexOf('=');
    if (idx > 0 && part.substring(0, idx).trim() == key) {
      return part.substring(idx + 1).trim();
    }
  }
  return null;
}

class DouyuSession {
  static String? _cookie;
  static Map<String, dynamic>? profile;

  static bool get isLoggedIn => _cookie != null && _cookie!.isNotEmpty;

  static String get cookie => _cookie ?? '';
  static String get nickname => '${profile?['nickname'] ?? ''}';
  static String get avatar => '${profile?['avatar'] ?? ''}';

  static Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/douyu_session.json');
      if (!await file.exists()) return;
      final decoded =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final cookie = (decoded['cookie'] ?? '').toString();
      if (cookie.isEmpty) return;
      _cookie = cookie;
      final rawProfile = decoded['profile'];
      profile = rawProfile is Map ? rawProfile.cast<String, dynamic>() : null;
    } catch (_) {
      _cookie = null;
      profile = null;
    }
    _bumpSessionRevision();
  }

  static Future<void> save(
    String cookie, {
    Map<String, dynamic>? profile,
  }) async {
    _cookie = cookie.trim();
    DouyuSession.profile = profile;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/douyu_session.json');
      await file.writeAsString(
        jsonEncode({'cookie': _cookie, 'profile': profile ?? const {}}),
      );
    } catch (_) {}
    _bumpSessionRevision();
  }

  static Future<void> logout() async {
    _cookie = null;
    profile = null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/douyu_session.json');
      if (await file.exists()) await file.delete();
    } catch (_) {}
    _bumpSessionRevision();
  }
}

class DouyinSession {
  static const String ticketGuardMissingMessage =
      '抖音登录态不完整（缺少 TicketGuard 证书），请到「我的」用手机号或扫码重新登录抖音';
  static Map<String, dynamic>? _data;

  static bool get isLoggedIn => _data != null;
  static bool get hasTicketGuard =>
      (_data?['ticket'] ?? '').toString().isNotEmpty &&
      (_data?['ts_sign'] ?? '').toString().isNotEmpty &&
      (_data?['server_cert'] ?? '').toString().isNotEmpty;
  static String get cookie => (_data?['cookie'] ?? '').toString();

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/douyin_session.json');
  }

  static Future<void> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      final status = jsonDecode(douyinSessionImportJson(json: raw));
      if ((status as Map<String, dynamic>)['loggedIn'] == true) {
        _data = (jsonDecode(raw) as Map<String, dynamic>);
      }
    } catch (_) {
      _data = null;
    }
    _bumpSessionRevision();
  }

  static Future<bool> saveWebCookie(String cookie) async {
    try {
      final status = jsonDecode(
        douyinSessionImportJson(
          json: jsonEncode({'schema': 99, 'cookie': cookie}),
        ),
      );
      if ((status as Map<String, dynamic>)['loggedIn'] != true) return false;
      await saveFromRust();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> saveFromRust() async {
    final raw = douyinSessionExportJson();
    final map = jsonDecode(raw) as Map<String, dynamic>;
    _data = map;
    try {
      final file = await _file();
      await file.writeAsString(raw);
    } catch (_) {
      // Keep the Rust-side session even if disk persistence fails.
    }
    _bumpSessionRevision();
  }

  static Future<void> logout() async {
    try {
      await douyinLogoutJson();
    } catch (_) {
      // Local state is still cleared below.
    }
    _data = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Ignore storage cleanup failures.
    }
    _bumpSessionRevision();
  }
}
