class HebrewText {
  static final RegExp _hebrewPattern = RegExp(r'[\u0590-\u05FF]');

  const HebrewText._();

  static bool containsHebrew(String value) => _hebrewPattern.hasMatch(value);
}
