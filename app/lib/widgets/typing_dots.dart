import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../theme/app_colors.dart';

class TypingDots extends StatelessWidget {
  final String label;

  const TypingDots({super.key, this.label = 'Iky is replying...'});

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: pal.botBubble,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: pal.border),
          boxShadow: const [
            BoxShadow(
              color: AppColors.shadowSubtle,
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: i == 1 ? AppColors.pastelTeal : pal.textSecondary,
                  shape: BoxShape.circle,
                ),
              )
                  .animate(onPlay: (c) => c.repeat(reverse: true))
                  .moveY(
                    begin: 0,
                    end: -5,
                    delay: (i * 120).ms,
                    duration: 380.ms,
                    curve: Curves.easeInOut,
                  )
                  .fade(begin: 0.45, end: 1.0, duration: 380.ms),
            ],
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: pal.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
