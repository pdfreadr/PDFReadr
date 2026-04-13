import '../../domain/models/document_type.dart';
import '../../domain/models/search_availability_status.dart';

class DocumentRecordInput {
  const DocumentRecordInput({
    required this.libraryFolderId,
    required this.filePath,
    required this.fileName,
    required this.fileType,
    required this.fileSize,
    required this.modifiedAt,
    this.titleOverride,
    this.detectedTitle,
    this.pageCount,
    this.pathHash,
    this.fileFingerprint,
    this.contentFingerprint,
    this.searchAvailability = SearchAvailabilityStatus.unavailable,
    this.isHidden = false,
    this.isArchived = false,
    this.isFavorite = false,
  });

  final int? libraryFolderId;
  final String filePath;
  final String fileName;
  final DocumentType fileType;
  final int fileSize;
  final DateTime modifiedAt;
  final String? titleOverride;
  final String? detectedTitle;
  final int? pageCount;
  final String? pathHash;
  final String? fileFingerprint;
  final String? contentFingerprint;
  final SearchAvailabilityStatus searchAvailability;
  final bool isHidden;
  final bool isArchived;
  final bool isFavorite;
}
