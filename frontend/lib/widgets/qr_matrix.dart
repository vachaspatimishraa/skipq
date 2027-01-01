import 'package:material_ui/material_ui.dart';
import '../theme/skipq_theme.dart';

/// Deterministic crisp QR-style matrix widget (no native plugin crashes on web/mobile).
class QrMatrix extends StatelessWidget {
  const QrMatrix({super.key, required this.seed, this.size = 152});

  final String seed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size + 16,
      height: size + 16,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: SkipQColors.borderSubtle),
      ),
      child: CustomPaint(
        size: Size(size, size),
        painter: _QrPainter(seed),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.seed);
  final String seed;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 21;
    final cells = List.generate(n, (_) => List.filled(n, false));

    void finder(int r0, int c0) {
      for (int r = 0; r < 7; r++) {
        for (int c = 0; c < 7; c++) {
          final isBorder = r == 0 || r == 6 || c == 0 || c == 6;
          final isInner = r >= 2 && r <= 4 && c >= 2 && c <= 4;
          cells[r0 + r][c0 + c] = isBorder || isInner;
        }
      }
    }

    finder(0, 0);
    finder(0, n - 7);
    finder(n - 7, 0);

    int h = 0x811c9dc5;
    for (final codeUnit in seed.codeUnits) {
      h ^= codeUnit;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }

    for (int r = 0; r < n; r++) {
      for (int c = 0; c < n; c++) {
        final inFinder = (r < 8 && c < 8) || (r < 8 && c >= n - 8) || (r >= n - 8 && c < 8);
        if (inFinder) continue;
        if (r == 6 || c == 6) {
          cells[r][c] = (r + c).isEven;
          continue;
        }
        h ^= (r * 31 + c * 17);
        h = (h * 0x01000193) & 0xFFFFFFFF;
        cells[r][c] = (h % 10) < 5;
      }
    }

    final paint = Paint()..color = SkipQColors.primary;
    final step = size.width / n;
    for (int r = 0; r < n; r++) {
      for (int c = 0; c < n; c++) {
        if (cells[r][c]) {
          canvas.drawRect(Rect.fromLTWH(c * step, r * step, step + 0.3, step + 0.3), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) => oldDelegate.seed != seed;
}
