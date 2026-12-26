import 'dart:math';

import 'package:flutter/material.dart';
import 'package:stickers/src/theme/palette.dart';

/// Fills a screen that has nothing to show yet.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget ghost(double degrees) => Transform.rotate(
      angle: degrees * pi / 180,
      child: const SizedBox.square(dimension: 88, child: DashedBorder()),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: Space.lg),
        child: Column(
          children: [
            SizedBox(
              width: 176,
              height: 128,
              child: Stack(
                children: [
                  Positioned(left: 4, top: 20, child: ghost(-12)),
                  Positioned(right: 4, top: 20, child: ghost(12)),
                  Positioned(
                    left: 34,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: Corner.medium),
                      child: const BoredFace(size: 100),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.xl),
            Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: Space.sm),
            Text(
              message,
              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// The face shown where a pack has no sticker yet.
class BoredFace extends StatelessWidget {
  const BoredFace({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: Corner.medium),
      child: CustomPaint(painter: _BoredFacePainter(scheme.onSurface)),
    );
  }
}

class _BoredFacePainter extends CustomPainter {
  const _BoredFacePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(36, 42), const Offset(45, 42), paint)
      ..drawLine(const Offset(55, 42), const Offset(64, 42), paint)
      ..drawLine(const Offset(40, 60), const Offset(60, 60), paint);
  }

  @override
  bool shouldRepaint(_BoredFacePainter oldDelegate) => color != oldDelegate.color;
}

/// Outlines a place that a sticker can take.
class DashedBorder extends StatelessWidget {
  const DashedBorder({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _DashedBorderPainter(Theme.of(context).colorScheme.outline), child: child);
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path()..addRRect(Corner.medium.toRRect(Offset.zero & size).deflate(1));
    for (final metric in path.computeMetrics()) {
      final step = metric.length / (metric.length / 9).round();
      for (var start = 0.0; start < metric.length; start += step) {
        canvas.drawPath(metric.extractPath(start, start + step * 0.6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) => color != oldDelegate.color;
}
