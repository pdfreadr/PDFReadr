import 'package:test/test.dart';

import 'package:pdfreadr/features/library/domain/models/document_type.dart';

void main() {
  test('document types include PDF and TXT', () {
    expect(DocumentType.values, [DocumentType.pdf, DocumentType.txt]);
    expect(DocumentType.pdf.extension, 'pdf');
    expect(DocumentType.txt.extension, 'txt');
  });
}
