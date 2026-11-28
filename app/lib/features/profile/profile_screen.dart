import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/theme.dart';
import '../../state/providers.dart';
import '../../widgets/body_graphics.dart';
import '../../widgets/common.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _edit(BuildContext context, {required String title, required String initial, required ValueChanged<String> onSave, String? helper}) async {
    final c = TextEditingController(text: initial);
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: OcColors.background,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: Theme.of(ctx).textTheme.headlineSmall),
          const SizedBox(height: 14),
          TextField(
            controller: c,
            autofocus: true,
            decoration: InputDecoration(labelText: title, helperText: helper),
            onSubmitted: (s) => Navigator.pop(ctx, s),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ]),
      ),
    );
    c.dispose();
    if (v != null) onSave(v);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final status = ref.watch(deviceStatusProvider);
    final now = ref.watch(clockProvider)();
    final online = ref.watch(deviceOnlineProvider);

    final String source;
    if (s.demoMode) {
      source = 'Demo data (generated on the phone)';
    } else if (AppConfig.looksLikeSecretKey) {
      source = 'Blocked: this build was given a secret key. Rebuild with the publishable key.';
    } else if (!AppConfig.hasSupabase) {
      source = 'Not configured in this build';
    } else {
      source = 'Supabase · ${Uri.tryParse(AppConfig.supabaseUrl)?.host ?? AppConfig.supabaseUrl}';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/home'),
        ),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          OcCard(
            color: OcColors.cardDeep,
            child: Row(children: [
              Container(
                width: 60,
                height: 60,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: OcColors.background, shape: BoxShape.circle),
                child: Text(s.name.trim().isEmpty ? '?' : s.name.trim()[0].toUpperCase(),
                    style: const TextStyle(fontFamily: serif, fontSize: 28)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.name.isEmpty ? 'No name set' : s.name, style: t.headlineSmall),
                  Text(s.deviceId, style: t.bodySmall),
                ]),
              ),
            ]),
          ),
          const SectionTitle('You'),
          _Tile(
            icon: Icons.person_outline,
            title: 'Name',
            value: s.name.isEmpty ? 'Not set' : s.name,
            onTap: () => _edit(context, title: 'Name', initial: s.name, onSave: n.setName),
          ),
          _Tile(
            icon: Icons.memory,
            title: 'Device ID',
            value: s.deviceId,
            onTap: () => _edit(context,
                title: 'Device ID',
                initial: s.deviceId,
                helper: 'DEVICE_ID in the ESP32 sketch',
                onSave: n.setDeviceId),
          ),
          const SectionTitle('Data source'),
          OcCard(
            color: OcColors.card,
            padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Demo data', style: t.titleMedium),
              subtitle: Text('Show realistic sample data without the hardware', style: t.bodySmall),
              value: s.demoMode,
              onChanged: (v) => n.setDemoMode(v),
            ),
          ),
          const SizedBox(height: 10),
          OcCard(
            color: OcColors.card,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _KV('Source', source),
              _KV('Device', s.demoMode ? 'demo' : s.deviceId),
              _KV(
                'Last reading',
                status.when(
                  loading: () => 'Checking…',
                  error: (e, _) => '$e',
                  data: (d) => d.lastSeen == null ? 'Never' : '${hhmm(d.lastSeen!)} (${ago(d.lastSeen!, now)})',
                ),
              ),
              Row(children: [
                StatusPill(online: online),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    ref.invalidate(deviceStatusProvider);
                    ref.invalidate(liveProvider);
                  },
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Check'),
                ),
              ]),
            ]),
          ),
          const SectionTitle('About'),
          OcCard(
            color: OcColors.card,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                KneeMark(size: 36),
                SizedBox(width: 10),
                Text('OsteoCare AI', style: TextStyle(fontFamily: serif, fontSize: 22)),
              ]),
              const SizedBox(height: 10),
              Text(
                'A student prototype from Chennai Institute of Technology. A wearable with three foot-pressure '
                'sensors (heel, ball, toe) and motion sensors on the thigh and shank streams readings to '
                'Supabase. The app shows them live, summarises history and flags patterns worth watching.',
                style: t.bodyMedium,
              ),
              const SizedBox(height: 10),
              Text('Version 0.1.0', style: t.bodySmall),
            ]),
          ),
          const Disclaimer(),
          const SizedBox(height: 6),
          OutlinedButton(
            onPressed: () => n.resetOnboarding(),
            child: const Text('Show welcome screens again'),
          ),
        ]),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title, value;
  final VoidCallback onTap;
  const _Tile({required this.icon, required this.title, required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: OcCard(
          color: OcColors.card,
          onTap: onTap,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(children: [
            IconBadge(icon, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Theme.of(context).textTheme.labelMedium),
                Text(value, style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
              ]),
            ),
            const Icon(Icons.edit_outlined, size: 18, color: OcColors.inkSoft),
          ]),
        ),
      );
}

class _KV extends StatelessWidget {
  final String k, v;
  const _KV(this.k, this.v);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 100, child: Text(k, style: Theme.of(context).textTheme.labelMedium)),
          Expanded(child: Text(v, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      );
}
