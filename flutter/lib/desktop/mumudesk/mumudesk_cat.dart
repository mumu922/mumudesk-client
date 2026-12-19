import 'package:flutter/material.dart';

/// The two ears, white blaze and peach cheeks also work at toolbar size.
class MuMuCat extends StatelessWidget {
  final double size;
  final bool sleepy;
  final bool paws;

  const MuMuCat({super.key, this.size = 42, this.sleepy = false, this.paws = false});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size),
          painter: _Cat(sleepy, paws),
        ),
      );
}

class _Cat extends CustomPainter {
  final bool sleepy;
  final bool paws;
  const _Cat(this.sleepy, this.paws);

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..strokeWidth = size.width < 42 ? 4 : 2.8
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xff43365c);
    final fill = Paint();
    const cream = Color(0xfffffcf5);
    const caramel = Color(0xffffc17f);
    const rose = Color(0xffff9da6);
    canvas.save();
    canvas.scale(size.width / 100);
    final head = Path()
      ..moveTo(11, 45)
      ..quadraticBezierTo(7, 10, 15, 9)
      ..quadraticBezierTo(21, 7, 36, 24)
      ..quadraticBezierTo(50, 20, 64, 24)
      ..quadraticBezierTo(81, 5, 87, 10)
      ..quadraticBezierTo(93, 15, 89, 45)
      ..cubicTo(104, 75, 78, 89, 50, 88)
      ..cubicTo(19, 89, -3, 73, 11, 45)
      ..close();
    canvas.drawPath(head, fill..color = cream);
    canvas.save();
    canvas.clipPath(head);
    canvas.drawOval(const Rect.fromLTWH(-6, -7, 49, 52), fill..color = caramel);
    canvas.drawOval(const Rect.fromLTWH(58, -14, 56, 60), fill..color = const Color(0xffbcb2f4));
    for (final x in [43.0, 50, 57]) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x.toDouble() - 2, 19, 4, x == 50 ? 14 : 10),
              const Radius.circular(4)), fill..color = caramel);
    }
    canvas.restore();
    canvas.drawPath(head, ink);
    for (final mirror in [false, true]) {
      canvas.save();
      if (mirror) {
        canvas.translate(100, 0);
        canvas.scale(-1, 1);
      }
      canvas.drawPath(Path()
        ..moveTo(17, 34)..quadraticBezierTo(14, 9, 28, 28)..close(),
        fill..color = rose);
      canvas.drawOval(const Rect.fromLTWH(17, 58, 14, 8), fill..color = const Color(0xffffbab4));
      if (sleepy) {
        canvas.drawArc(const Rect.fromLTWH(25, 46, 14, 11), 0.25, 2.65, false, ink);
      } else {
        canvas.drawOval(const Rect.fromLTWH(27, 45, 9, 13), fill..color = ink.color);
        if (size.width > 30) canvas.drawCircle(const Offset(30, 48.5), 1.8, fill..color = Colors.white);
      }
      canvas.drawPath(Path()..moveTo(50, 60)..quadraticBezierTo(45, 67, 40, 61), ink);
      canvas.drawLine(const Offset(15, 55), const Offset(3, 52), ink);
      canvas.drawLine(const Offset(15, 63), const Offset(3, 66), ink);
      if (paws) {
        final paw = RRect.fromRectAndRadius(const Rect.fromLTWH(13, 75, 25, 18), const Radius.circular(12));
        canvas.drawRRect(paw, fill..color = cream);
        canvas.drawRRect(paw, ink);
        canvas.drawLine(const Offset(22, 89), const Offset(22, 86), ink);
        canvas.drawLine(const Offset(29, 89), const Offset(29, 86), ink);
      }
      canvas.restore();
    }
    canvas.drawOval(const Rect.fromLTWH(46, 54, 8, 6), fill..color = const Color(0xffe57583));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Cat old) => old.sleepy != sleepy || old.paws != paws;
}

class MuMuBadge extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color color;
  final Color tint;
  const MuMuBadge(this.icon, {super.key, this.size = 36,
    this.color = const Color(0xff6251bc), this.tint = const Color(0xffeeeaff)});

  @override
  Widget build(BuildContext context) => Container(
    width: size, height: size, alignment: Alignment.center,
    decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(size * .36)),
    child: Icon(icon, color: color, size: size * .55),
  );
}

class MuMuHeading extends StatelessWidget {
  final String title;
  final String? caption;
  final IconData? icon;
  final Widget? action;
  const MuMuHeading(this.title, {super.key, this.caption, this.icon, this.action});

  @override
  Widget build(BuildContext context) => Row(children: [
    if (icon == null) const MuMuCat(size: 42, paws: true) else MuMuBadge(icon!),
    const SizedBox(width: 12),
    Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: Color(0xff342e50))),
        if (caption != null) ...[
          const SizedBox(height: 3),
          Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, height: 1.35, color: Color(0xff696480))),
        ],
      ],
    )),
    if (action != null) action!,
  ]);
}
