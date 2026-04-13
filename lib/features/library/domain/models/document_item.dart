import 'document_type.dart';
import 'search_availability_status.dart';

class DocumentItem {
  const DocumentItem({
    required this.id,
    required this.filePath,
    required this.fileName,
    required this.fileType,
    required this.fileSize,
    required this.modifiedAt,
    required this.createdAt,
    required this.updatedAt,
    this.libraryFolderId,
    this.titleOverride,
    this.detectedTitle,
    this.lastOpenedAt,
    this.pageCount,
    this.pathHash,
    this.fileFingerprint,
    this.contentFingerprint,
    this.firstIndexedAt,
    this.lastSeenAt,
    this.missingSince,
    this.openCount = 0,
    this.isMissing = false,
    this.isHidden = false,
    this.isArchived = false,
    this.isFavorite = false,
    this.searchAvailability = SearchAvailabilityStatus.unavailable,
  });

  final int id;
  final int? libraryFolderId;
  final String filePath;
  final String fileName;
  final DocumentType fileType;
  final int fileSize;
  final DateTime modifiedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? titleOverride;
  final String? detectedTitle;
  final DateTime? lastOpenedAt;
  final int? pageCount;
  final String? pathHash;
  final String? fileFingerprint;
  final String? contentFingerprint;
  final DateTime? firstIndexedAt;
  final DateTime? lastSeenAt;
  final DateTime? missingSince;
  final int openCount;
  final bool isMissing;
  final bool isHidden;
  final bool isArchived;
  final bool isFavorite;
  final SearchAvailabilityStatus searchAvailability;

  String get effectiveTitle {
    final override = titleOverride?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }

    final detected = detectedTitle?.trim();
    if (detected != null && detected.isNotEmpty) {
      return detected;
    }

    return fileName;
  }

  String get extension => fileType.extension;
  String get extensionLabel => fileType.label;
}
