enum DocumentType { pdf, txt }

extension DocumentTypeX on DocumentType {
  String get dbValue => switch (this) {
    DocumentType.pdf => 'pdf',
    DocumentType.txt => 'txt',
  };

  String get extension => switch (this) {
    DocumentType.pdf => 'pdf',
    DocumentType.txt => 'txt',
  };

  String get label => extension.toUpperCase();
}
