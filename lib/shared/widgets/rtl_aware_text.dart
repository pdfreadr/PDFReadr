import 'package:fluent_ui/fluent_ui.dart';

import '../../core/hebrew/hebrew_text.dart';

class RtlAwareText extends StatelessWidget {
  const RtlAwareText(
    this.data, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
  });

  final String data;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final direction = HebrewText.containsHebrew(data)
        ? TextDirection.rtl
        : Directionality.of(context);

    return Directionality(
      textDirection: direction,
      child: Text(
        data,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      ),
    );
  }
}
