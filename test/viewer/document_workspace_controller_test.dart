import 'package:test/test.dart';

import 'package:pdfreadr/features/viewer/application/controllers/document_workspace_controller.dart';
import 'package:pdfreadr/features/viewer/application/models/document_workspace_state.dart';

void main() {
  test('reader pane state is preserved per tab', () {
    final controller = DocumentWorkspaceController();

    controller.syncSessions(const ['tab-1', 'tab-2']);
    controller.togglePane('tab-1', DocumentWorkspacePane.thumbnails);
    controller.togglePane('tab-2', DocumentWorkspacePane.bookmarks);

    expect(
      controller.state.chromeFor('tab-1').activePane,
      DocumentWorkspacePane.thumbnails,
    );
    expect(
      controller.state.chromeFor('tab-2').activePane,
      DocumentWorkspacePane.bookmarks,
    );
  });

  test('syncSessions drops chrome for closed tabs only', () {
    final controller = DocumentWorkspaceController();

    controller.syncSessions(const ['tab-1', 'tab-2']);
    controller.togglePane('tab-1', DocumentWorkspacePane.thumbnails);
    controller.togglePane('tab-2', DocumentWorkspacePane.bookmarks);

    controller.syncSessions(const ['tab-2', 'tab-3']);

    expect(
      controller.state.chromeFor('tab-1').activePane,
      DocumentWorkspacePane.none,
    );
    expect(
      controller.state.chromeFor('tab-2').activePane,
      DocumentWorkspacePane.bookmarks,
    );
    expect(
      controller.state.chromeFor('tab-3').activePane,
      DocumentWorkspacePane.none,
    );
  });
}
