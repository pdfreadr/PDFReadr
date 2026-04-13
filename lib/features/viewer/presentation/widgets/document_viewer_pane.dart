import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_ui_tokens.dart';
import '../../../../core/providers/app_providers.dart';
import '../../../../shared/widgets/rtl_aware_text.dart';
import '../../../library/domain/models/document_item.dart';
import 'pdf_reader_pane.dart';
import 'text_reader_pane.dart';

class DocumentViewerPane extends ConsumerWidget {
  const DocumentViewerPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(readerControllerProvider);
    final theme = FluentTheme.of(context);
    final settings = ref.watch(settingsControllerProvider).settings;
    final activeState = workspace.activeReaderState;
    final activeSession = workspace.activeSession;
    final hasOpenSessions = workspace.sessions.isNotEmpty;
    final background = AppUiColors.viewerBackgroundForPreference(
      settings.viewerBackground,
      theme,
    );

    return Container(
      color: background,
      child: SizedBox.expand(
        child: activeSession == null
            ? hasOpenSessions
                  ? _ShellViewerStatePanel(
                      background: background,
                      title: 'Shell state lost the active document',
                      message:
                          'There are open tabs, but the shell has no active session to mount into the document pane.',
                      diagnostics: [
                        'sessionCount: ${workspace.sessions.length}',
                        'activeSessionId: ${workspace.activeSessionId}',
                        'activeSessionResolved: false',
                      ],
                    )
                  : _EmptyViewerState(background: background)
            : !activeState.hasDocument
            ? _ShellViewerStatePanel(
                background: background,
                title: 'Shell mounted a tab without a document',
                message:
                    'The active session exists, but its reader state does not contain a document.',
                diagnostics: [
                  'sessionId: ${activeSession.id}',
                  'activeSessionId: ${workspace.activeSessionId}',
                  'hasDocument: ${activeState.hasDocument}',
                  'isPdf: ${activeState.isPdf}',
                ],
              )
            : activeState.isPdf
            ? const PdfReaderPane()
            : const TextReaderPane(),
      ),
    );
  }
}

class _EmptyViewerState extends ConsumerStatefulWidget {
  const _EmptyViewerState({required this.background});

  final Color background;

  @override
  ConsumerState<_EmptyViewerState> createState() => _EmptyViewerStateState();
}

class _EmptyViewerStateState extends ConsumerState<_EmptyViewerState> {
  late Future<List<DocumentItem>> _recentDocuments;

  @override
  void initState() {
    super.initState();
    _recentDocuments = ref
        .read(readerCommandsProvider)
        .loadRecentDocuments(limit: 10);
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Container(
      color: widget.background,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Recently opened', style: theme.typography.title),
          const SizedBox(height: 12),
          const Text(
            'Open a PDF or TXT file to start reading, or pick up from a recent document.',
          ),
          const SizedBox(height: 12),
          const RtlAwareText(
            'פתחו קובץ PDF כדי להתחיל לקרוא. הקורא הוא מרכז החוויה ותופס את מרכז החלון.',
          ),
          const SizedBox(height: 22),
          Expanded(
            child: FutureBuilder<List<DocumentItem>>(
              future: _recentDocuments,
              builder: (context, snapshot) {
                final items = snapshot.data ?? const <DocumentItem>[];
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Align(
                    alignment: Alignment.topLeft,
                    child: ProgressRing(),
                  );
                }
                if (items.isEmpty) {
                  return const Text('No recent documents yet.');
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return ListTile.selectable(
                      leading: Icon(
                        item.fileType.name == 'txt'
                            ? FluentIcons.text_document
                            : FluentIcons.pdf,
                      ),
                      title: Text(item.effectiveTitle),
                      subtitle: Text(
                        item.filePath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () => unawaited(
                        ref.read(readerCommandsProvider).openDocument(item),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ShellViewerStatePanel extends StatelessWidget {
  const _ShellViewerStatePanel({
    required this.background,
    required this.title,
    required this.message,
    required this.diagnostics,
  });

  final Color background;
  final String title;
  final String message;
  final List<String> diagnostics;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Container(
      color: background,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InfoBar(
            title: Text(title),
            content: Text(message),
            severity: InfoBarSeverity.warning,
            isLong: true,
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.resources.solidBackgroundFillColorSecondary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: theme.resources.cardStrokeColorDefault),
            ),
            child: Text(
              diagnostics.join('\n'),
              style: theme.typography.caption?.copyWith(fontFamily: 'Consolas'),
            ),
          ),
        ],
      ),
    );
  }
}
