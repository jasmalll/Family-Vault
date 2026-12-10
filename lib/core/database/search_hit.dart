enum SearchHitKind { section, document }

/// One search result. For a section hit, [title] is the section name.
/// For a document hit, [title] is the document title and [category] is set.
class SearchHit {
  const SearchHit({
    required this.kind,
    required this.sectionId,
    required this.sectionName,
    required this.sectionIcon,
    required this.sectionType,
    required this.title,
    this.category,
    this.documentId,
  });

  final SearchHitKind kind;
  final String sectionId;
  final String sectionName;
  final String sectionIcon;
  final String sectionType;
  final String title;
  final String? category;

  /// Set for document hits; opens the viewer directly.
  final String? documentId;
}
