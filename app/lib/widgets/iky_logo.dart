import 'package:flutter/material.dart';

class IkyLogo extends StatelessWidget {
  final double size;

  const IkyLogo({super.key, this.size = 76});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.25),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/icon/iky_badge.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          color: const Color(0xFF141414),
          alignment: Alignment.center,
          child: Text(
            'i',
            style: TextStyle(
              color: const Color(0xFFF9F7F1),
              fontSize: size * 0.56,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
