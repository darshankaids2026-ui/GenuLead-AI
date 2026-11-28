import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/app_config.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'calibration_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _device;
  late final TextEditingController _url;
  late final TextEditingController _key;
  late final TextEditingController _pName;
  late final TextEditingController _pInfo;
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _authMsg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final p = ref.read(prefsProvider);
    _device = TextEditingController(text: ref.read(settingsProvider).deviceId);
    _url = TextEditingController(text: p.getString('supabase_url') ?? '');
    _key = TextEditingController(text: p.getString('supabase_key') ?? '');
    _pName = TextEditingController(text: p.getString('patient_name') ?? '');
    _pInfo = TextEditingController(text: p.getString('patient_info') ?? '');
  }

  @override
  void dispose() {
    for (final c in [_device, _url, _key, _email, _password, _pName, _pInfo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _saveConnection() async {
    final p = ref.read(prefsProvider);
    await p.setString('supabase_url', _url.text.trim());
    await p.setString('supabase_key', _key.text.trim());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved. Close and reopen the app to connect.')),
    );
  }

  Future<void> _auth({required bool signUp}) async {
    final client = AppConfig.client;
    if (client == null) return;
    setState(() {
      _busy = true;
      _authMsg = null;
    });
    try {
      if (signUp) {
        await client.auth.signUp(email: _email.text.trim(), password: _password.text);
        _authMsg = 'Account created. Check your email if confirmation is required.';
      } else {
        await client.auth.signInWithPassword(email: _email.text.trim(), password: _password.text);
        _authMsg = null;
        ref.invalidate(calibrationProvider);
      }
    } on AuthException catch (e) {
      _authMsg = e.message;
    } catch (e) {
      _authMsg = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final c = context.oc;
    final user = AppConfig.client?.auth.currentUser;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text('Profile', style: context.text.displaySmall),
          const SizedBox(height: 20),
          const SectionLabel('View'),
          const SizedBox(height: 8),
          SegmentedButton<AppRole>(
            segments: const [
              ButtonSegment(value: AppRole.user, label: Text('Simple'), icon: Icon(Icons.person_outline)),
              ButtonSegment(value: AppRole.doctor, label: Text('Doctor'), icon: Icon(Icons.medical_services_outlined)),
            ],
            selected: {settings.role},
            onSelectionChanged: (v) => n.setRole(v.first),
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: c.ink,
              selectedForegroundColor: c.bg,
              foregroundColor: c.inkSoft,
              side: BorderSide(color: c.line),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            settings.role == AppRole.doctor
                ? 'Doctor view shows every metric with reference ranges, gait-cycle charts and comparisons.'
                : 'Simple view uses plain language and big visuals.',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: 20),
          const SectionLabel('Calibration'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(appBar: AppBar(), body: const CalibrationScreen()),
            )),
            icon: const Icon(Icons.tune),
            label: const Text('Calibrate sensors'),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Patient details (for PDF reports)'),
          const SizedBox(height: 8),
          OcCard(
            child: Column(children: [
              TextField(
                controller: _pName,
                decoration: const InputDecoration(labelText: 'Name'),
                onChanged: (v) => ref.read(prefsProvider).setString('patient_name', v.trim()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pInfo,
                decoration: const InputDecoration(labelText: 'Age, side, notes (optional)'),
                onChanged: (v) => ref.read(prefsProvider).setString('patient_info', v.trim()),
              ),
            ]),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Data source'),
          const SizedBox(height: 8),
          OcCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: RadioGroup<SourceKind>(
              groupValue: settings.source,
              onChanged: (v) => n.setSource(v!),
              child: Column(
                children: [
                  for (final s in SourceKind.values)
                    RadioListTile<SourceKind>(
                      value: s,
                      title: Text(s.title, style: context.text.titleSmall),
                      subtitle: Text(
                        switch (s) {
                          SourceKind.demoNormal => 'Recorded sample walk, no hardware needed',
                          SourceKind.demoStiff => 'Sample walk with reduced knee bend',
                          SourceKind.live => AppConfig.supabaseReady
                              ? 'Realtime data from your ESP32'
                              : 'Needs the Supabase connection below',
                        },
                        style: context.text.bodySmall,
                      ),
                      activeColor: c.ink,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Sensor'),
          const SizedBox(height: 8),
          OcCard(
            child: Column(
              children: [
                TextField(
                  controller: _device,
                  decoration: const InputDecoration(labelText: 'Device ID (DEVICE_ID in the firmware)'),
                  onSubmitted: (v) => n.setDeviceId(v.trim()),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    onPressed: () => n.setDeviceId(_device.text.trim()),
                    child: const Text('Use this device'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Supabase connection'),
          const SizedBox(height: 8),
          OcCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppConfig.supabaseReady ? 'Connected.' : 'Not connected.',
                  style: context.text.titleSmall!.copyWith(
                    color: AppConfig.supabaseReady ? c.good : c.watch,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _url,
                  decoration: const InputDecoration(labelText: 'Project URL (https://…supabase.co)'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _key,
                  decoration: const InputDecoration(labelText: 'Publishable / anon key (never the secret key)'),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(onPressed: _saveConnection, child: const Text('Save')),
                ),
              ],
            ),
          ),
          if (AppConfig.supabaseReady) ...[
            const SizedBox(height: 20),
            const SectionLabel('Account'),
            const SizedBox(height: 8),
            OcCard(
              child: user != null
                  ? Row(
                      children: [
                        Expanded(child: Text('Signed in as ${user.email}', style: context.text.bodyLarge)),
                        TextButton(
                          onPressed: () async {
                            await AppConfig.client!.auth.signOut();
                            setState(() {});
                          },
                          child: const Text('Sign out'),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Sign in to keep calibration and sessions in the cloud.',
                          style: context.text.bodyMedium,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(labelText: 'Email'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _password,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: 'Password'),
                        ),
                        if (_authMsg != null) ...[
                          const SizedBox(height: 10),
                          Text(_authMsg!, style: context.text.bodySmall!.copyWith(color: c.watch)),
                        ],
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _busy ? null : () => _auth(signUp: false),
                          child: const Text('Sign in'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _auth(signUp: true),
                          child: const Text('Create account'),
                        ),
                      ],
                    ),
            ),
          ],
          const SizedBox(height: 24),
          Text(
            'OsteoCare AI is a student screening prototype, not a medical device. '
            'It does not diagnose any condition. See a doctor or physiotherapist about pain, swelling, locking or giving way.',
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }
}
