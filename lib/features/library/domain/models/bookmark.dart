class Bookmark {
  const Bookmark({
    required this.id,
    required this.itemId,
    required this.label,
    required this.createdAt,
    required this.updatedAt,
    this.pageNumber,
    this.charOffset,
    this.snippet,
    this.thumbnailPath,
  });

  final int id;
  final int itemId;
  final String label;
  final int? pageNumber;
  final int? charOffset;
  final String? snippet;
  final String? thumbnailPath;
  final DateTime createdAt;
  final DateTime updatedAt;
}
