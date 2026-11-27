import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../analysis/models.dart';
import 'app_config.dart';

/// Stores calibration on the phone and, when signed in, in Supabase
/// (`calibration` table, newest row per user + device wins).
class CalibrationRepository {
  final SharedPreferences prefs;
  CalibrationRepository(this.prefs);

  static const demoAsset = 'assets/demo/demo_calibration.json';

  String _key(String deviceId) => 'calibration:$deviceId';

  Future<Calibration?> load(String deviceId) async {
    if (deviceId == 'demo') {
      return Calibration.fromJson(
        jsonDecode(await rootBundle.loadString(demoAsset)) as Map<String, dynamic>,
      );
    }
    Calibration? local;
    final s = prefs.getString(_key(deviceId));
    if (s != null) {
      local = Calibration.fromJson(jsonDecode(s) as Map<String, dynamic>);
    }
    final client = AppConfig.client;
    if (client != null && client.auth.currentUser != null) {
      try {
        final rows = await client
            .from('calibration')
            .select()
            .eq('device_id', deviceId)
            .order('created_at', ascending: false)
            .limit(1);
        if (rows.isNotEmpty) {
          final remote = Calibration.fromJson(rows.first);
          if (local == null || remote.createdAt.isAfter(local.createdAt)) {
            await prefs.setString(_key(deviceId), jsonEncode(remote.toJson()));
            return remote;
          }
        }
      } catch (_) {
        // offline: fall back to the phone copy
      }
    }
    return local;
  }

  /// Returns true if it was also stored in Supabase.
  Future<bool> save(Calibration c) async {
    await prefs.setString(_key(c.deviceId), jsonEncode(c.toJson()));
    final client = AppConfig.client;
    if (client == null || client.auth.currentUser == null || c.deviceId == 'demo') {
      return false;
    }
    try {
      await client.from('calibration').insert(c.toJson());
      return true;
    } catch (_) {
      return false;
    }
  }
}
