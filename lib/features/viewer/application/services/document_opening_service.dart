import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../../library/data/models/document_record_input.dart';
import '../../../library/data/repositories/document_repository.dart';
import '../../../library/domain/models/document_item.dart';
import '../../../library/domain/models/document_type.dart';
import '../../../library/domain/models/search_availability_status.dart';
import '../models/document_open_request_result.dart';

class DocumentOpeningException implements Exception {
  const DocumentOpeningException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DocumentOpeningService {
  DocumentOpeningService(this._documents);

  final DocumentRepository _documents;

  Future<DocumentOpenRequestResult> resolveFiles(List<String> paths) async {
    final candidates = paths
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    final results = await Future.wait(
      candidates.map(_resolveFileResult),
      eagerError: false,
    );

    final openedDocuments = <DocumentItem>[];
    final errors = <String>[];
    for (final result in results) {
      if (result.document != null) {
        openedDocuments.add(result.document!);
      }
      if (result.error != null) {
        errors.add(result.error!);
      }
    }

    return DocumentOpenRequestResult(
      openedDocuments: openedDocuments,
      errors: errors,
    );
  }

  Future<_ResolvedFileResult> _resolveFileResult(String trimmed) async {
    debugPrint('[document-open] received path: $trimmed');
    try {
      final document = await resolveFile(trimmed);
      debugPrint(
        '[document-open] resolved path: ${document.filePath} '
        '(documentId=${document.id})',
      );
      return _ResolvedFileResult(document: document);
    } on DocumentOpeningException catch (error) {
      debugPrint('[document-open] error: ${error.message}');
      return _ResolvedFileResult(error: error.message);
    } catch (error) {
      debugPrint('[document-open] unexpected error for "$trimmed": $error');
      return _ResolvedFileResult(error: 'Failed to open "$trimmed": $error');
    }
  }

  Future<DocumentItem> resolveFile(String path) async {
    final normalizedPath = p.normalize(path);
    debugPrint('[document-open] normalized path: $normalizedPath');
    final type = _documentTypeFromPath(normalizedPath);
    if (type == null) {
      throw DocumentOpeningException(
        'Unsupported file type: $normalizedPath. Only PDF and TXT files can be opened.',
      );
    }

    final file = File(normalizedPath);
    final exists = await file.exists();
    debugPrint('[document-open] exists=$exists path=$normalizedPath');
    if (!exists) {
      throw DocumentOpeningException(
        'The file could not be found: $normalizedPath',
      );
    }

    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw DocumentOpeningException(
        'The selected path is not a file: $normalizedPath',
      );
    }

    final existing = await _documents.getByPath(normalizedPath);
    if (existing != null) {
      final refreshed = await _documents.upsertDocument(
        DocumentRecordInput(
          libraryFolderId: existing.libraryFolderId,
          filePath: normalizedPath,
          fileName: p.basename(normalizedPath),
          fileType: type,
          fileSize: stat.size,
          modifiedAt: stat.modified,
          titleOverride: existing.titleOverride,
          detectedTitle:
              existing.detectedTitle ?? _detectTitleFromPath(normalizedPath),
          pageCount: existing.pageCount,
          pathHash: _hashText(normalizedPath.toLowerCase()),
          fileFingerprint: _buildFileFingerprint(normalizedPath, stat),
          contentFingerprint: _buildContentFingerprint(stat),
          searchAvailability: existing.searchAvailability,
          isHidden: existing.isHidden,
          isArchived: existing.isArchived,
          isFavorite: existing.isFavorite,
        ),
      );
      if (existing.isMissing) {
        await _documents.markSeen(
          documentId: refreshed.id,
          seenAt: DateTime.now(),
        );
      }
      return refreshed;
    }

    return _documents.upsertDocument(
      DocumentRecordInput(
        libraryFolderId: null,
        filePath: normalizedPath,
        fileName: p.basename(normalizedPath),
        fileType: type,
        fileSize: stat.size,
        modifiedAt: stat.modified,
        detectedTitle: _detectTitleFromPath(normalizedPath),
        pathHash: _hashText(normalizedPath.toLowerCase()),
        fileFingerprint: _buildFileFingerprint(normalizedPath, stat),
        contentFingerprint: _buildContentFingerprint(stat),
        searchAvailability: SearchAvailabilityStatus.unavailable,
      ),
    );
  }

  DocumentType? _documentTypeFromPath(String path) {
    return switch (p.extension(path).toLowerCase()) {
      '.pdf' => DocumentType.pdf,
      '.txt' => DocumentType.txt,
      _ => null,
    };
  }

  String _detectTitleFromPath(String path) {
    return p.basenameWithoutExtension(path).replaceAll('_', ' ').trim();
  }

  String _buildFileFingerprint(String filePath, FileStat stat) {
    return _hashText(
      '${p.basename(filePath).toLowerCase()}|${stat.size}|${stat.modified.millisecondsSinceEpoch}',
    );
  }

  String _buildContentFingerprint(FileStat stat) {
    return _hashText('${stat.size}|${stat.modified.millisecondsSinceEpoch}');
  }

  String _hashText(String value) {
    return sha1.convert(utf8.encode(value)).toString();
  }
}

class _ResolvedFileResult {
  const _ResolvedFileResult({this.document, this.error});

  final DocumentItem? document;
  final String? error;
}
