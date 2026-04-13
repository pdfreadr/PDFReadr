enum SearchAvailabilityStatus {
  unavailable,
  partial,
  available,
  imageOnly,
  pending,
}

extension SearchAvailabilityStatusX on SearchAvailabilityStatus {
  String get dbValue => switch (this) {
        SearchAvailabilityStatus.unavailable => 'unavailable',
        SearchAvailabilityStatus.partial => 'partial',
        SearchAvailabilityStatus.available => 'available',
        SearchAvailabilityStatus.imageOnly => 'image_only',
        SearchAvailabilityStatus.pending => 'pending',
      };

  static SearchAvailabilityStatus fromDbValue(String value) {
    return switch (value) {
      'partial' => SearchAvailabilityStatus.partial,
      'available' => SearchAvailabilityStatus.available,
      'image_only' => SearchAvailabilityStatus.imageOnly,
      'pending' => SearchAvailabilityStatus.pending,
      _ => SearchAvailabilityStatus.unavailable,
    };
  }

  String get label {
    return switch (this) {
      SearchAvailabilityStatus.available => 'Searchable',
      SearchAvailabilityStatus.partial => 'Partial',
      SearchAvailabilityStatus.unavailable => 'Unavailable',
      SearchAvailabilityStatus.imageOnly => 'Image-only',
      SearchAvailabilityStatus.pending => 'Pending',
    };
  }
}
