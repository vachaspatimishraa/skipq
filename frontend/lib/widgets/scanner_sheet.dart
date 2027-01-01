import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../theme/skipq_theme.dart';

/// Opens a live camera barcode / QR scanner modal sheet.
/// Returns the scanned code string (or null if dismissed).
Future<String?> openSkipQCameraScanner(
  BuildContext context, {
  required String title,
  required String hint,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => _ScannerSheet(title: title, hint: hint),
  );
}

class _ScannerSheet extends StatefulWidget {
  const _ScannerSheet({required this.title, required this.hint});
  final String title;
  final String hint;

  @override
  State<_ScannerSheet> createState() => _ScannerSheetState();
}

class _ScannerSheetState extends State<_ScannerSheet> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code != null && code.trim().isNotEmpty) {
      _handled = true;
      Navigator.of(context).pop(code.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(widget.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: SkipQColors.primary)),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Toggle Flash',
                    onPressed: () => _controller.toggleTorch(),
                    icon: const Icon(Icons.flash_on_rounded, color: SkipQColors.primary),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 290,
              width: double.infinity,
              child: MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                errorBuilder: (context, error, _) => Container(
                  color: SkipQColors.backgroundWarm,
                  padding: const EdgeInsets.all(20),
                  child: Center(
                    child: Text(
                      'Camera unavailable (${error.errorCode.name}). Use manual entry or tap a product below.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(widget.hint, style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
        ],
      ),
    );
  }
}
