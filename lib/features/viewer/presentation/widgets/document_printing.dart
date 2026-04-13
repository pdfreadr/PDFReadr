import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart' hide Printer;
import 'package:printing_ffi/printing_ffi.dart';

import '../../../../app/theme/app_ui_tokens.dart';

enum DocumentPrintPageMode { all, current, custom }

enum DocumentPrintSubset { all, odd, even }

enum DocumentPrintOrder { normal, reverse }

enum DocumentPrintScale { original, fit, fill }

enum DocumentPrintOrientation { auto, portrait, landscape }

enum DocumentPrintCopyMode { collated, uncollated }

enum DocumentPrintDuplex {
  singleSided,
  longEdge,
  shortEdge,
}

enum DocumentPrintSubmitMode {
  appControlled,
  systemDialog,
}

class DocumentPrintOptions {
  const DocumentPrintOptions({
    required this.pageMode,
    required this.customRange,
    required this.subset,
    required this.order,
    required this.copies,
    required this.dpi,
    required this.scale,
    required this.orientation,
    required this.copyMode,
    required this.duplex,
    required this.forceRasterize,
    required this.usePrinterSettings,
    required this.currentPage,
    this.printerName,
  });

  final DocumentPrintPageMode pageMode;
  final String customRange;
  final DocumentPrintSubset subset;
  final DocumentPrintOrder order;
  final int copies;
  final int dpi;
  final DocumentPrintScale scale;
  final DocumentPrintOrientation orientation;
  final DocumentPrintCopyMode copyMode;
  final DocumentPrintDuplex duplex;
  final bool forceRasterize;
  final bool usePrinterSettings;
  final int currentPage;
  final String? printerName;

  bool get canUseDirectPdf =>
      !forceRasterize &&
      pageMode == DocumentPrintPageMode.all &&
      subset == DocumentPrintSubset.all &&
      order == DocumentPrintOrder.normal &&
      copies == 1 &&
      scale == DocumentPrintScale.original &&
      orientation == DocumentPrintOrientation.auto;
}

class DocumentPrintRequest {
  const DocumentPrintRequest({
    required this.mode,
    required this.options,
  });

  final DocumentPrintSubmitMode mode;
  final DocumentPrintOptions options;
}

class DocumentPrintDialog extends StatefulWidget {
  const DocumentPrintDialog({
    required this.title,
    required this.filePath,
    required this.currentPage,
    this.pageCount,
    this.allowPageSelection = true,
    this.allowDirectPdf = true,
    super.key,
  });

  final String title;
  final String filePath;
  final int currentPage;
  final int? pageCount;
  final bool allowPageSelection;
  final bool allowDirectPdf;

  @override
  State<DocumentPrintDialog> createState() => _DocumentPrintDialogState();
}

class _DocumentPrintDialogState extends State<DocumentPrintDialog> {
  final TextEditingController _rangeController = TextEditingController();
  final PrintingFfi _printingFfi = PrintingFfi.instance;

  DocumentPrintPageMode _pageMode = DocumentPrintPageMode.all;
  DocumentPrintSubset _subset = DocumentPrintSubset.all;
  DocumentPrintOrder _order = DocumentPrintOrder.normal;
  DocumentPrintScale _scale = DocumentPrintScale.original;
  DocumentPrintOrientation _orientation = DocumentPrintOrientation.auto;
  DocumentPrintCopyMode _copyMode = DocumentPrintCopyMode.collated;
  DocumentPrintDuplex _duplex = DocumentPrintDuplex.singleSided;

  int _copies = 1;
  final int _dpi = 200;
  bool _forceRasterize = false;
  bool _usePrinterSettings = true;
  bool busy = false;
  String? _error;

  List<Printer> _printers = const [];
  String? _selectedPrinter;
  bool _loadingPrinters = false;

  @override
  void initState() {
    super.initState();
    final pageCount = widget.pageCount;
    _rangeController.text = pageCount != null && pageCount > 0
        ? '${widget.currentPage.clamp(1, pageCount)}'
        : '';
    _loadPrinters();
  }

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  Future<void> _loadPrinters() async {
    if (!Platform.isWindows) {
      return;
    }

    setState(() => _loadingPrinters = true);
    try {
      final printers = _printingFfi.listPrinters();
      final defaultPrinter = _printingFfi.getDefaultPrinter();

      if (!mounted) return;
      setState(() {
        _printers = printers;
        _selectedPrinter = defaultPrinter?.name ??
            (printers.isNotEmpty ? printers.first.name : null);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Could not load printers: $error');
    } finally {
      if (mounted) {
        setState(() => _loadingPrinters = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final selectedPages = _trySelectedPages();
    final selectedCount = widget.allowPageSelection ? selectedPages.length : null;
    final estimatedSheets =
        selectedCount == null ? _copies : selectedCount * _copies;

    final screenWidth = MediaQuery.sizeOf(context).width;
final dialogWidth = screenWidth.clamp(520.0, 1520.0);
    return ContentDialog(
      title: const Text('Print'),
        constraints: const BoxConstraints(
    minWidth: 1100,
    maxWidth: 1500,
  ),
      content: SizedBox(
        width: dialogWidth,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 980;
            final mainSections = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildDialogHeader(theme),
                const SizedBox(height: 14),
                if (Platform.isWindows) ...[
                  _buildPrinterSection(theme),
                  const SizedBox(height: 14),
                ],
                if (widget.allowPageSelection) ...[
                  _buildPageSection(theme, selectedPages),
                  const SizedBox(height: 14),
                ],
                _buildCopiesSection(theme),
                const SizedBox(height: 14),
                _buildSizingSection(theme),
                const SizedBox(height: 14),
                _buildOutputSection(theme),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  InfoBar(
                    title: const Text('Print setup needs attention'),
                    content: Text(_error!),
                    severity: InfoBarSeverity.warning,
                    isLong: true,
                  ),
                ],
              ],
            );

            final summary = _buildSummaryPanel(
              theme,
              selectedPages,
              selectedCount,
              estimatedSheets,
            );

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.78,
              ),
              child: SingleChildScrollView(
                child: isWide
                    ?Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(flex: 8, child: mainSections),
    const SizedBox(width: 22),
    SizedBox(width: 400, child: summary),
  ],
)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          summary,
                          const SizedBox(height: 14),
                          mainSections,
                        ],
                      ),
              ),
            );
          },
        ),
      ),
      actions: [
        Button(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        Button(
          onPressed: busy ? null : _submitSystemDialog,
          child: const Text('Use System Dialog'),
        ),
        FilledButton(
          onPressed: busy ? null : _submitAppControlled,
          child: const Text('Print'),
        ),
      ],
    );
  }

  Widget _buildDialogHeader(FluentThemeData theme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppUiColors.shellSurfaceAlt(theme),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, style: theme.typography.bodyStrong),
          const SizedBox(height: 4),
          Text(
            widget.filePath,
            style: theme.typography.caption,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Text(
            Platform.isWindows
                ? 'Print uses the settings in this dialog. Use System Dialog ignores these settings for that job and lets Windows handle the print flow instead.'
                : 'Print uses the settings in this dialog.',
            style: theme.typography.caption,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard(
    FluentThemeData theme, {
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.typography.bodyStrong),
          const SizedBox(height: 4),
          Text(subtitle, style: theme.typography.caption),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _buildPrinterSection(FluentThemeData theme) {
    return _buildSectionCard(
      theme,
      title: 'Printer',
      subtitle:
          'Choose the printer for direct app-managed printing. System Dialog may use Windows printer selection instead.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_loadingPrinters)
            const ProgressBar()
          else if (_printers.isEmpty)
            Text(
              'No printers were found.',
              style: theme.typography.caption,
            )
          else
            InfoLabel(
              label: 'Printer',
              child: ComboBox<String>(
                value: _selectedPrinter,
                isExpanded: true,
                items: _printers
                    .map(
                      (printer) => ComboBoxItem<String>(
                        value: printer.name,
                        child: Text(
                          printer.isDefault
                              ? '${printer.name} (Default)'
                              : printer.name,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _selectedPrinter = value);
                  }
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPageSection(FluentThemeData theme, List<int> selectedPages) {
    final pageCount = widget.pageCount ?? 0;
    return _buildSectionCard(
      theme,
      title: 'Pages to print',
      subtitle:
          'Choose all pages, the current page, or a custom range. You can also filter odd or even pages and reverse the order.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 560;
              final tileWidth = isNarrow
                  ? constraints.maxWidth
                  : ((constraints.maxWidth - 20) / 3).clamp(150.0, 230.0);

              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _buildPageModeTile(
                    theme,
                    width: tileWidth,
                    value: DocumentPrintPageMode.all,
                    title: 'All pages',
                    subtitle:
                        pageCount > 0 ? '$pageCount pages' : 'Entire document',
                  ),
                  _buildPageModeTile(
                    theme,
                    width: tileWidth,
                    value: DocumentPrintPageMode.current,
                    title: 'Current page',
                    subtitle:
                        'Page ${widget.currentPage.clamp(1, pageCount == 0 ? 1 : pageCount)}',
                  ),
                  _buildPageModeTile(
                    theme,
                    width: tileWidth,
                    value: DocumentPrintPageMode.custom,
                    title: 'Custom range',
                    subtitle: 'Example: 1-3, 8, 10-12',
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          TextBox(
            controller: _rangeController,
            enabled: _pageMode == DocumentPrintPageMode.custom,
            placeholder: 'Enter pages or ranges',
            onChanged: (_) {
              if (_pageMode != DocumentPrintPageMode.custom) {
                setState(() => _pageMode = DocumentPrintPageMode.custom);
              } else {
                setState(() {});
              }
            },
          ),
          const SizedBox(height: 8),
          Text(
            _pageSelectionHint(selectedPages),
            style: theme.typography.caption,
            softWrap: true,
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 460;
              final fieldWidth = isNarrow
                  ? constraints.maxWidth
                  : ((constraints.maxWidth - 12) / 2).clamp(170.0, 240.0);

              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildLabeledCombo<DocumentPrintSubset>(
                    label: 'Subset',
                    width: fieldWidth,
                    value: _subset,
                    items: const [
                      ComboBoxItem(
                        value: DocumentPrintSubset.all,
                        child: Text('All selected pages'),
                      ),
                      ComboBoxItem(
                        value: DocumentPrintSubset.odd,
                        child: Text('Odd pages only'),
                      ),
                      ComboBoxItem(
                        value: DocumentPrintSubset.even,
                        child: Text('Even pages only'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _subset = value);
                      }
                    },
                  ),
                  _buildLabeledCombo<DocumentPrintOrder>(
                    label: 'Order',
                    width: fieldWidth,
                    value: _order,
                    items: const [
                      ComboBoxItem(
                        value: DocumentPrintOrder.normal,
                        child: Text('Front to back'),
                      ),
                      ComboBoxItem(
                        value: DocumentPrintOrder.reverse,
                        child: Text('Reverse order'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _order = value);
                      }
                    },
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCopiesSection(FluentThemeData theme) {
    return _buildSectionCard(
      theme,
      title: 'Copies and handling',
      subtitle:
          'Set copies, collation, and duplex for direct app-managed printing.',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 700;
          final fieldWidth = isNarrow
              ? constraints.maxWidth
              : ((constraints.maxWidth - 24) / 3).clamp(160.0, 240.0);

          return Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SizedBox(
                width: fieldWidth,
                child: InfoLabel(
                  label: 'Copies',
                  child: NumberBox<int>(
                    value: _copies,
                    min: 1,
                    max: 99,
                    mode: SpinButtonPlacementMode.inline,
                    onChanged: (value) =>
                        setState(() => _copies = (value ?? 1).clamp(1, 99)),
                  ),
                ),
              ),
              _buildLabeledCombo<DocumentPrintCopyMode>(
                label: 'Copies layout',
                width: fieldWidth,
                value: _copyMode,
                items: const [
                  ComboBoxItem(
                    value: DocumentPrintCopyMode.collated,
                    child: Text('Collated'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintCopyMode.uncollated,
                    child: Text('Uncollated'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _copyMode = value);
                  }
                },
              ),
              _buildLabeledCombo<DocumentPrintDuplex>(
                label: 'Double-sided',
                width: fieldWidth,
                value: _duplex,
                items: const [
                  ComboBoxItem(
                    value: DocumentPrintDuplex.singleSided,
                    child: Text('Off'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintDuplex.longEdge,
                    child: Text('Long edge'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintDuplex.shortEdge,
                    child: Text('Short edge'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _duplex = value);
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSizingSection(FluentThemeData theme) {
    return _buildSectionCard(
      theme,
      title: 'Sizing and orientation',
      subtitle:
          'Control scaling and orientation for direct app-managed printing.',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 460;
          final fieldWidth = isNarrow
              ? constraints.maxWidth
              : ((constraints.maxWidth - 12) / 2).clamp(170.0, 240.0);

          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _buildLabeledCombo<DocumentPrintScale>(
                label: 'Scale',
                width: fieldWidth,
                value: _scale,
                items: const [
                  ComboBoxItem(
                    value: DocumentPrintScale.original,
                    child: Text('Original size'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintScale.fit,
                    child: Text('Fit to page'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintScale.fill,
                    child: Text('Fill page'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _scale = value);
                  }
                },
              ),
              _buildLabeledCombo<DocumentPrintOrientation>(
                label: 'Orientation',
                width: fieldWidth,
                value: _orientation,
                items: const [
                  ComboBoxItem(
                    value: DocumentPrintOrientation.auto,
                    child: Text('Auto'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintOrientation.portrait,
                    child: Text('Portrait'),
                  ),
                  ComboBoxItem(
                    value: DocumentPrintOrientation.landscape,
                    child: Text('Landscape'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _orientation = value);
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildOutputSection(FluentThemeData theme) {
    return _buildSectionCard(
      theme,
      title: 'Output path',
      subtitle:
          'Choose whether direct app-managed printing should send the original PDF or prepare a print job first.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final contentWidth =
                  constraints.maxWidth > 72 ? constraints.maxWidth - 72 : constraints.maxWidth;
              return ToggleSwitch(
                checked: _forceRasterize,
                content: SizedBox(
                  width: contentWidth,
                  child: const Text('Prepare print job first', softWrap: true),
                ),
                onChanged: widget.allowDirectPdf
                    ? (value) => setState(() => _forceRasterize = value)
                    : null,
              );
            },
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final contentWidth =
                  constraints.maxWidth > 72 ? constraints.maxWidth - 72 : constraints.maxWidth;
              return ToggleSwitch(
                checked: _usePrinterSettings,
                content: SizedBox(
                  width: contentWidth,
                  child: const Text(
                    'Prefer printer driver settings when supported',
                    softWrap: true,
                  ),
                ),
                onChanged: (value) =>
                    setState(() => _usePrinterSettings = value),
              );
            },
          ),
          const SizedBox(height: 10),
          InfoBar(
            title: const Text('Important'),
            content: const Text(
              'Print uses the app settings shown here. Use System Dialog ignores these settings for that job and lets Windows handle the print flow instead.',
            ),
            severity: InfoBarSeverity.info,
            isLong: true,
          ),
        ],
      ),
    );
  }

  Widget _buildPageModeTile(
    FluentThemeData theme, {
    required double width,
    required DocumentPrintPageMode value,
    required String title,
    required String subtitle,
  }) {
    final selected = _pageMode == value;
    final accent = theme.accentColor.defaultBrushFor(theme.brightness);

    return GestureDetector(
      onTap: () => setState(() => _pageMode = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: width,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? accent.withAlpha(theme.brightness == Brightness.light ? 22 : 38)
              : AppUiColors.shellSurfaceAlt(theme),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent : AppUiColors.shellBorder(theme),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  selected
                      ? FluentIcons.radio_btn_on
                      : FluentIcons.radio_btn_off,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title, style: theme.typography.bodyStrong),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(subtitle, style: theme.typography.caption),
          ],
        ),
      ),
    );
  }

  Widget _buildLabeledCombo<T>({
    required String label,
    required double width,
    required T value,
    required List<ComboBoxItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return SizedBox(
      width: width,
      child: InfoLabel(
        label: label,
        child: ComboBox<T>(
          value: value,
          isExpanded: true,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildSummaryPanel(
    FluentThemeData theme,
    List<int> selectedPages,
    int? selectedCount,
    int estimatedSheets,
  ) {
    final pageSummary = widget.allowPageSelection
        ? (selectedPages.isEmpty
            ? 'No printable pages selected.'
            : _summarizePages(selectedPages))
        : 'Generated from the current text view.';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppUiColors.shellSurface(theme),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Summary', style: theme.typography.subtitle),
          const SizedBox(height: 12),
          if (selectedCount != null)
            _buildSummaryMetric(theme, 'Pages selected', '$selectedCount'),
          _buildSummaryMetric(theme, 'Copies', '$_copies'),
          _buildSummaryMetric(theme, 'Sheets prepared', '$estimatedSheets'),
          _buildSummaryMetric(
            theme,
            'Copy order',
            _copyMode == DocumentPrintCopyMode.collated
                ? 'Collated'
                : 'Uncollated',
          ),
          _buildSummaryMetric(
            theme,
            'Double-sided',
            switch (_duplex) {
              DocumentPrintDuplex.singleSided => 'Off',
              DocumentPrintDuplex.longEdge => 'Long edge',
              DocumentPrintDuplex.shortEdge => 'Short edge',
            },
          ),
          _buildSummaryMetric(
            theme,
            'Output path',
            _buildOptions().canUseDirectPdf ? 'Original PDF' : 'Prepared print job',
          ),
          if (Platform.isWindows)
            _buildSummaryMetric(
              theme,
              'Printer',
              _selectedPrinter ?? 'Default printer',
            ),
          const SizedBox(height: 12),
          _buildPreviewCard(theme, pageSummary),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppUiColors.shellSurfaceAlt(theme),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppUiColors.shellBorder(theme)),
            ),
            child: Text(
              'Use System Dialog ignores the app settings above for that job.',
              style: theme.typography.caption,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewCard(FluentThemeData theme, String pageSummary) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppUiColors.shellSurfaceAlt(theme),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Preview', style: theme.typography.bodyStrong),
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 132,
              height: 176,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppUiColors.shellBorder(theme)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(18),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.caption?.copyWith(
                      color: const Color(0xFF111111),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(height: 8, color: const Color(0xFFD9D9D9)),
                  const SizedBox(height: 6),
                  Container(
                    height: 8,
                    width: 72,
                    color: const Color(0xFFE4E4E4),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Pages',
                    style: theme.typography.caption?.copyWith(
                      color: const Color(0xFF555555),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    pageSummary,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.caption?.copyWith(
                      color: const Color(0xFF222222),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(pageSummary, style: theme.typography.caption),
        ],
      ),
    );
  }

  Widget _buildSummaryMetric(
    FluentThemeData theme,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stack = constraints.maxWidth < 180;
          if (stack) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.typography.caption),
                const SizedBox(height: 2),
                Text(value, style: theme.typography.bodyStrong),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(label, style: theme.typography.caption)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  value,
                  style: theme.typography.bodyStrong,
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<int> _trySelectedPages() {
    try {
      return resolvePrintPages(
        pageMode: _pageMode,
        customRange: _rangeController.text,
        subset: _subset,
        order: _order,
        currentPage: widget.currentPage,
        pageCount: widget.pageCount,
      );
    } catch (_) {
      return const <int>[];
    }
  }

  String _pageSelectionHint(List<int> selectedPages) {
    if (_pageMode != DocumentPrintPageMode.custom) {
      return 'Switch to Custom range to type pages like 1-3, 8, 10-12.';
    }
    if (selectedPages.isEmpty) {
      return 'Enter a valid range to preview the selected pages.';
    }
    return '${selectedPages.length} pages selected: ${_summarizePages(selectedPages)}';
  }

  String _summarizePages(List<int> pages) {
    if (pages.isEmpty) {
      return 'None';
    }
    if (pages.length <= 8) {
      return pages.join(', ');
    }
    final head = pages.take(4).join(', ');
    final tail = pages.skip(pages.length - 2).join(', ');
    return '$head ... $tail';
  }

  DocumentPrintOptions _buildOptions() {
    return DocumentPrintOptions(
      pageMode: widget.allowPageSelection
          ? _pageMode
          : DocumentPrintPageMode.all,
      customRange: _rangeController.text,
      subset: widget.allowPageSelection ? _subset : DocumentPrintSubset.all,
      order: widget.allowPageSelection ? _order : DocumentPrintOrder.normal,
      copies: _copies,
      dpi: _dpi,
      scale: _scale,
      orientation: _orientation,
      copyMode: _copyMode,
      duplex: _duplex,
      forceRasterize: widget.allowDirectPdf ? _forceRasterize : true,
      usePrinterSettings: _usePrinterSettings,
      currentPage: widget.currentPage,
      printerName: _selectedPrinter,
    );
  }

  void _submitAppControlled() {
    try {
      if (widget.allowPageSelection) {
        final pages = _trySelectedPages();
        if (pages.isEmpty) {
          setState(() => _error = 'Choose at least one page to print.');
          return;
        }
      }

      setState(() => _error = null);
      Navigator.pop(
        context,
        DocumentPrintRequest(
          mode: DocumentPrintSubmitMode.appControlled,
          options: _buildOptions(),
        ),
      );
    } catch (error) {
      setState(() => _error = error.toString());
    }
  }

  void _submitSystemDialog() {
    setState(() => _error = null);
    Navigator.pop(
      context,
      DocumentPrintRequest(
        mode: DocumentPrintSubmitMode.systemDialog,
        options: _buildOptions(),
      ),
    );
  }
}

Future<void> printPdfFileAppControlled({
  required BuildContext context,
  required String filePath,
  required String title,
  required int pageCount,
  required DocumentPrintOptions options,
}) async {
  final file = File(filePath);
  if (!await file.exists()) {
    if (context.mounted) {
      await showPrintError(context, 'The PDF file no longer exists.');
    }
    return;
  }

  if (Platform.isWindows && (options.printerName?.isNotEmpty ?? false)) {
    await _printPdfFileWindowsNative(
      context: context,
      filePath: filePath,
      title: title,
      pageCount: pageCount,
      options: options,
    );
    return;
  }

  final originalBytes = await file.readAsBytes();
  if (!context.mounted) return;

  await printPdfBytesWithOptions(
    context: context,
    pdfBytes: originalBytes,
    title: title,
    pageCount: pageCount,
    options: options,
  );
}

Future<void> printPdfFileSystemDialog({
  required BuildContext context,
  required String filePath,
  required String title,
}) async {
  final file = File(filePath);
  if (!await file.exists()) {
    if (context.mounted) {
      await showPrintError(context, 'The PDF file no longer exists.');
    }
    return;
  }

  final bytes = await file.readAsBytes();
  if (!context.mounted) return;

  try {
    await Printing.layoutPdf(
      name: title.trim().isEmpty ? 'Document' : title.trim(),
      usePrinterSettings: true,
      dynamicLayout: true,
      onLayout: (_) async => bytes,
    );
  } catch (error) {
    if (context.mounted) {
      await showPrintError(context, 'Printing failed: $error');
    }
  }
}

Future<void> _printPdfFileWindowsNative({
  required BuildContext context,
  required String filePath,
  required String title,
  required int pageCount,
  required DocumentPrintOptions options,
}) async {
  final printerName = options.printerName;
  if (printerName == null || printerName.isEmpty) {
    await showPrintError(context, 'Choose a printer before printing.');
    return;
  }

  final selectedPages = pageCount <= 0
      ? null
      : resolvePrintPages(
          pageMode: options.pageMode,
          customRange: options.customRange,
          subset: options.subset,
          order: options.order,
          currentPage: options.currentPage,
          pageCount: pageCount,
        );

  final pageRange = _pageRangeFromSelection(selectedPages);

  final nativeOptions = <PrintOption>[
    switch (options.orientation) {
      DocumentPrintOrientation.auto =>
        OrientationOption(WindowsOrientation.portrait),
      DocumentPrintOrientation.portrait =>
        OrientationOption(WindowsOrientation.portrait),
      DocumentPrintOrientation.landscape =>
        OrientationOption(WindowsOrientation.landscape),
    },
    CollateOption(options.copyMode == DocumentPrintCopyMode.collated),
    switch (options.duplex) {
      DocumentPrintDuplex.singleSided =>
        DuplexOption(DuplexMode.singleSided),
      DocumentPrintDuplex.longEdge =>
        DuplexOption(DuplexMode.duplexLongEdge),
      DocumentPrintDuplex.shortEdge =>
        DuplexOption(DuplexMode.duplexShortEdge),
    },
  ];

  try {
    final success = await PrintingFfi.instance.printPdf(
      printerName,
      filePath,
      docName: title.trim().isEmpty ? 'Document' : title.trim(),
      copies: options.copies,
      pageRange: pageRange,
      scaling: switch (options.scale) {
        DocumentPrintScale.original => PdfPrintScaling.actualSize,
        DocumentPrintScale.fit => PdfPrintScaling.fitToPrintableArea,
        DocumentPrintScale.fill => PdfPrintScaling.fitToPrintableArea,
      },
      options: nativeOptions,
    );

    if (!success && context.mounted) {
      await showPrintError(context, 'Windows printing failed.');
    }
  } catch (error) {
    if (context.mounted) {
      await showPrintError(context, 'Windows printing failed: $error');
    }
  }
}

PageRange? _pageRangeFromSelection(List<int>? pages) {
  if (pages == null || pages.isEmpty) {
    return null;
  }

  final sorted = [...pages]..sort();
  final ranges = <PageRange>[];

  var start = sorted.first;
  var previous = sorted.first;

  for (var i = 1; i < sorted.length; i++) {
    final current = sorted[i];
    if (current == previous + 1) {
      previous = current;
      continue;
    }

    ranges.add(
      start == previous
          ? PageRange.single(start)
          : PageRange.range(start, previous),
    );
    start = current;
    previous = current;
  }

  ranges.add(
    start == previous
        ? PageRange.single(start)
        : PageRange.range(start, previous),
  );

  return ranges.length == 1 ? ranges.first : PageRange.multiple(ranges);
}

Future<void> printPdfBytesWithOptions({
  required BuildContext context,
  required Uint8List pdfBytes,
  required String title,
  required DocumentPrintOptions options,
  int? pageCount,
}) async {
  final selectedPages = pageCount == null || pageCount <= 0
      ? null
      : resolvePrintPages(
          pageMode: options.pageMode,
          customRange: options.customRange,
          subset: options.subset,
          order: options.order,
          currentPage: options.currentPage,
          pageCount: pageCount,
        );

  if (pageCount != null &&
      pageCount > 0 &&
      (selectedPages == null || selectedPages.isEmpty)) {
    if (context.mounted) {
      await showPrintError(context, 'Choose at least one page to print.');
    }
    return;
  }

  final printName = title.trim().isEmpty ? 'Document' : title.trim();

  try {
    await Printing.layoutPdf(
      name: printName,
      usePrinterSettings: options.usePrinterSettings,
      dynamicLayout: true,
      onLayout: (format) async {
        if (options.canUseDirectPdf &&
            selectedPages != null &&
            pageCount != null &&
            selectedPages.length == pageCount) {
          return pdfBytes;
        }

        return buildRasterPrintDocument(
          originalBytes: pdfBytes,
          selectedPages: selectedPages,
          copies: options.copies,
          dpi: options.dpi,
          scale: options.scale,
          orientation: options.orientation,
          copyMode: options.copyMode,
          requestedFormat: format,
        );
      },
    );
  } catch (error) {
    if (context.mounted) {
      await showPrintError(context, 'Printing failed: $error');
    }
  }
}

Future<Uint8List> buildRasterPrintDocument({
  required Uint8List originalBytes,
  required List<int>? selectedPages,
  required int copies,
  required int dpi,
  required DocumentPrintScale scale,
  required DocumentPrintOrientation orientation,
  required DocumentPrintCopyMode copyMode,
  required PdfPageFormat requestedFormat,
}) async {
  final pdf = pw.Document();
  final zeroBasedPages = selectedPages?.map((page) => page - 1).toList();
  final rasterPages = <({Uint8List png, PdfPageFormat originalFormat})>[];

  await for (final page in Printing.raster(
    originalBytes,
    pages: zeroBasedPages,
    dpi: dpi.toDouble(),
  )) {
    rasterPages.add((
      png: await page.toPng(),
      originalFormat: PdfPageFormat(
        page.width * PdfPageFormat.inch / dpi,
        page.height * PdfPageFormat.inch / dpi,
        marginAll: 0,
      ),
    ));
  }

  if (copyMode == DocumentPrintCopyMode.collated) {
    for (var copy = 0; copy < copies; copy++) {
      for (final rasterPage in rasterPages) {
        appendRasterPage(
          pdf: pdf,
          rasterPage: rasterPage,
          scale: scale,
          orientation: orientation,
          requestedFormat: requestedFormat,
        );
      }
    }
  } else {
    for (final rasterPage in rasterPages) {
      for (var copy = 0; copy < copies; copy++) {
        appendRasterPage(
          pdf: pdf,
          rasterPage: rasterPage,
          scale: scale,
          orientation: orientation,
          requestedFormat: requestedFormat,
        );
      }
    }
  }

  return pdf.save();
}

void appendRasterPage({
  required pw.Document pdf,
  required ({Uint8List png, PdfPageFormat originalFormat}) rasterPage,
  required DocumentPrintScale scale,
  required DocumentPrintOrientation orientation,
  required PdfPageFormat requestedFormat,
}) {
  final image = pw.MemoryImage(rasterPage.png);
  final pageFormat = printPageFormat(
    requestedFormat: requestedFormat,
    originalFormat: rasterPage.originalFormat,
    scale: scale,
    orientation: orientation,
  );

  pdf.addPage(
    pw.Page(
      pageFormat: pageFormat,
      margin: pw.EdgeInsets.zero,
      build: (context) {
        final fit = switch (scale) {
          DocumentPrintScale.fill => pw.BoxFit.cover,
          DocumentPrintScale.fit || DocumentPrintScale.original => pw.BoxFit.contain,
        };

        return pw.FullPage(
          ignoreMargins: true,
          child: pw.Center(child: pw.Image(image, fit: fit)),
        );
      },
    ),
  );
}

PdfPageFormat printPageFormat({
  required PdfPageFormat requestedFormat,
  required PdfPageFormat originalFormat,
  required DocumentPrintScale scale,
  required DocumentPrintOrientation orientation,
}) {
  var pageFormat = scale == DocumentPrintScale.original
      ? originalFormat
      : requestedFormat.copyWith(
          marginLeft: 0,
          marginTop: 0,
          marginRight: 0,
          marginBottom: 0,
        );

  pageFormat = switch (orientation) {
    DocumentPrintOrientation.auto => pageFormat,
    DocumentPrintOrientation.portrait => pageFormat.portrait,
    DocumentPrintOrientation.landscape => pageFormat.landscape,
  };

  return pageFormat;
}

List<int> resolvePrintPages({
  required DocumentPrintPageMode pageMode,
  required String customRange,
  required DocumentPrintSubset subset,
  required DocumentPrintOrder order,
  required int currentPage,
  required int? pageCount,
}) {
  if (pageCount == null || pageCount <= 0) {
    throw const FormatException('The page count is not ready yet.');
  }

  final pages = switch (pageMode) {
    DocumentPrintPageMode.all => List<int>.generate(
      pageCount,
      (index) => index + 1,
    ),
    DocumentPrintPageMode.current => <int>[currentPage.clamp(1, pageCount)],
    DocumentPrintPageMode.custom => parsePageRange(customRange, pageCount),
  };

  var filtered = pages
      .where(
        (page) => switch (subset) {
          DocumentPrintSubset.all => true,
          DocumentPrintSubset.odd => page.isOdd,
          DocumentPrintSubset.even => page.isEven,
        },
      )
      .toList(growable: true);

  if (order == DocumentPrintOrder.reverse) {
    filtered = filtered.reversed.toList(growable: false);
  }

  return filtered;
}

List<int> parsePageRange(String value, int pageCount) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Enter a page range like 1-3, 5, 8-10.');
  }

  final pages = <int>[];
  final seen = <int>{};

  for (final rawPart in trimmed.split(',')) {
    final part = rawPart.trim();
    if (part.isEmpty) {
      continue;
    }

    final pieces = part.split('-').map((item) => item.trim()).toList();
    if (pieces.length == 1) {
      final page = int.tryParse(pieces.first);
      if (page == null || page < 1 || page > pageCount) {
        throw FormatException('Page "$part" is outside 1-$pageCount.');
      }
      if (seen.add(page)) {
        pages.add(page);
      }
      continue;
    }

    if (pieces.length != 2) {
      throw FormatException('Page range "$part" is not valid.');
    }

    final start = int.tryParse(pieces[0]);
    final end = int.tryParse(pieces[1]);
    if (start == null ||
        end == null ||
        start < 1 ||
        end < 1 ||
        start > pageCount ||
        end > pageCount) {
      throw FormatException('Page range "$part" is outside 1-$pageCount.');
    }

    final step = start <= end ? 1 : -1;
    for (var page = start; page != end + step; page += step) {
      if (seen.add(page)) {
        pages.add(page);
      }
    }
  }

  if (pages.isEmpty) {
    throw const FormatException('Enter at least one page.');
  }

  return pages;
}

Future<void> showPrintError(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (context) => ContentDialog(
      title: const Text('Print failed'),
      content: Text(message),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}