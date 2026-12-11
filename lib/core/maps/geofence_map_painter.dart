import 'package:flutter/material.dart';

/// Offline, stylised district map used as the geofence card backdrop.
///
/// Purely decorative: it does not plot real coordinates.
class GeofenceMapPainter extends CustomPainter {
  const GeofenceMapPainter();

  static const Color _land = Color(0xFFE2E8F0);
  static const Color _water = Color(0xFFBFDBFE);
  static const Color _minorRoad = Color(0xFFCBD5E1);
  static const Color _fenceFill = Color(0x333B82F6);
  static const Color _fenceRing = Color(0xFF2563EB);
  static const Color _pulse = Color(0x5516A34A);
  static const Color _pinGlow = Color(0x4016A34A);
  static const Color _pin = Color(0xFF16A34A);

  static final Paint _landPaint = Paint()..color = _land;
  static final Paint _waterPaint = Paint()
    ..color = _water
    ..strokeWidth = 24
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  static final Paint _roadPaint = Paint()
    ..color = Colors.white
    ..strokeWidth = 6
    ..style = PaintingStyle.stroke;
  static final Paint _minorRoadPaint = Paint()
    ..color = _minorRoad
    ..strokeWidth = 3
    ..style = PaintingStyle.stroke;
  static final Paint _fenceFillPaint = Paint()..color = _fenceFill;
  static final Paint _fenceRingPaint = Paint()
    ..color = _fenceRing
    ..strokeWidth = 2
    ..style = PaintingStyle.stroke;
  static final Paint _pulsePaint = Paint()
    ..color = _pulse
    ..strokeWidth = 3
    ..style = PaintingStyle.stroke;
  static final Paint _pinGlowPaint = Paint()..color = _pinGlow;
  static final Paint _pinPaint = Paint()..color = _pin;
  static final Paint _pinCenterPaint = Paint()..color = Colors.white;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), _landPaint);

    final riverPath = Path()
      ..moveTo(0, size.height * 0.25)
      ..cubicTo(
        size.width * 0.35,
        size.height * 0.15,
        size.width * 0.65,
        size.height * 0.85,
        size.width,
        size.height * 0.7,
      );
    canvas.drawPath(riverPath, _waterPaint);

    canvas.drawLine(
      Offset(0, size.height * 0.55),
      Offset(size.width, size.height * 0.35),
      _roadPaint,
    );
    canvas.drawLine(
      Offset(size.width * 0.45, 0),
      Offset(size.width * 0.55, size.height),
      _roadPaint,
    );
    for (double y = 20; y < size.height; y += 35) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), _minorRoadPaint);
    }
    for (double x = 40; x < size.width; x += 55) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), _minorRoadPaint);
    }

    final center = Offset(size.width * 0.5, size.height * 0.45);
    final radius = size.height * 0.42;
    canvas.drawCircle(center, radius, _fenceFillPaint);
    canvas.drawCircle(center, radius, _fenceRingPaint);
    canvas.drawCircle(center, radius * 0.5, _pulsePaint);
    canvas.drawCircle(center, 14, _pinGlowPaint);
    canvas.drawCircle(center, 7, _pinPaint);
    canvas.drawCircle(center, 2.5, _pinCenterPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
