import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';

/// Interactive signature capture matching the Review & Sign flow:
/// segmented Draw / Type toggle, dotted canvas, and cursive preview.
class SignaturePad extends StatefulWidget {
  const SignaturePad({
    super.key,
    required this.signatureType,
    required this.drawnPath,
    required this.typedSignature,
    required this.onTypeChanged,
    required this.onDrawnPathChanged,
    required this.onTypedChanged,
    required this.accentColor,
  });

  final String signatureType;
  final String drawnPath;
  final String typedSignature;
  final ValueChanged<String> onTypeChanged;
  final ValueChanged<String> onDrawnPathChanged;
  final ValueChanged<String> onTypedChanged;
  final Color accentColor;

  @override
  State<SignaturePad> createState() => _SignaturePadState();
}

class _SignaturePadState extends State<SignaturePad> {
  final List<List<Offset>> _strokes = [];
  late final TextEditingController _typedController;

  @override
  void initState() {
    super.initState();
    _typedController = TextEditingController(text: widget.typedSignature);
    if (widget.drawnPath.isNotEmpty) {
      _strokes.addAll(_parseNormalizedStrokes(widget.drawnPath));
    }
  }

  @override
  void dispose() {
    _typedController.dispose();
    super.dispose();
  }

  void _emitPath() {
    if (_strokes.isEmpty) {
      widget.onDrawnPathChanged('');
      return;
    }
    final buf = StringBuffer();
    for (final stroke in _strokes) {
      if (stroke.isEmpty) continue;
      buf.write(
        'M ${stroke.first.dx.toStringAsFixed(3)},${stroke.first.dy.toStringAsFixed(3)}',
      );
      for (int i = 1; i < stroke.length; i++) {
        buf.write(
          ' L ${stroke[i].dx.toStringAsFixed(3)},${stroke[i].dy.toStringAsFixed(3)}',
        );
      }
      buf.write(' ');
    }
    widget.onDrawnPathChanged(buf.toString().trim());
  }

  Offset _normalize(Offset local, Size size) {
    final dx = (local.dx / size.width).clamp(0.0, 1.0);
    final dy = (local.dy / size.height).clamp(0.0, 1.0);
    return Offset(dx, dy);
  }

  @override
  Widget build(BuildContext context) {
    final isDraw = widget.signatureType == 'draw';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AppColors.pageBackground,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.borderLight),
          ),
          child: Row(
            children: [
              _SegmentButton(
                key: const ValueKey('sig_tab_draw'),
                label: 'Draw signature',
                selected: isDraw,
                onTap: () => widget.onTypeChanged('draw'),
              ),
              _SegmentButton(
                key: const ValueKey('sig_tab_type'),
                label: 'Type signature',
                selected: !isDraw,
                onTap: () => widget.onTypeChanged('type'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (isDraw) ...[
          LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, 168);
              return Container(
                height: size.height,
                decoration: BoxDecoration(
                  color: AppColors.pageBackground,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.borderLight),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        key: const ValueKey('sig_draw_canvas'),
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (details) {
                          setState(() {
                            _strokes.add([
                              _normalize(details.localPosition, size),
                            ]);
                          });
                        },
                        onPanUpdate: (details) {
                          if (_strokes.isEmpty) return;
                          setState(() {
                            _strokes.last.add(
                              _normalize(details.localPosition, size),
                            );
                          });
                        },
                        onPanEnd: (_) => _emitPath(),
                        child: CustomPaint(
                          painter: _SignatureCanvasPainter(
                            strokes: _strokes,
                            strokeColor: AppColors.textPrimary,
                            showDots: true,
                          ),
                        ),
                      ),
                    ),
                    if (_strokes.isEmpty)
                      IgnorePointer(
                        child: Center(
                          child: Text(
                            'Sign here with your finger',
                            style: AppTypography.sans(
                              fontSize: 13,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    if (_strokes.isNotEmpty)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: TextButton(
                          key: const ValueKey('sig_clear_button'),
                          onPressed: () {
                            setState(() => _strokes.clear());
                            widget.onDrawnPathChanged('');
                          },
                          style: TextButton.styleFrom(
                            backgroundColor: AppColors.cardBackground,
                            foregroundColor: AppColors.textPrimary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                          child: const Text('Clear'),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ] else ...[
          TextField(
            key: const ValueKey('sig_type_input'),
            controller: _typedController,
            onChanged: widget.onTypedChanged,
            textCapitalization: TextCapitalization.words,
            style: AppTypography.sans(
              fontSize: 15,
              color: AppColors.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: 'Enter your full name',
              filled: true,
              fillColor: AppColors.pageBackground,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: AppColors.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: AppColors.borderLight),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: widget.accentColor, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(
            height: 92,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: AppColors.pageBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderLight),
            ),
            alignment: Alignment.center,
            child: Text(
              _typedController.text.trim().isEmpty
                  ? 'Signature preview'
                  : _typedController.text.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.editorialSerif(
                fontSize: 28,
                color: _typedController.text.trim().isEmpty
                    ? AppColors.textMuted
                    : AppColors.textPrimary,
              ).copyWith(fontStyle: FontStyle.italic),
            ),
          ),
        ],
      ],
    );
  }
}

/// Renders a saved signature (drawn path or typed name) inside the document.
class SignatureDisplay extends StatelessWidget {
  const SignatureDisplay({super.key, required this.type, required this.data});

  final String? type;
  final String? data;

  @override
  Widget build(BuildContext context) {
    final raw = data?.trim() ?? '';
    if (raw.isEmpty) {
      return const SizedBox(height: 44);
    }
    if (type == 'draw') {
      final strokes = _parseNormalizedStrokes(raw);
      return SizedBox(
        height: 44,
        width: double.infinity,
        child: CustomPaint(
          painter: _SignatureCanvasPainter(
            strokes: strokes,
            strokeColor: AppColors.textPrimary,
            showDots: false,
          ),
        ),
      );
    }
    return SizedBox(
      height: 44,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          raw,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.editorialSerif(
            fontSize: 22,
            color: AppColors.textPrimary,
          ).copyWith(fontStyle: FontStyle.italic),
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? AppColors.cardBackground : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: AppTypography.sans(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? AppColors.textPrimary : AppColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SignatureCanvasPainter extends CustomPainter {
  _SignatureCanvasPainter({
    required this.strokes,
    required this.strokeColor,
    required this.showDots,
  });

  final List<List<Offset>> strokes;
  final Color strokeColor;
  final bool showDots;

  @override
  void paint(Canvas canvas, Size size) {
    if (showDots) {
      final dotPaint = Paint()..color = AppColors.borderStrong;
      for (double x = 16; x < size.width - 8; x += 20) {
        for (double y = 16; y < size.height - 8; y += 20) {
          canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
        }
      }
    }

    final linePaint = Paint()
      ..color = strokeColor
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length == 1) {
        final pt = Offset(
          stroke.first.dx * size.width,
          stroke.first.dy * size.height,
        );
        canvas.drawCircle(pt, 1.5, linePaint..style = PaintingStyle.fill);
        linePaint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()
        ..moveTo(stroke.first.dx * size.width, stroke.first.dy * size.height);
      for (int i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx * size.width, stroke[i].dy * size.height);
      }
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignatureCanvasPainter oldDelegate) => true;
}

List<List<Offset>> _parseNormalizedStrokes(String raw) {
  final strokes = <List<Offset>>[];
  final tokens = raw.trim().split(RegExp(r'\s+'));
  List<Offset>? current;
  for (int i = 0; i < tokens.length; i++) {
    final t = tokens[i];
    if (t == 'M' && i + 1 < tokens.length) {
      current = <Offset>[];
      strokes.add(current);
      final pt = _parsePair(tokens[++i]);
      if (pt != null) current.add(pt);
    } else if (t == 'L' && i + 1 < tokens.length && current != null) {
      final pt = _parsePair(tokens[++i]);
      if (pt != null) current.add(pt);
    }
  }
  return strokes;
}

Offset? _parsePair(String pair) {
  final parts = pair.split(',');
  if (parts.length != 2) return null;
  final x = double.tryParse(parts[0]);
  final y = double.tryParse(parts[1]);
  if (x == null || y == null) return null;
  return Offset(x, y);
}
