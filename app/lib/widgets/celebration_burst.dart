import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Lightweight custom-painted confetti + checkmark celebration banner (0 Lottie assets).
class CelebrationOverlay extends StatefulWidget {
  final String message;

  const CelebrationOverlay({super.key, required this.message});

  @override
  State<CelebrationOverlay> createState() => _CelebrationOverlayState();
}

class _CelebrationOverlayState extends State<CelebrationOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    )..forward();
  }

  @override
  void didUpdateWidget(covariant CelebrationOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_ctrl.value);
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(20, 6, 20, 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: pal.tealTint,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.pastelTeal),
              ),
              child: Row(
                children: [
                  Transform.scale(
                    scale: 0.6 + 0.4 * Curves.elasticOut.transform(_ctrl.value),
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: const BoxDecoration(
                        color: AppColors.statusActive,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.message,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_ctrl.value < 0.98)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _ConfettiBurstPainter(progress: t),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ConfettiBurstPainter extends CustomPainter {
  final double progress;

  _ConfettiBurstPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(38, size.height * 0.5);
    const colors = [
      AppColors.pastelYellow,
      AppColors.pastelTeal,
      AppColors.pastelCoral,
      AppColors.pastelPurple,
    ];
    final alpha = (1.0 - progress).clamp(0.0, 1.0);
    final paint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < 14; i++) {
      final angle = (i / 14.0) * 2 * math.pi;
      final dist = (14 + (i % 3) * 14) * progress;
      final p = Offset(
        origin.dx + math.cos(angle) * dist,
        origin.dy + math.sin(angle) * dist,
      );
      paint.color = colors[i % colors.length].withValues(alpha: alpha);
      canvas.drawCircle(p, (3.6 - 1.6 * progress).clamp(1.2, 4.0), paint);
    }
  }

  @override
  bool shouldRepaint(_ConfettiBurstPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
