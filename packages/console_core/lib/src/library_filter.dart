/// What a Movies or TV Shows library page shows: its sort and the filters picked from its
/// dropdowns. Every filter is answered by the Plex server itself, from the values it lists
/// for that library, so it works the same for any server, agent or language.
class LibraryFilter {
  const LibraryFilter({this.sort = 'titleSort', this.genre, this.decade, this.contentRating, this.resolution, this.watched = WatchFilter.all});

  /// A Plex sort, such as titleSort or addedAt:desc.
  final String sort;

  /// The server's own key for each choice (a genre's id, 1990 for the 1990s, PG-13, 4k);
  /// null for any.
  final String? genre;
  final String? decade;
  final String? contentRating;
  final String? resolution;
  final WatchFilter watched;

  /// The dropdowns Plex can answer, and the path under /library/sections/{key}/ that
  /// lists each one's values. Studios and networks are left out on purpose (brand names).
  static const fields = ['genre', 'decade', 'contentRating', 'resolution'];

  String? valueOf(String field) => switch (field) {
    'genre' => genre,
    'decade' => decade,
    'contentRating' => contentRating,
    'resolution' => resolution,
    _ => null,
  };

  /// [field] set to [value] (null for any).
  LibraryFilter withValue(String field, String? value) => LibraryFilter(
    sort: sort,
    genre: field == 'genre' ? value : genre,
    decade: field == 'decade' ? value : decade,
    contentRating: field == 'contentRating' ? value : contentRating,
    resolution: field == 'resolution' ? value : resolution,
    watched: watched,
  );

  LibraryFilter copyWith({String? sort, WatchFilter? watched}) =>
      LibraryFilter(sort: sort ?? this.sort, genre: genre, decade: decade, contentRating: contentRating, resolution: resolution, watched: watched ?? this.watched);

  /// Anything narrowed down (the sort doesn't count).
  bool get active => genre != null || decade != null || contentRating != null || resolution != null || watched != WatchFilter.all;

  /// The same sort with every filter off.
  LibraryFilter get cleared => LibraryFilter(sort: sort);

  /// The query for /library/sections/{key}/all. A show counts as unwatched while any
  /// episode is (Plex's unwatchedLeaves), as in Plex's own apps.
  Map<String, Object?> query({required bool shows}) => {
    'genre': genre,
    'decade': decade,
    'contentRating': contentRating,
    'resolution': resolution,
    if (watched != WatchFilter.all) (shows ? 'unwatchedLeaves' : 'unwatched'): watched == WatchFilter.unwatched ? 1 : 0,
  };

  @override
  bool operator ==(Object other) =>
      other is LibraryFilter && other.sort == sort && other.genre == genre && other.decade == decade && other.contentRating == contentRating && other.resolution == resolution && other.watched == watched;

  @override
  int get hashCode => Object.hash(sort, genre, decade, contentRating, resolution, watched);
}

enum WatchFilter { all, unwatched, watched }

/// One choice in a library filter: the server's key for it and its name.
typedef FilterValue = ({String key, String title});
