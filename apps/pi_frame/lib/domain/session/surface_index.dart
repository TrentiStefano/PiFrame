/// The surfaces of a session's active branch as the daemon lists them (PCP spec "Listing a session's surfaces"),
/// also those in history this client has not loaded. It holds no definitions.
final class SurfaceIndex {
  const SurfaceIndex(this.surfaces, {this.truncated = false});

  factory SurfaceIndex.fromJson(Map<String, dynamic> json) => SurfaceIndex([
    for (final surface in json['surfaces'] as List<dynamic>)
      if (surface case {'title': final String title, 'revisions': final List<dynamic> revisions}
          when revisions.isNotEmpty)
        ListedSurface((surface as Map<String, dynamic>)['surfaceId'] as String?, title, [
          for (final revision in revisions)
            if (revision case {
              'revision': final int number,
              'entryId': final String entryId,
              'toolCallId': final String toolCallId,
            })
              (revision: number, entryId: entryId, toolCallId: toolCallId),
        ]),
  ], truncated: json['truncated'] == true);

  /// Newest first.
  final List<ListedSurface> surfaces;

  /// The daemon left older surfaces or revisions out.
  final bool truncated;

  ListedSurface? find(String identity) {
    for (final surface in surfaces) {
      if (surface.identity == identity) return surface;
    }
    return null;
  }

  /// The surfaces whose title holds [query], in any case.
  List<ListedSurface> search(String query) {
    final wanted = query.trim().toLowerCase();
    return [
      for (final surface in surfaces)
        if (surface.title.toLowerCase().contains(wanted)) surface,
    ];
  }
}

typedef ListedRevision = ({int revision, String entryId, String toolCallId});

final class ListedSurface {
  const ListedSurface(this.surfaceId, this.title, this.revisions);

  final String? surfaceId;
  final String title;

  /// Oldest first.
  final List<ListedRevision> revisions;

  /// As `GeneratedSurface.identity`.
  String get identity => surfaceId ?? revisions.last.toolCallId;

  ListedRevision get latest => revisions.last;
}
