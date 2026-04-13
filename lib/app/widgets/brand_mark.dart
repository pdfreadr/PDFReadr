import 'package:fluent_ui/fluent_ui.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.compact = false, this.showWordmark = true});

  final bool compact;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final accent = theme.accentColor;
    final size = compact ? 40.0 : 56.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [accent.lightest, accent.normal, accent.dark],
            ),
            borderRadius: BorderRadius.circular(compact ? 12 : 18),
            boxShadow: [
              BoxShadow(
                color: accent.withAlpha(35),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned(
                top: compact ? 8 : 10,
                child: Container(
                  width: compact ? 18 : 24,
                  height: compact ? 18 : 24,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(220),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Positioned(
                bottom: compact ? 8 : 10,
                child: Container(
                  width: compact ? 22 : 30,
                  height: compact ? 10 : 12,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(235),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showWordmark) ...[
          const SizedBox(width: 12),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PDFReadr',
                style:
                    (compact
                            ? theme.typography.bodyLarge
                            : theme.typography.title)
                        ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                'Fast local document reader',
                style: theme.typography.caption,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
