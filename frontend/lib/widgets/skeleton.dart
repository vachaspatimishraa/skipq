import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../theme/skipq_theme.dart';

/// #2 Search Debouncer — avoids sending 1 API request per keystroke.
class Debouncer {
  Debouncer({this.delay = const Duration(milliseconds: 300)});
  final Duration delay;
  Timer? _timer;

  void run(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() => _timer?.cancel();
}

/// #8 Skeleton Loader — prevents blank screens during async fetches.
class SkipQSkeletonCard extends StatelessWidget {
  const SkipQSkeletonCard({super.key, this.height = 76});
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: SkipQColors.borderSubtle.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(color: Colors.white54, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(height: 12, width: 150, color: Colors.white60),
                const SizedBox(height: 8),
                Container(height: 10, width: 95, color: Colors.white54),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// #12 Empty State — helpful guidance with clear call-to-action.
class SkipQEmptyState extends StatelessWidget {
  const SkipQEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.ctaLabel,
    this.onCta,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? ctaLabel;
  final VoidCallback? onCta;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: const BoxDecoration(color: SkipQColors.secondaryContainer, shape: BoxShape.circle),
              child: Icon(icon, color: SkipQColors.primary, size: 28),
            ),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
            if (ctaLabel != null && onCta != null) ...[
              const SizedBox(height: 14),
              ElevatedButton(onPressed: onCta, child: Text(ctaLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
