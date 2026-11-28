import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analysis/models.dart';
import 'app_config.dart';
import 'session_models.dart';

/// Sessions live on the phone (JSON + raw CSV per session) and, when signed in,
/// in Supabase (`gait_sessions` + `session_metrics`). Raw samples stay on the
/// phone; only computed metrics go to the cloud.
class SessionRepository {
  /// Used instead of files on the web build (browser preview).
  final SharedPreferences? webPrefs;
  final Map<String, String> _webRaw = {};
  SessionRepository({this.webPrefs});

  Directory? _dir;

  List<SessionRecord> _webList() {
    final s = webPrefs?.getString('web_sessions');
    if (s == null) return [];
    return [
      for (final j in jsonDecode(s) as List) SessionRecord.fromJson((j as Map).cast<String, dynamic>()),
    ];
  }

  Future<void> _webSave(List<SessionRecord> l) async =>
      webPrefs?.setString('web_sessions', jsonEncode([for (final r in l) r.toJson()]));

  /// Raw CSV text for export (web keeps it in memory for this visit only).
  Future<String?> rawCsv(String id) async {
    if (kIsWeb) return _webRaw[id];
    final f = await rawCsvFile(id);
    return await f.exists() ? f.readAsString() : null;
  }

  Future<Directory> _root() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationDocumentsDirectory();
    _dir = Directory('${base.path}/sessions');
    await _dir!.create(recursive: true);
    return _dir!;
  }

  Future<File> rawCsvFile(String id) async => File('${(await _root()).path}/$id.csv');

  Future<SessionRecord> save(SessionRecord r, List<SensorSample> raw) async {
    final sb = StringBuffer('${SensorSample.csvHeader}\n');
    for (final s in raw) {
      sb.writeln(s.toRow().join(','));
    }
    if (kIsWeb) {
      _webRaw[r.id] = sb.toString();
      final out = r.copyWith(synced: await _push(r));
      await _webSave([out, ..._webList()]);
      return out;
    }
    final dir = await _root();
    await File('${dir.path}/${r.id}.csv').writeAsString(sb.toString());
    final synced = await _push(r);
    final out = r.copyWith(synced: synced);
    await _write(out);
    return out;
  }

  Future<void> _write(SessionRecord r) async {
    if (kIsWeb) {
      await _webSave([for (final x in _webList()) x.id == r.id ? r : x]);
      return;
    }
    final dir = await _root();
    await File('${dir.path}/${r.id}.json').writeAsString(jsonEncode(r.toJson()));
  }

  Future<bool> _push(SessionRecord r) async {
    final c = AppConfig.client;
    if (c == null || c.auth.currentUser == null || r.isDemo) return false;
    try {
      await c.from('gait_sessions').insert({
        'id': r.id,
        'device_id': r.deviceId,
        'type': r.type.db,
        'started_at': r.startedAt.toUtc().toIso8601String(),
        'ended_at': r.endedAt.toUtc().toIso8601String(),
        'is_demo': r.isDemo,
      });
      await c.from('session_metrics').insert({
        'session_id': r.id,
        'app_version': '1.0.0',
        'metrics': r.metrics,
        'flags': [for (final f in r.flags) f.toJson()],
        'score': r.score,
        'ai_advice': r.advice?.toJson(),
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> updateAdvice(SessionRecord r, AiAdvice a) async {
    final out = r.copyWith(advice: a);
    await _write(out);
    final c = AppConfig.client;
    if (r.synced && c != null && c.auth.currentUser != null) {
      try {
        await c
            .from('session_metrics')
            .update({'ai_advice': a.toJson()})
            .eq('session_id', r.id);
      } catch (_) {}
    }
  }

  Future<List<SessionRecord>> list() async {
    if (kIsWeb) return _webList();
    final dir = await _root();
    final out = <SessionRecord>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        out.add(SessionRecord.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>,
        ));
      } catch (_) {}
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  Future<void> delete(String id) async {
    if (kIsWeb) {
      await _webSave([for (final x in _webList()) if (x.id != id) x]);
      return;
    }
    final dir = await _root();
    for (final ext in ['json', 'csv']) {
      final f = File('${dir.path}/$id.$ext');
      if (await f.exists()) await f.delete();
    }
  }
}
