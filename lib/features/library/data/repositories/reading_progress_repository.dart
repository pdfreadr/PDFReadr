import '../../domain/models/reading_progress.dart';

abstract class ReadingProgressRepository {
  Future<void> saveProgress(ReadingProgress progress);
  Future<ReadingProgress?> getProgress(int documentId);
  Future<void> clearProgress(int documentId);
}
