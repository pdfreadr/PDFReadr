import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:system_fonts/system_fonts.dart';

import '../../../../app/theme/app_ui_tokens.dart';
import '../../../../core/providers/app_providers.dart';
import '../../application/models/reader_state.dart';
// import 'document_printing.dart';

class TextReaderPane extends ConsumerStatefulWidget {
  const TextReaderPane({super.key});

  @override
  ConsumerState<TextReaderPane> createState() => _TextReaderPaneState();
}

class _TextReaderPaneState extends ConsumerState<TextReaderPane> {
  static const double _defaultFontSize = 20;
  static const double _defaultTextColumnWidth = 880;
  static const double _scrollPadding = 24;
  static const XTypeGroup _textExportTypeGroup = XTypeGroup(
    label: 'Text document',
    extensions: <String>['txt'],
  );
  static const XTypeGroup _pdfExportTypeGroup = XTypeGroup(
    label: 'PDF document',
    extensions: <String>['pdf'],
  );

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  bool _restoringScroll = false;
  // bool _isPrinting = false;
  bool _isExporting = false;
  String? _statusMessage;
  List<String> _systemFonts = const <String>[];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _loadSystemFonts();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final state = ref.read(activeReaderStateProvider);
      _syncSearchController(state.inFileQuery);
      _restoreScrollOffset(state.scrollOffset);
      _scrollToCurrentMatch(state);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      activeReaderStateProvider.select(
        (state) => (
          state.document?.filePath,
          state.scrollOffset,
          state.currentMatchIndex,
          state.inFileQuery,
        ),
      ),
      (_, next) {
        _syncSearchController(next.$4);
        _restoreScrollOffset(next.$2);
        _scrollToCurrentMatch(ref.read(activeReaderStateProvider));
      },
    );

    final state = ref.watch(activeReaderStateProvider);
    final theme = FluentTheme.of(context);
    final bodyStyle = theme.typography.body?.copyWith(
      fontSize: state.fontSize,
      height: state.lineSpacing,
      fontFamily: state.textFontFamily,
    );

    final content = state.text.isEmpty
        ? const Text('This text file is empty.')
        : SelectableText.rich(
            _buildTextSpan(state, theme),
            style: bodyStyle,
            textAlign: TextAlign.start,
          );

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) => _handleKeyEvent(event),
      child: Column(
        children: [
          _TextReaderToolbar(
            fontSize: state.fontSize,
            textColumnWidth: state.textColumnWidth,
            selectedFontFamily: state.textFontFamily,
            searchController: _searchController,
            searchFocusNode: _searchFocusNode,
            searchResultCount: state.matchedLines.length,
            currentMatchNumber: state.matchedLines.isEmpty
                ? 0
                : state.currentMatchIndex + 1,
            canMoveBetweenMatches: state.matchedLines.isNotEmpty,
            systemFontsLoaded: _systemFonts.isNotEmpty,
            // isBusy: _isPrinting || _isExporting,
            isBusy: _isExporting,
            statusMessage: _statusMessage,
            onDecreaseFont: () => _adjustFontSize(-1),
            onIncreaseFont: () => _adjustFontSize(1),
            onResetView: _resetTextView,
            onWidthChanged: (value) => ref
                .read(readerControllerProvider.notifier)
                .updateTextView(textColumnWidth: value),
            onSearchChanged: _searchText,
            onSearchNext: () => _moveSearch(1),
            onSearchPrevious: () => _moveSearch(-1),
            onPickFont: _showFontPicker,
            onClearFont: _clearFontFamily,
            onCopy: _copyAllText,
            // onPrint: _printDocument,
            onExport: _exportDocument,
          ),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppUiColors.shellBorder(theme)),
                ),
              ),
              child: Scrollbar(
                controller: _scrollController,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 36,
                    vertical: 24,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: state.textColumnWidth,
                      ),
                      child: content,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  KeyEventResult _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final isPrimaryPressed =
        keyboard.isControlPressed || keyboard.isMetaPressed;
    final isShiftPressed = keyboard.isShiftPressed;

    if (isPrimaryPressed) {
      if (event.logicalKey == LogicalKeyboardKey.equal ||
          event.logicalKey == LogicalKeyboardKey.numpadAdd) {
        _adjustFontSize(1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.minus ||
          event.logicalKey == LogicalKeyboardKey.numpadSubtract) {
        _adjustFontSize(-1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.digit0) {
        _resetTextView();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyF) {
        _focusSearch();
        return KeyEventResult.handled;
      }
      // if (event.logicalKey == LogicalKeyboardKey.keyP) {
      //   unawaited(_printDocument());
      //   return KeyEventResult.handled;
      // }
      if (event.logicalKey == LogicalKeyboardKey.keyS && isShiftPressed) {
        unawaited(_exportDocument());
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyC && isShiftPressed) {
        unawaited(_copyAllText());
        return KeyEventResult.handled;
      }
    }

    if (event.logicalKey == LogicalKeyboardKey.f3) {
      _moveSearch(isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _adjustFontSize(double delta) {
    final current = ref.read(activeReaderStateProvider).fontSize;
    ref.read(readerControllerProvider.notifier).updateTextView(
      fontSize: (current + delta).clamp(12.0, 36.0),
    );
  }

  void _resetTextView() {
    ref.read(readerControllerProvider.notifier).updateTextView(
      fontSize: _defaultFontSize,
      textColumnWidth: _defaultTextColumnWidth,
    );
  }

  void _searchText(String value) {
    ref.read(readerControllerProvider.notifier).searchTextDocument(value);
    _updateStatus(
      value.trim().isEmpty
          ? null
          : ref.read(activeReaderStateProvider).matchedLines.isEmpty
          ? 'No matches found in this text document.'
          : null,
    );
  }

  void _moveSearch(int delta) {
    final controller = ref.read(readerControllerProvider.notifier);
    controller.advanceTextMatch(delta);
    _scrollToCurrentMatch(ref.read(activeReaderStateProvider));
  }

  Future<void> _copyAllText() async {
    await ref.read(readerControllerProvider.notifier).copyCurrentText();
    _updateStatus('Copied the full text to the clipboard.');
  }

  // Future<void> _printDocument() async {
  //   final state = ref.read(activeReaderStateProvider);
  //   final document = state.document;
  //   if (document == null || state.text.isEmpty || _isPrinting) {
  //     return;
  //   }

  //   final options = await showDialog<DocumentPrintOptions>(
  //     context: context,
  //     builder: (context) => DocumentPrintDialog(
  //       title: document.effectiveTitle,
  //       filePath: document.filePath,
  //       currentPage: 1,
  //       allowPageSelection: false,
  //       allowDirectPdf: false,
  //     ),
  //   );
  //   if (options == null) {
  //     return;
  //   }

  //   setState(() {
  //     _isPrinting = true;
  //     _statusMessage = 'Preparing the print job...';
  //   });
  //   try {
  //     final pdfBytes = await _buildPdfBytes(state);
  //     if (!mounted) {
  //       return;
  //     }
  //     await printPdfBytesWithOptions(
  //       context: context,
  //       pdfBytes: pdfBytes,
  //       title: document.effectiveTitle,
  //       options: options,
  //     );
  //     _updateStatus('Opened the shared print dialog for this text document.');
  //   } catch (error) {
  //     _updateStatus('Print failed: $error');
  //   } finally {
  //     if (mounted) {
  //       setState(() => _isPrinting = false);
  //     }
  //   }
  // }

  Future<void> _exportDocument() async {
    final state = ref.read(activeReaderStateProvider);
    final document = state.document;
    if (document == null || _isExporting) {
      return;
    }

    final location = await getSaveLocation(
      suggestedName: '${p.basenameWithoutExtension(document.fileName)}.txt',
      confirmButtonText: 'Export',
      acceptedTypeGroups: const <XTypeGroup>[
        _textExportTypeGroup,
        _pdfExportTypeGroup,
      ],
    );
    if (location == null) {
      return;
    }

    final exportAsPdf = location.activeFilter == _pdfExportTypeGroup ||
        p.extension(location.path).toLowerCase() == '.pdf';
    final outputPath = _ensureExportExtension(
      location.path,
      exportAsPdf ? '.pdf' : '.txt',
    );

    setState(() {
      _isExporting = true;
      _statusMessage = exportAsPdf
          ? 'Exporting a PDF copy...'
          : 'Exporting a text copy...';
    });
    try {
      if (exportAsPdf) {
        final pdfBytes = await _buildPdfBytes(state);
        await File(outputPath).writeAsBytes(pdfBytes, flush: true);
      } else {
        await File(outputPath).writeAsString(state.text, flush: true);
      }
      _updateStatus('Exported to $outputPath');
    } catch (error) {
      _updateStatus('Export failed: $error');
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _showFontPicker() async {
    if (_systemFonts.isEmpty || !mounted) {
      _updateStatus('No installed system fonts were found.');
      return;
    }

    final selected = await showDialog<String>(
      context: context,
      builder: (context) => _TextFontPickerDialog(
        fonts: _systemFonts,
        selectedFontFamily: ref.read(activeReaderStateProvider).textFontFamily,
      ),
    );
    if (selected == null || selected.isEmpty) {
      return;
    }

    try {
      final loadedFont = await SystemFonts().loadFont(selected);
      if (loadedFont == null) {
        _updateStatus('Could not load $selected from the computer fonts list.');
        return;
      }
      ref
          .read(readerControllerProvider.notifier)
          .updateTextView(textFontFamily: loadedFont);
      _updateStatus('Using $loadedFont for TXT reading.');
    } catch (error) {
      _updateStatus('Failed to load $selected: $error');
    }
  }

  void _clearFontFamily() {
    ref.read(readerControllerProvider.notifier).updateTextView(
      clearTextFontFamily: true,
    );
    _updateStatus('Reverted to the app default text font.');
  }

  Future<void> _loadSystemFonts() async {
    final fonts = SystemFonts()
        .getFontList()
        .toSet()
        .toList(growable: false)
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (!mounted) {
      return;
    }
    setState(() => _systemFonts = fonts);
  }

  pw.Font? _resolvePdfFont(String? fontFamily) {
    if (fontFamily == null || fontFamily.isEmpty) {
      return null;
    }
    final fontPath = SystemFonts().getFontMap()[fontFamily];
    if (fontPath == null) {
      return null;
    }
    final file = File(fontPath);
    if (!file.existsSync()) {
      return null;
    }
    final bytes = file.readAsBytesSync();
    return pw.Font.ttf(ByteData.view(bytes.buffer));
  }

  Future<Uint8List> _buildPdfBytes(ReaderState state) async {
    final document = pw.Document();
    final pdfFont = _resolvePdfFont(state.textFontFamily);
    final textStyle = pw.TextStyle(
      font: pdfFont,
      fontSize: state.fontSize,
      lineSpacing: ((state.lineSpacing - 1).clamp(0.0, 2.0)) * state.fontSize,
    );
    final title = state.document?.effectiveTitle ?? 'Text document';
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.symmetric(horizontal: 42, vertical: 48),
        build: (context) => <pw.Widget>[
          pw.Text(
            title,
            style: pw.TextStyle(
              font: pdfFont,
              fontSize: state.fontSize + 4,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 18),
          pw.Text(state.text, style: textStyle),
        ],
      ),
    );
    return document.save();
  }

  TextSpan _buildTextSpan(ReaderState state, FluentThemeData theme) {
    final query = state.inFileQuery.trim();
    if (query.isEmpty) {
      return TextSpan(text: state.text);
    }

    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    final lines = state.text.split('\n');
    final currentLineIndex = state.currentMatchIndex >= 0 &&
            state.currentMatchIndex < state.matchedLines.length
        ? state.matchedLines[state.currentMatchIndex]
        : -1;
    final highlightColor = theme.accentColor.withAlpha(54);
    final activeHighlightColor = theme.accentColor.withAlpha(124);

    final children = <InlineSpan>[];
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      final isCurrentLine = lineIndex == currentLineIndex;
      var cursor = 0;

      for (final match in pattern.allMatches(line)) {
        if (match.start > cursor) {
          children.add(TextSpan(text: line.substring(cursor, match.start)));
        }
        children.add(
          TextSpan(
            text: match.group(0),
            style: TextStyle(
              backgroundColor: isCurrentLine
                  ? activeHighlightColor
                  : highlightColor,
            ),
          ),
        );
        cursor = match.end;
      }

      if (cursor < line.length) {
        children.add(TextSpan(text: line.substring(cursor)));
      }

      if (lineIndex < lines.length - 1) {
        children.add(const TextSpan(text: '\n'));
      }
    }

    return TextSpan(children: children);
  }

  void _restoreScrollOffset(double targetOffset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final clamped = targetOffset.clamp(
        0,
        _scrollController.position.maxScrollExtent,
      );
      if ((_scrollController.offset - clamped).abs() < 1) {
        return;
      }
      _restoringScroll = true;
      _scrollController.jumpTo(clamped.toDouble());
      _restoringScroll = false;
    });
  }

  void _scrollToCurrentMatch(ReaderState state) {
    if (state.currentMatchIndex < 0 ||
        state.currentMatchIndex >= state.matchedLines.length) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final lineIndex = state.matchedLines[state.currentMatchIndex];
      final estimatedLineHeight = state.fontSize * state.lineSpacing;
      final target = (lineIndex * estimatedLineHeight) - _scrollPadding;
      final clamped = target.clamp(0, _scrollController.position.maxScrollExtent)
          .toDouble();
      if ((_scrollController.offset - clamped).abs() < 2) {
        return;
      }
      _restoringScroll = true;
      _scrollController.jumpTo(clamped);
      _restoringScroll = false;
    });
  }

  void _syncSearchController(String query) {
    if (_searchController.text == query) {
      return;
    }
    _searchController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  void _focusSearch() {
    _searchFocusNode.requestFocus();
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchController.text.length,
    );
  }

  void _updateStatus(String? message) {
    if (!mounted) {
      return;
    }
    setState(() => _statusMessage = message);
  }

  String _ensureExportExtension(String path, String extension) {
    return p.extension(path).isEmpty ? '$path$extension' : path;
  }

  void _handleScroll() {
    if (_restoringScroll || !_scrollController.hasClients) {
      return;
    }
    ref
        .read(readerControllerProvider.notifier)
        .updateTextView(scrollOffset: _scrollController.offset);
  }
}

class _TextReaderToolbar extends StatelessWidget {
  const _TextReaderToolbar({
    required this.fontSize,
    required this.textColumnWidth,
    required this.selectedFontFamily,
    required this.searchController,
    required this.searchFocusNode,
    required this.searchResultCount,
    required this.currentMatchNumber,
    required this.canMoveBetweenMatches,
    required this.systemFontsLoaded,
    required this.isBusy,
    required this.statusMessage,
    required this.onDecreaseFont,
    required this.onIncreaseFont,
    required this.onResetView,
    required this.onWidthChanged,
    required this.onSearchChanged,
    required this.onSearchNext,
    required this.onSearchPrevious,
    required this.onPickFont,
    required this.onClearFont,
    required this.onCopy,
    // required this.onPrint,
    required this.onExport,
  });

  final double fontSize;
  final double textColumnWidth;
  final String? selectedFontFamily;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final int searchResultCount;
  final int currentMatchNumber;
  final bool canMoveBetweenMatches;
  final bool systemFontsLoaded;
  final bool isBusy;
  final String? statusMessage;
  final VoidCallback onDecreaseFont;
  final VoidCallback onIncreaseFont;
  final VoidCallback onResetView;
  final ValueChanged<double> onWidthChanged;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onSearchNext;
  final VoidCallback onSearchPrevious;
  final VoidCallback onPickFont;
  final VoidCallback onClearFont;
  final VoidCallback onCopy;
  // final VoidCallback onPrint;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final captionStyle = theme.typography.caption?.copyWith(
      color: theme.resources.textFillColorSecondary,
    );
    final statusText = searchResultCount == 0
        ? 'No matches'
        : 'Match $currentMatchNumber of $searchResultCount';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      color: AppUiColors.toolbarFill(theme).withAlpha(188),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Text('Text view', style: theme.typography.bodyStrong),
            const SizedBox(width: 14),
            Button(onPressed: onDecreaseFont, child: const Text('A-')),
            const SizedBox(width: 6),
            Text('${fontSize.toStringAsFixed(0)} pt', style: captionStyle),
            const SizedBox(width: 6),
            Button(onPressed: onIncreaseFont, child: const Text('A+')),
            const SizedBox(width: 12),
            SizedBox(
              width: 260,
              child: TextBox(
                controller: searchController,
                focusNode: searchFocusNode,
                placeholder: 'Find in text',
                onChanged: onSearchChanged,
                onSubmitted: onSearchChanged,
              ),
            ),
            const SizedBox(width: 6),
            Button(
              onPressed: canMoveBetweenMatches ? onSearchPrevious : null,
              child: const Icon(FluentIcons.chevron_up_small),
            ),
            const SizedBox(width: 4),
            Button(
              onPressed: canMoveBetweenMatches ? onSearchNext : null,
              child: const Icon(FluentIcons.chevron_down_small),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppUiColors.shellSurfaceAlt(theme),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppUiColors.shellBorder(theme)),
              ),
              child: Text(statusText, style: captionStyle),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: systemFontsLoaded ? onPickFont : null,
              child: Text(
                selectedFontFamily == null
                    ? 'Computer font'
                    : selectedFontFamily!,
              ),
            ),
            const SizedBox(width: 6),
            Button(
              onPressed: selectedFontFamily == null ? null : onClearFont,
              child: const Text('Default'),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 150,
              child: Slider(
                value: textColumnWidth.clamp(520, 1400).toDouble(),
                min: 520,
                max: 1400,
                onChanged: onWidthChanged,
              ),
            ),
            const SizedBox(width: 6),
            Text('${textColumnWidth.toStringAsFixed(0)} px', style: captionStyle),
            const SizedBox(width: 12),
            Button(onPressed: onResetView, child: const Text('Reset')),
            const SizedBox(width: 12),
            Button(
              onPressed: isBusy ? null : onCopy,
              child: const Text('Copy all'),
            ),
            // const SizedBox(width: 6),
            // FilledButton(
            //   onPressed: isBusy ? null : onPrint,
            //   child: const Text('Print'),
            // ),
            const SizedBox(width: 6),
            Button(
              onPressed: isBusy ? null : onExport,
              child: const Text('Export'),
            ),
            if (isBusy) ...[
              const SizedBox(width: 12),
              const SizedBox(width: 18, child: ProgressRing(strokeWidth: 2.2)),
            ],
            if (statusMessage != null) ...[
              const SizedBox(width: 12),
              Text(statusMessage!, style: captionStyle),
            ],
          ],
        ),
      ),
    );
  }
}

class _TextFontPickerDialog extends StatefulWidget {
  const _TextFontPickerDialog({
    required this.fonts,
    required this.selectedFontFamily,
  });

  final List<String> fonts;
  final String? selectedFontFamily;

  @override
  State<_TextFontPickerDialog> createState() => _TextFontPickerDialogState();
}

class _TextFontPickerDialogState extends State<_TextFontPickerDialog> {
  final TextEditingController _filterController = TextEditingController();

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filteredFonts = _filteredFonts;
    return ContentDialog(
      title: const Text('Choose a computer font'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextBox(
              controller: _filterController,
              autofocus: true,
              placeholder: 'Type to filter installed fonts',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: filteredFonts.isEmpty
                  ? const Center(child: Text('No installed fonts match this filter.'))
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filteredFonts.length,
                      itemBuilder: (context, index) {
                        final font = filteredFonts[index];
                        return ListTile.selectable(
                          selected: font == widget.selectedFontFamily,
                          title: Text(font),
                          subtitle: Text(font == widget.selectedFontFamily ? 'Current selection' : 'Installed on this computer'),
                          onPressed: () => Navigator.of(context).pop(font),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  List<String> get _filteredFonts {
    final query = _filterController.text.trim().toLowerCase();
    if (query.isEmpty) {
      return widget.fonts;
    }
    return widget.fonts
        .where((font) => font.toLowerCase().contains(query))
        .toList(growable: false);
  }
}
