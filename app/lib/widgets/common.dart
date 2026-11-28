import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/sensor_repository.dart';

/// Rounded 24 px card, flat (no heavy shadow).
class OcCard extends StatelessWidget {
  final Widget child;
  final Color color;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double? height;
  const OcCard({
    super.key,
    required this.child,
    this.color = OcColors.card,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final body = Padding(padding: padding, child: child);
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(OcRadius.card),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: height,
        child: onTap == null ? body : InkWell(onTap: onTap, child: body),
      ),
    );
  }
}

/// "92 kPa" with a big number and a small unit suffix.
class BigValue extends StatelessWidget {
  final String value;
  final String unit;
  final double size;
  final Color color;
  const BigValue(this.value, this.unit, {super.key, this.size = 34, this.color = OcColors.ink});

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(
          text: value,
          style: TextStyle(
            fontFamily: sans,
            fontSize: size,
            fontWeight: FontWeight.w500,
            height: 1,
            letterSpacing: -size * 0.03,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (unit.isNotEmpty)
          TextSpan(
            text: unit.startsWith('°') ? unit : ' $unit',
            style: TextStyle(
              fontFamily: sans,
              fontSize: size * 0.42,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
      ]),
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
    );
  }
}

/// Small round icon chip, as in the reference cards.
class IconBadge extends StatelessWidget {
  final IconData icon;
  final Color background;
  final Color color;
  final double size;
  const IconBadge(this.icon, {super.key, this.background = OcColors.surface, this.color = OcColors.ink, this.size = 36});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        child: Icon(icon, size: size * 0.5, color: color),
      );
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleLarge)),
          ?trailing,
        ]),
      );
}

/// Online/offline dot with a label.
class StatusPill extends StatelessWidget {
  final bool online;
  final String? label;
  const StatusPill({super.key, required this.online, this.label});
  @override
  Widget build(BuildContext context) {
    final text = label ?? (online ? 'Device online' : 'Device offline');
    return Semantics(
      label: text,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: OcColors.surface, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: online ? const Color(0xFF7E9474) : OcColors.attention,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: OcColors.ink)),
        ]),
      ),
    );
  }
}

/// Small status chip (good / watch / attention).
class LevelChip extends StatelessWidget {
  final String text;
  final Color color;
  const LevelChip(this.text, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
        child: Text(text,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: OcColors.ink, fontWeight: FontWeight.w600)),
      );
}

class DemoBadge extends StatelessWidget {
  const DemoBadge({super.key});
  @override
  Widget build(BuildContext context) => const LevelChip('Demo data', OcColors.cardDeep);
}

// ---------------------------------------------------------------------------
// Loading / empty / error
// ---------------------------------------------------------------------------

class LoadingBlock extends StatelessWidget {
  final double height;
  const LoadingBlock({super.key, this.height = 120});
  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: const Center(
          child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
}

class EmptyBlock extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  final bool compact;
  const EmptyBlock({
    super.key,
    this.icon = Icons.sensors_off_outlined,
    required this.title,
    required this.message,
    this.action,
    this.compact = false,
  });
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 8 : 24, horizontal: 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: compact ? 22 : 30, color: OcColors.inkSoft),
        const SizedBox(height: 8),
        Text(title, style: t.titleSmall, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(message, style: t.bodySmall, textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 12), action!],
      ]),
    );
  }
}

class ErrorBlock extends StatelessWidget {
  final Object error;
  final VoidCallback? onRetry;
  final bool compact;
  const ErrorBlock({super.key, required this.error, this.onRetry, this.compact = false});
  @override
  Widget build(BuildContext context) {
    final notConfigured = error is DataException && (error as DataException).notConfigured;
    return EmptyBlock(
      icon: notConfigured ? Icons.cloud_off_outlined : Icons.error_outline,
      title: notConfigured ? 'No data source' : 'Could not load data',
      message: '$error',
      compact: compact,
      action: onRetry == null
          ? null
          : OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Try again'),
            ),
    );
  }
}

/// Short screening disclaimer used on several screens.
class Disclaimer extends StatelessWidget {
  const Disclaimer({super.key});
  static const text =
      'OsteoCare AI is a screening and awareness tool, not a medical device. It does not diagnose '
      'any condition. If you have pain, swelling, locking or your knee gives way, see a '
      'physiotherapist or doctor.';
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 16, color: OcColors.inkSoft),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
        ]),
      );
}

/// Pill-shaped segmented choice (1h / 24h / 7d …).
class PillChoice<T> extends StatelessWidget {
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  const PillChoice({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: OcColors.card, borderRadius: BorderRadius.circular(OcRadius.pill)),
      child: Row(children: [
        for (final v in values)
          Expanded(
            child: Semantics(
              selected: v == selected,
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(v),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == selected ? OcColors.ink : Colors.transparent,
                    borderRadius: BorderRadius.circular(OcRadius.pill),
                  ),
                  child: Text(
                    label(v),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: v == selected ? OcColors.background : OcColors.ink,
                          fontSize: 14,
                        ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

String fmtNum(double? v, {int digits = 0}) =>
    v == null || v.isNaN ? '–' : v.toStringAsFixed(digits);

String fmtInt(int? v) {
  if (v == null) return '–';
  final s = v.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String monthName(int m) => _months[m - 1];
String weekdayShort(DateTime d) => _wd[d.weekday - 1];
String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String ago(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inSeconds < 60) return '${d.inSeconds.clamp(0, 59)} s ago';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}
