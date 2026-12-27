/// Yılbaşı görünümü: araç çiziminin altına ve üstüne oturan katmanlar.
///
/// Görseller `tool/noel_gorselleri.py` ile üretilir ve [CarPainter] ile aynı
/// koordinatları kullanır; her renkte çalışır. Kapı veya bagaj açılınca kapalı
/// gövdeye ait katmanlar solar, animasyon alttaki çizimden görünür.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/appearance/car_catalog.dart';

/// Yılbaşı görünümü açık mı? Ağaçta yoksa kapalıdır.
class HolidayLook extends InheritedWidget {
  const HolidayLook({super.key, required this.enabled, required super.child});

  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HolidayLook>()?.enabled ??
      false;

  @override
  bool updateShouldNotify(HolidayLook oldWidget) =>
      oldWidget.enabled != enabled;
}

class HolidayCar extends StatelessWidget {
  const HolidayCar({
    super.key,
    required this.model,
    required this.doors,
    required this.trunk,
    required this.time,
    required this.car,
    required this.overlay,
  });

  final CarModel model;

  /// 0 kapalı … 1 açık.
  final double doors;
  final double trunk;

  /// Kar ve ışık döngüsü (0–1).
  final Animation<double> time;

  final Widget car;

  /// Şarj kablosu ve far parıltısı.
  final Widget overlay;

  Widget _layer(String name, {Animation<double>? fade, double opacity = 1}) =>
      Image.asset(
        'assets/cars/noel/$name.webp',
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        opacity: fade ?? AlwaysStoppedAnimation<double>(opacity),
      );

  @override
  Widget build(BuildContext context) {
    final closed = 1.0 - math.max(doors, trunk);
    return Stack(
      fit: StackFit.expand,
      children: [
        _layer('zemin'),
        car,
        _layer('${model.id}_parlak', opacity: closed),
        _layer('${model.id}_sus'),
        for (final phase in const [0, 1])
          _layer(
            '${model.id}_isik$phase',
            fade: time.drive(_Twinkle(phase, 1 - doors)),
          ),
        overlay,
        IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: _Snow(time))),
        ),
      ],
    );
  }
}

/// İki ışık kümesi sırayla parlar.
class _Twinkle extends Animatable<double> {
  _Twinkle(this.phase, this.max);

  final int phase;
  final double max;

  @override
  double transform(double t) {
    final wave = math.sin(t * 2 * math.pi * 5 + phase * math.pi);
    return (max * (.70 + .30 * wave)).clamp(0.0, 1.0);
  }
}

class _Snow extends CustomPainter {
  _Snow(this.time) : super(repaint: time);

  final Animation<double> time;

  static final List<(double, double, double, int, double)> _flakes = () {
    final r = math.Random(12);
    return [
      for (var i = 0; i < 46; i++)
        (
          r.nextDouble(),
          r.nextDouble(),
          .6 + r.nextDouble() * 1.3,
          1 + r.nextInt(2),
          r.nextDouble(),
        ),
    ];
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 400;
    final t = time.value;
    final paint = Paint();
    for (final (x, y, r, speed, sway) in _flakes) {
      // Tam sayı hız: döngü başa dönerken taneler sıçramaz.
      final fall = (y + t * speed) % 1;
      final dx = math.sin((t + sway) * 2 * math.pi) * 5 * s;
      // Üstte ve altta yumuşakça belirip kaybolur.
      final edge = math.min(1.0, math.min(fall, 1 - fall) * 8);
      final at = Offset(x * size.width + dx, fall * size.height * .94);
      paint.color = const Color(0xFF9DB4D6).withValues(alpha: .35 * edge);
      canvas.drawCircle(at, (r + .4) * s, paint);
      paint.color = Colors.white.withValues(alpha: .95 * edge);
      canvas.drawCircle(at, r * s, paint);
    }
  }

  @override
  bool shouldRepaint(_Snow oldDelegate) => oldDelegate.time != time;
}
