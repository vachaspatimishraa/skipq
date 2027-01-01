import 'package:material_ui/material_ui.dart';
import '../models/models.dart';
import '../theme/skipq_theme.dart';

/// Remote App Update Popup (Optional or Mandatory Force Update).
Future<void> showSkipQUpdateDialog(
  BuildContext context, {
  required AppRelease release,
  required VoidCallback onDismiss,
  required ValueChanged<String> onAction,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !release.forceUpdate,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: release.forceUpdate
                  ? SkipQColors.errorCoral.withValues(alpha: 0.14)
                  : SkipQColors.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.system_update_rounded,
              color: release.forceUpdate ? SkipQColors.errorCoral : SkipQColors.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              release.forceUpdate
                  ? 'Update Required (v${release.latestVersion})'
                  : 'New Update (v${release.latestVersion})',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            release.releaseNotes,
            style: const TextStyle(fontSize: 13, color: SkipQColors.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: SkipQColors.backgroundWarm,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: SkipQColors.borderSubtle),
            ),
            child: Text(
              'Direct APK: ${release.apkDirectUrl}',
              style: const TextStyle(fontSize: 11, color: SkipQColors.textSecondary),
            ),
          ),
        ],
      ),
      actions: [
        if (!release.forceUpdate)
          TextButton(
            onPressed: () {
              onDismiss();
              Navigator.pop(ctx);
            },
            child: const Text('Later'),
          ),
        OutlinedButton(
          onPressed: () {
            onAction('Downloading APK from ${release.apkDirectUrl}');
            if (!release.forceUpdate) Navigator.pop(ctx);
          },
          child: const Text('Download APK'),
        ),
        ElevatedButton(
          onPressed: () {
            onAction('Opening Play Store: ${release.playStoreUrl}');
            if (!release.forceUpdate) Navigator.pop(ctx);
          },
          child: const Text('Play Store'),
        ),
      ],
    ),
  );
}
